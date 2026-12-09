"""Execute AED's real KerboScript services with independent energy fixtures."""
import math
import re
from pathlib import Path
import unittest

from tools.pos_sim.kos_runtime import Runtime, OpcodeScheduler
from tools.pos_sim.kos_script_runtime import ScriptRuntime
from tools.pos_sim.math3d import Vec, dot
from tools.pos_sim.source_steps import SourceStep
from test_navigation_math import source_function
from test_approach_speed import craft_config
from test_contingency import FixtureHost

ROOT = Path(__file__).resolve().parents[1]
SOURCE = (ROOT/'Script/Libraries/Poseidon_SSTO/recovery_aed.ks').read_text()


class AEDMathTest(unittest.TestCase):
    def setUp(self):
        self.kos = Runtime("\n".join(source_function(SOURCE,n) for n in (
            "recovery_aed_config","recovery_aed_energy","recovery_aed_assist",
            "recovery_aed_screen","recovery_aed_capture_gate","recovery_aed_turn_distance",
            "recovery_aed_power_available","recovery_aed_powered_command","recovery_aed_team_gate")))
        self.cfg = self.kos.call('recovery_aed_config')
        self.kos.scheduler = OpcodeScheduler(ipu=2000, tick_seconds=.02)

    def test_energy_si_units_and_capture_reference(self):
        actual = self.kos.call('recovery_aed_energy',23000,1500,12000,330,9.81)
        self.assertAlmostEqual(actual,11000+(1500**2-330**2)/(2*9.81))
        self.assertEqual(self.kos.call('recovery_aed_energy',8000,330,8000,330,9.81),0)
        self.assertLess(self.kos.call('recovery_aed_energy',1000,200,8000,330,9.81),0)

    def screen(self, distance=100000, heading=0, speed=1500, low=None, drag=None, assist=None):
        return self.kos.call('recovery_aed_screen',distance,heading,speed,9.81,
            low or {'converged':True,'range':150000,'speed':700},
            drag or {'converged':True,'range':70000,'speed':330},
            assist or {'time':0,'dv':0},self.cfg)

    def test_shortage_and_close_high_energy_runway_rejected(self):
        self.assertEqual(self.screen(distance=160000)['reason'],'energy_shortage')
        self.assertEqual(self.screen(distance=20000)['reason'],'excessive_arrival_energy')
        self.assertTrue(self.screen()['feasible'])
        self.assertEqual(self.screen(heading=90)['reason'],'insufficient_turn_room')
        self.assertEqual(self.screen(drag={'converged':True,'range':50000,'speed':750})['reason'],
                         'drag_family_too_fast')

    def test_nonconverged_prediction_has_no_implicit_thrust_credit(self):
        bad={'converged':False,'range':200000,'speed':200}
        self.assertFalse(self.screen(low=bad,assist={'time':30,'dv':180})['feasible'])
        self.assertFalse(self.screen(drag=bad)['feasible'])
        self.assertTrue(self.screen(distance=150800,assist={'time':10,'dv':180})['feasible'])

    def test_assist_bounded_by_original_reserves_time_fuel_and_dv(self):
        power={'dv':900,'acceleration':8,'lf_flow':2,'ox_flow':3}
        budget=self.kos.call('recovery_aed_assist',power,100,100,90,85,self.cfg)
        self.assertAlmostEqual(budget['time'],.4)
        self.assertAlmostEqual(budget['dv'],3.2)
        self.assertLessEqual(budget['lf'],10)
        self.assertLessEqual(budget['ox'],15)
        nofuel=self.kos.call('recovery_aed_assist',power,90,85,90,85,self.cfg)
        self.assertEqual(nofuel['dv'],0)
        budget=self.kos.call('recovery_aed_assist',power,10000,10000,0,0,self.cfg)
        self.assertEqual(budget['time'],30)
        self.assertEqual(budget['dv'],180)

    def gate(self, **changes):
        args=dict(range_error=500,height_error=0,speed_value=330,sink_rate=-10,
            heading_error=5,bank_angle=5,clearance=8000,energy_margin=0,elapsed_stable=2)
        args.update(changes)
        return self.kos.call('recovery_aed_capture_gate',*args.values(),self.cfg)

    def test_capture_requires_persistent_descending_energy_safe_state(self):
        self.assertTrue(self.gate()['ready'])
        self.assertFalse(self.gate(elapsed_stable=1.99)['ready'])
        for values in ({'speed_value':351},{'sink_rate':1},{'sink_rate':-50},
                       {'heading_error':25},{'bank_angle':20},{'clearance':600},
                       {'energy_margin':2000},{'range_error':7000},{'height_error':800}):
            self.assertFalse(self.gate(**values)['valid'])

    def test_power_requires_usable_thrust_and_fuel_not_installed_engines(self):
        available = dict(healthy_rapiers=2, thrust=446, dv=600)
        self.assertTrue(self.kos.call('recovery_aed_power_available', available))
        for change in (dict(healthy_rapiers=0), dict(thrust=0), dict(dv=0)):
            self.assertFalse(self.kos.call('recovery_aed_power_available', dict(available, **change)))

    def test_large_turn_keeps_banking_while_decelerating(self):
        # The diagnostic coordinated-turn arc is large at ascent speed.
        # It must no longer prevent the live controller from steering.
        radius = 1551**2/(9.81*math.tan(math.radians(35)))
        fast = self.kos.call('recovery_aed_powered_command',1551,230,24000,
                             131000,180,9.81,2,self.cfg)
        self.assertAlmostEqual(fast['turn_distance'],math.pi*radius)
        self.assertTrue(fast['turn_ready'])
        self.assertEqual(fast['bank'],-70)
        self.assertTrue(fast['airbrake'])
        self.assertEqual(fast['throttle'],0)
        self.assertEqual(fast['intent'],'powered_diversion')
        slow = self.kos.call('recovery_aed_powered_command',300,-10,8000,
                             131000,180,9.81,2,self.cfg)
        self.assertTrue(slow['turn_ready'])
        self.assertEqual(slow['bank'],-70)
        self.assertGreater(slow['throttle'],0)
        thin = self.kos.call('recovery_aed_powered_command',300,-10,8000,
                             131000,180,9.81,0,self.cfg)
        self.assertFalse(thin['turn_ready'])
        low = self.kos.call('recovery_aed_powered_command',300,-30,600,
                            131000,180,9.81,2,self.cfg)
        self.assertEqual(low['bank'],0)
        self.assertGreaterEqual(low['throttle'],.6)

    def test_sandy_direction_commands_full_allowed_bank_in_flight_331_geometry(self):
        command = self.kos.call('recovery_aed_powered_command',1551,230,24000,
                                224000,25,9.81,2,self.cfg)
        self.assertTrue(command['turn_ready'])
        self.assertEqual(command['bank'],-70)

    def test_flight_333_initial_bank_and_climb_feedback(self):
        command=self.kos.call('recovery_aed_powered_command',1467.2,168,20808.7,
            289470,7.1,9.81,.364,self.cfg,12025)
        self.assertAlmostEqual(command['bank'],-28.4)
        self.assertTrue(command['airbrake'])
        self.assertLess(command['desired_vs'],0)
        self.assertLess(command['aoa'],6)
        late=self.kos.call('recovery_aed_powered_command',1280.8,-67.2,15243,
            83300,20,9.81,.834,self.cfg,12025)
        self.assertEqual(late['bank'],-35)
        self.assertTrue(late['turn_ready'])
        climbing=self.kos.call('recovery_aed_powered_command',267.6,169.6,8609,
            139724,-6.7,9.81,.129,self.cfg,12025)
        level=self.kos.call('recovery_aed_powered_command',267.6,0,8609,
            139724,-6.7,9.81,.129,self.cfg,12025)
        self.assertLessEqual(climbing['desired_vs'],10)
        self.assertLess(climbing['aoa'],level['aoa'])
        self.assertEqual(climbing['aoa'],0)
        low_sink=self.kos.call('recovery_aed_powered_command',357,-85,3077,
            140000,40,9.81,.489,self.cfg,6000)
        self.assertEqual(low_sink['bank'],-35)
        self.assertFalse(low_sink['airbrake'])

    def test_live_team_gate_rejects_unsafe_intake_independent_of_forecast(self):
        args=[15000,1000,330,2,25,25,8000,1000]
        gate=lambda values:self.kos.call('recovery_aed_team_gate',*values,self.cfg)
        self.assertTrue(gate(args)['valid'])
        for index,value in [(0,20001),(2,351),(2,119),(3,11),
                            (3,-46),(4,46),(5,36),(6,14501),(6,699),(7,-501),(7,5001)]:
            changed=args.copy();changed[index]=value
            self.assertFalse(gate(changed)['valid'],(index,value))

    def test_bank_can_reach_120_with_height_speed_and_descent_margin(self):
        args=[1500,0,24000,200000,45,9.81,2,self.cfg,12000]
        command=lambda values:self.kos.call('recovery_aed_powered_command',*values)
        steep=command(args)
        self.assertEqual(steep['bank'],-120)
        self.assertEqual(steep['bank_limit'],120)
        self.assertGreater(steep['turn_distance'],0)
        self.assertTrue(math.isfinite(steep['aoa']))
        self.assertGreaterEqual(steep['aoa'],4)
        # Recover upright before losing the altitude/descent/pressure margin.
        for index,value in [(0,799),(1,-46),(2,6500),(6,.05),(8,23000)]:
            changed=args.copy();changed[index]=value
            restricted=command(changed)
            self.assertLessEqual(abs(restricted['bank']),70,(index,value))
        other=args.copy();other[4]=-45
        self.assertEqual(command(other)['bank'],120)
        low=args.copy();low[2]=2000
        self.assertLessEqual(abs(command(low)['bank']),35)
        # The live TEAM gate rejects an inverted handoff.
        self.assertFalse(self.kos.call('recovery_aed_team_gate',1000,0,330,-10,0,120,8000,0,self.cfg)['valid'])


class AEDServiceTest(unittest.TestCase):
    def setUp(self):
        self.host=FixtureHost()
        self.kos=ScriptRuntime(ROOT,self.host)
        self.kos.load_source(SOURCE,'recovery_aed.ks')
        aero=(ROOT/'Script/Libraries/lib_aerostr.ks').read_text()
        terminal=(ROOT/'Script/Libraries/Poseidon_SSTO/terminal_route.ks').read_text()
        self.kos.load_source('\n'.join(source_function(aero,n) for n in
            ('calculate_glideslope_alt','calculate_glideslope_profile','calculate_distance_from_alt'))+
            '\n'+source_function(terminal,'terminal_energy_budget'),'intake.ks')
        simsource=(ROOT/'Script/Libraries/lib_aerosim.ks').read_text().lower()
        self.kos.load_source('\n'.join(source_function(simsource,n) for n in
            ('clone_simstate','gravitacc','update_simstate_total_accel')),'lib_aerosim.ks')
        g=self.kos.globals
        self.cfg=g.get_value('recovery_aed_config')()
        self.aves={'TerminalRoute':craft_config('TerminalRoute'),'glideslope':{'angle1':0.268,'angle2':math.tan(math.radians(3)),'target1':450,
            'preflare_start':1500,'preflare_end':400,'shallow_aimpoint':875}}
        g['aves']=self.aves
        g['ship']={'body':{'mu':9.81*600000**2,'radius':600000,'angularvel':Vec(0,0,0)}}
        g['time']={'seconds':0}
        g['runway_altitude']=70
        g['get_geoposition_along_heading']=lambda p,h,d: {'lat':0,'lng':p['lng']-d,'terrainheight':0}
        g['calcdistance_m']=lambda p,q:abs(p['lng']-q['lng'])
        g['normalized_heading_error']=lambda a,b:(a-b+180)%360-180
        g['compass_for_simstate']=lambda s:90
        g['sim_aeroaccel_load']=lambda p,v,a,r:Vec(0,0,0)
        g['vec2pos']=lambda p:{'lat':0,'lng':p.y,'terrainheight':0}
        self.kos.scheduler=OpcodeScheduler(ipu=2000,tick_seconds=.02,
            on_tick=lambda dt:g.get_value('time').__setitem__('seconds',g.get_value('time')['seconds']+dt))

    def call(self,name,*args):return self.kos.globals.get_value(name)(*args)

    def test_adaptive_interface_below_nerv_assist_satisfies_real_terminal_budget(self):
        interface=self.call('recovery_aed_interface',{'lat':0,'lng':0},90,70,20000,self.cfg)
        self.assertTrue(interface['valid'])
        self.assertLess(interface['target_altitude'],20000)
        self.assertLess(interface['target_altitude'],25070)
        self.assertAlmostEqual(interface['terminal_required'],
            interface['target_altitude']-70+330**2/(2*9.81),delta=.1)
        self.assertGreater(interface['ercl_distance'],10000)
        self.assertNotIn('TEAMAltitude',self.aves)
        low=self.call('recovery_aed_interface',{'lat':0,'lng':0},90,70,3000,self.cfg)
        self.assertFalse(low['valid'])

    def input(self):
        return {'simtime':0,'position':Vec(612000,0,0),'velocity':Vec(-20,300,0),
                'surfvel':Vec(-20,300,0),'altitude':12000,
                'latlong':{'lat':0,'lng':0,'terrainheight':0}}

    def test_live_terminal_budget_and_descent_height_follow_runway_range(self):
        far=self.call('recovery_aed_terminal_intake',250000,25,self.cfg)
        near=self.call('recovery_aed_terminal_intake',20000,25,self.cfg)
        self.assertGreater(far['required'],near['required'])
        self.assertLessEqual(far['target_altitude'],12025)
        self.assertGreaterEqual(near['target_altitude'],2525)
        self.assertLess(near['target_altitude'],far['target_altitude'])
        height=near['target_altitude']-25
        actual=height+330**2/(2*9.81)
        self.assertTrue(self.call('recovery_aed_team_gate',100000,0,330,-10,10,25,
            height,actual-near['required'],self.cfg,20000)['valid'])

    def test_120_bank_survives_existing_high_speed_envelope_and_terrain_still_overrides(self):
        control=(ROOT/'Script/Libraries/Poseidon_SSTO/control.ks').read_text()
        self.kos.load_source(source_function(control,'envelope_clamp')+'\n'+
            source_function(control,'envelope_apply_aoa_limits'),'bank-envelope.ks')
        env_config=craft_config('Envelope')
        self.assertEqual(env_config['max_bank_high_speed'],120)
        dap={'aoa':{'target_aoa':10,'target_bank':120},
             'envelope':{'max_aoa':25,'max_bank':env_config['max_bank_high_speed']}}
        self.kos.globals['dap']=dap
        self.call('envelope_apply_aoa_limits')
        self.assertEqual(dap['aoa']['target_bank'],120)
        dap['envelope']['max_bank']=env_config['max_bank_recovery']
        self.call('envelope_apply_aoa_limits')
        self.assertEqual(dap['aoa']['target_bank'],0)

    def test_bounded_predictor_uses_real_gravity_integrator_and_no_logging(self):
        prediction=self.call('recovery_aed_prediction',self.input(),8000,90,'low',self.cfg)
        self.call('recovery_aed_prediction_step',prediction,self.cfg)
        self.assertEqual(prediction['steps'],1)
        self.assertEqual(prediction['state']['simtime'],4)
        self.assertLess(prediction['state']['velocity'].x,-20)
        self.assertGreater(prediction['range'],0)
        self.assertFalse(prediction['complete'])
        for _ in range(100):
            self.call('recovery_aed_prediction_step',prediction,self.cfg)
        self.assertTrue(prediction['complete'])
        self.assertTrue(prediction['converged'])
        self.assertLess(prediction['steps'],100)
        self.assertNotIn('flight_log_event',SOURCE)

    def test_prediction_families_execute_real_far_sampler_with_distinct_aoa(self):
        aero=(ROOT/'Script/Libraries/lib_aerosim.ks').read_text()
        math_source=(ROOT/'Script/Libraries/lib_math.ks').read_text().lower()
        self.kos.load_source(source_function(math_source,'rodrigues')+'\n'+
            source_function(aero,'sim_aeroaccel_load'),'far_prediction.ks')
        g=self.kos.globals
        g.get_value('ship')['mass']=40
        g.get_value('ship')['facing']={'forevector':Vec(0,1,0),'topvector':Vec(1,0,0)}
        queries=[]
        def sampled_force(height,wind):
            queries.append((height,wind))
            # Independent synthetic force fixture responds to queried incidence.
            drag_acceleration=1+abs(wind.x)*.025
            return wind.normalized*(-40*drag_acceleration)+Vec(100,0,0)
        g['addons']={'far':{'aeroforceat':sampled_force}}
        low=self.call('recovery_aed_prediction',self.input(),8000,90,'low',self.cfg)
        drag=self.call('recovery_aed_prediction',self.input(),8000,90,'drag',self.cfg)
        self.call('recovery_aed_prediction_step',low,self.cfg)
        self.call('recovery_aed_prediction_step',drag,self.cfg)
        self.assertEqual(len(queries),2)
        self.assertGreater(abs(queries[1][1].x),abs(queries[0][1].x))
        self.assertLess(drag['speed'],low['speed'])
        self.assertEqual(low['state']['simtime'],4)
        self.assertEqual(drag['state']['simtime'],4)

    def test_horizon_and_terrain_are_explicit_nonconvergence(self):
        horizon=dict(self.cfg,prediction_horizon=4)
        prediction=self.call('recovery_aed_prediction',self.input(),1000,90,'low',horizon)
        self.call('recovery_aed_prediction_step',prediction,horizon)
        self.assertEqual(prediction['reason'],'horizon')
        self.assertFalse(prediction['converged'])
        self.kos.globals['vec2pos']=lambda p:{'lat':0,'lng':p.y,'terrainheight':15000}
        prediction=self.call('recovery_aed_prediction',self.input(),8000,90,'drag',self.cfg)
        self.call('recovery_aed_prediction_step',prediction,self.cfg)
        self.assertEqual(prediction['reason'],'terrain')
        self.assertFalse(prediction['converged'])

    def test_search_deadline_terminates_without_fabricating_success(self):
        self.kos.globals['location_constants']={'kerbin':{}}
        self.kos.globals['kerbinrunwayalt']={}
        search=self.call('recovery_aed_search',self.input(),{}, {'time':0,'dv':0},self.cfg)
        self.call('recovery_aed_search_step',search,self.cfg)
        self.assertTrue(search['complete'])
        self.assertFalse(search['best']['selected'])
        search['complete']=False
        search['candidates']=[{}]
        self.kos.globals['time']={'seconds':25}
        self.call('recovery_aed_search_step',search,self.cfg)
        self.assertEqual(search['reason'],'timeout')
        self.assertTrue(search['complete'])
        self.assertFalse(search['best']['selected'])

    def test_runways_sorted_by_proximity_and_resume_keeps_integration(self):
        table = {}
        for site, distance in [('Far',600000),('Sandy-Island',224000),('KSC',131000)]:
            table[site+'_runway_09_start'] = dict(lat=0,lng=distance,terrainheight=0)
            table[site+'_runway_09_end'] = dict(lat=0,lng=distance+1800,terrainheight=0)
        self.kos.globals['location_constants'] = {'kerbin':table}
        self.kos.globals['kerbinrunwayalt'] = {site+'_runway':70 for site in ['Far','Sandy-Island','KSC']}
        self.kos.globals['heading_between'] = lambda a,b:90
        search = self.call('recovery_aed_search',self.input(),{}, {'time':0,'dv':0},self.cfg)
        self.assertEqual([c['location'] for c in search['candidates']],['KSC','Sandy-Island','Far'])
        search['index']=1
        prediction=self.call('recovery_aed_prediction',self.input(),8000,90,'drag',self.cfg)
        search['prediction']=prediction
        search['family']='drag'
        self.kos.globals['time']={'seconds':search['started']+25}
        self.call('recovery_aed_search_step',search,self.cfg)
        self.assertEqual(search['reason'],'timeout')
        self.call('recovery_aed_search_resume',search)
        self.assertFalse(search['complete'])
        self.assertEqual(search['index'],1)
        self.assertEqual(search['family'],'drag')
        self.assertIs(search['prediction'],prediction)
        self.call('recovery_aed_search_step',search,self.cfg)
        self.assertGreater(prediction['steps'],0)

    def test_impossible_immediate_turn_skips_predictor_and_keeps_next_candidate(self):
        search={'complete':False,'started':0,'index':0,'family':'low','prediction':0,
                'input':dict(self.input(),surfvel=Vec(0,1551,0)),
                'candidates':[{'location':'KSC','runway_num':'09','bearing':270,'distance':131000,
                               'capture_interface':{'valid':True}}],
                'rejections':{},'best':{'selected':False}}
        calls=[]
        self.kos.globals['sim_aeroaccel_load']=lambda *a:calls.append(a)
        self.call('recovery_aed_search_step',search,self.cfg)
        self.assertEqual(search['index'],1)
        self.assertEqual(search['rejections'],{'KSC_09':'insufficient_turn_room'})
        self.assertEqual(calls,[])

    def flight_331_search(self):
        # Recorded abort geometry, plus actual repository runways and real
        # spherical navigation / terminal intake mathematics. No range claim
        # comes from the independent fixture or from a fabricated forecast.
        navigation=(ROOT/'Script/Libraries/lib_navigation.ks').read_text()
        self.kos.load_source('\n'.join(source_function(navigation,n) for n in
            ('navigation_longitude_delta','get_geoposition_along_heading','calcdistance_m','heading_between')),
            'real-navigation.ks')
        self.kos.globals['latlng']=lambda lat,lng:dict(lat=lat,lng=lng,terrainheight=0)
        constants=(ROOT/'Script/Libraries/lib_location_constants.ks').read_text()
        points={key:dict(lat=float(lat),lng=float(lng),terrainheight=0)
            for key,lat,lng in re.findall(r'kerbinLocations:add\("([^\"]+_start)",\s*Kerbin:geoPositionLatLng\(([-\d.eE]+),\s*([-\d.eE]+)\)',constants,re.I)}
        table=dict(points)
        for key in points:
            site,number=key.split('_runway_')
            opposite=(int(number[:2])+18-1)%36+1
            table[key.replace('_start','_end')]=points[f'{site}_runway_{opposite:02}_start']
        heights={key:float(height) for key,height in re.findall(
            r'KerbinRunwayalt:add\("([^\"]+)",\s*([-\d.]+)\)',constants)}
        self.kos.globals['location_constants']={'kerbin':table}
        self.kos.globals['kerbinrunwayalt']=heights
        self.kos.globals['compass_for_simstate']=lambda s:89
        initial=dict(self.input(),altitude=24205.8,surfvel=Vec(0,1550.8,0),
                     latlong=dict(lat=.162,lng=-62.207,terrainheight=0))
        return initial,self.call('recovery_aed_search',initial,{}, {'time':30,'dv':180},self.cfg)

    def test_flight_331_immediate_powered_route_prefers_sandy_to_high_speed_ksc_reversal(self):
        initial,search=self.flight_331_search()
        ranges=[candidate['runway_distance'] for candidate in search['candidates']]
        self.assertEqual(ranges,sorted(ranges))
        target=self.call('recovery_aed_powered_target',search,initial,self.cfg)
        self.assertEqual(target['location'],'Sandy-Island')
        self.assertTrue(target['provisional'])
        self.assertFalse(target['screen']['feasible'])

    def test_next_candidate_uses_live_state_after_a_resumed_search(self):
        initial,search=self.flight_331_search()
        updated=dict(initial,altitude=12000,latlong=dict(lat=.2,lng=-55,terrainheight=0),
                     surfvel=Vec(0,800,0))
        search['index']=next(i for i,c in enumerate(search['candidates']) if c['location']=='Sandy-Island')
        old=search['candidates'][search['index']]['distance']
        self.call('recovery_aed_search_refresh_candidate',search,updated,self.cfg,{'selected':False})
        self.assertIs(search['input'],updated)
        self.assertNotEqual(old,search['candidates'][search['index']]['distance'])
        self.assertLess(search['candidates'][search['index']]['capture_interface']['target_altitude'],12000)

    def test_real_executive_selects_sandy_before_forecast_completes(self):
        initial,_=self.flight_331_search()
        g=self.kos.globals
        ship=g.get_value('ship')
        ship.update(liquidfuel=4359,oxidizer=1117,altitude=24205.8,airspeed=1550.8,
                    verticalspeed=232.6,q=2,geoposition=initial['latlong'])
        state={'active':True,'mode':'aed','phase':'initialize','target':{'selected':False},
               'lf_reserve':556,'ox_reserve':132,'rejected_targets':{}}
        events=[]
        actions=[]
        g.update(ship=ship,abort_state=state,step='aed',dapthrottle=1,
                 dap={'dap_mode':'auto','str_mode':'aoa',
                      'aoa':{'smooth_target_aoa':0,'smooth_target_bank':0}},
                 kuniverse={'timewarp':{'warp':0}},current_simstate=lambda:initial,
                 recovery_power=lambda *a:dict(thrust=446,healthy_rapiers=2,dv=640,
                      acceleration=7.5,lf_flow=14,ox_flow=13),
                 compass_for_prograde=lambda:89,roll_for=lambda:0,
                 recovery_phase=lambda s,p:s.__setitem__('phase',p),
                 recovery_transition=lambda *a:self.fail('Powered aircraft transferred out of AED'),
                 heading_to_target=lambda p:g.get_value('heading_between')(ship['geoposition'],p),
                 flight_log_event=lambda n,d:events.append((n,d)))
        for name in ('recovery_set_isolated','togglerapiermode','rapierson','nervsoff',
                     'recovery_apply_limits','abort_set_fuel_dump'):
            g[name]=lambda *a,name=name:actions.append((name,a))
        main=(ROOT/'Script/Poseidon_SSTO/Poseidon_SSTO_Orbit_Main.ks').read_text()
        SourceStep(self.kos,main,'AED STEP').execute(recovery_tick_mode='aed')
        self.assertEqual(state['target']['location'],'Sandy-Island')
        self.assertTrue(state['target']['provisional'])
        self.assertTrue(state['aed_powered'])
        self.assertFalse(state.get('handoff_ready',False))
        self.assertTrue(any(n=='aed_diversion_target' and 'Sandy-Island' in d for n,d in events))
        self.assertIn(('rapierson',()),actions)
        self.assertFalse(state['aed_search']['complete'])
        bank_event=next(d for n,d in events if n=='aed_bank_authority')
        requested=float(dict(item.split('=',1) for item in bank_event.split('|'))['bank'])
        self.assertGreater(abs(requested),70)
        self.assertLessEqual(abs(requested),120)


class AEDExecutiveTest(unittest.TestCase):
    def setUp(self):
        self.host=FixtureHost()
        self.kos=ScriptRuntime(ROOT,self.host)
        self.kos.load_source(SOURCE,'recovery_aed.ks')
        main_source=(ROOT/'Script/Poseidon_SSTO/Poseidon_SSTO_Orbit_Main.ks').read_text()
        self.aed_step=SourceStep(self.kos,main_source,'AED STEP')
        self.events=[]
        self.transitions=[]
        self.actions=[]
        self.ship={'liquidfuel':1000,'oxidizer':1000,'altitude':8070,'airspeed':330,
            'verticalspeed':-10,'q':2,'geoposition':{'lat':0,'lng':-100000,'terrainheight':0},
            'body':{'mu':9.81*600000**2,'radius':600000}}
        self.dap={'dap_mode':'auto','str_mode':'aoa',
            'aoa':{'smooth_target_aoa':10,'smooth_target_bank':4}}
        self.state={'active':True,'mode':'aed','phase':'initialize','target':{'selected':False},
            'lf_reserve':100,'ox_reserve':100,'rejected_targets':{}}
        self.power={'thrust':300,'healthy_rapiers':2,'dv':900,'acceleration':8,
            'lf_flow':2,'ox_flow':3}
        self.intake={'target_altitude':8070,'target_latlng':{'lat':0,'lng':0,'terrainheight':0},
            'terminal_required':8000+330**2/(2*9.81)}
        self.target={'selected':True,'location':'KSC','runway_num':'09',
            'start':{'lat':0,'lng':10000},'end':{'lat':0,'lng':11800},
            'heading':90,'altitude':70,'capture_interface':self.intake,
            'screen':{'energy_margin':2000,'feasible':True}}
        aero=(ROOT/'Script/Libraries/lib_aerostr.ks').read_text()
        terminal=(ROOT/'Script/Libraries/Poseidon_SSTO/terminal_route.ks').read_text()
        self.kos.load_source('\n'.join(source_function(aero,n) for n in
            ('calculate_glideslope_alt','calculate_glideslope_profile','calculate_distance_from_alt'))+
            '\n'+source_function(terminal,'terminal_energy_budget'),'terminal-work.ks')
        g=self.kos.globals
        g['aves']={'TerminalRoute':craft_config('TerminalRoute'),
            'glideslope':{'angle1':0.268,'angle2':math.tan(math.radians(3)),'target1':450,
            'preflare_start':1500,'preflare_end':400,'shallow_aimpoint':875}}
        g['ship']=self.ship
        g['step']='aed'
        g['dap']=self.dap
        g['dapthrottle']=1
        g['time']={'seconds':0}
        g['kuniverse']={'timewarp':{'warp':3}}
        g['current_simstate']=lambda:{'altitude':self.ship['altitude'],
            'latlong':self.ship['geoposition'],'surfvel':Vec(0,self.ship['airspeed'],0)}
        g['recovery_power']=lambda *a:self.power
        g['recovery_rapier_layout']=lambda:{'healthy':self.power['healthy_rapiers']}
        for name in ('recovery_set_isolated','togglerapiermode','rapierson','nervsoff',
                     'recovery_apply_limits','abort_set_fuel_dump'):
            g[name]=lambda *a,name=name:self.actions.append((name,a))
        g['recovery_phase']=lambda s,p:s.__setitem__('phase',p)
        g['recovery_transition']=lambda s,m,r:self.transitions.append((m,r))
        g['flight_log_event']=lambda n,d:self.events.append((n,d))
        g['calcdistance_m']=lambda p,q:abs(p['lng']-q['lng'])
        g['heading_to_target']=lambda p:90
        g['heading_between']=lambda a,b:90
        g['compass_for_simstate']=lambda s:90
        g['normalized_heading_error']=lambda a,b:(a-b+180)%360-180
        g['compass_for_prograde']=lambda:90
        g['roll_for']=lambda:0
        g['recovery_aed_search']=lambda *a:{'complete':False,'best':self.target,
            'rejections':{},'candidates':[self.target]}
        g['recovery_aed_search_step']=lambda s,cfg:(s.__setitem__('complete',True) or s)
        self.kos.scheduler=OpcodeScheduler(ipu=2000,tick_seconds=.02)

    def update(self,t):
        self.kos.globals['time']={'seconds':t}
        self.kos.globals['abort_state']=self.state
        self.aed_step.execute(recovery_tick_mode='aed')
        return self.state

    def test_secure_preserves_command_continuity_and_selects_without_blocking(self):
        self.update(0)
        self.assertEqual(self.kos.globals.get_value('kuniverse')['timewarp']['warp'],0)
        self.assertEqual(self.state['aed_aoa'],10)
        self.assertEqual(self.state['aed_bank'],4)
        self.assertEqual(self.kos.globals.get_value('dapthrottle'),1)
        self.assertEqual(self.state['phase'],'energy_transit')
        self.assertTrue(self.state['suppress_orbit'])
        self.assertTrue(self.state['orbit_abandoned'])
        self.assertIn(('recovery_set_isolated',('rapier',False)),self.actions)
        self.assertIn(('recovery_set_isolated',('nerv',True)),self.actions)
        self.assertIn(('togglerapiermode',('CLOSED',)),self.actions)
        self.assertTrue(any(n=='aed_runway_selected' for n,d in self.events))

    def test_stable_capture_handoff_stays_in_main_for_two_seconds(self):
        self.update(0)
        self.ship['geoposition']['lng']=0
        self.update(1)
        self.assertEqual(self.state['phase'],'capture')
        self.assertFalse(self.state.get('handoff_ready',False))
        self.update(2.99)
        self.assertFalse(self.state.get('handoff_ready',False))
        self.update(3.01)
        self.assertTrue(self.state['handoff_ready'])
        self.assertEqual(self.state['handoff_phase'],'TEAM')
        self.assertEqual(self.state['capture_interface'],self.intake)
        self.assertEqual(self.state['phase'],'TEAM')

    def test_capture_timer_resets_on_energy_or_heading_excursion(self):
        self.update(0)
        self.ship['geoposition']['lng']=0
        self.update(1)
        self.ship['airspeed']=500
        self.update(2.5)
        self.assertEqual(self.state['aed_capture_since'],-1)
        self.ship['airspeed']=330
        self.update(3)
        self.assertEqual(self.state['aed_capture_since'],3)
        self.update(4.5)
        self.assertFalse(self.state.get('handoff_ready',False))

    def test_new_propulsion_loss_transfers_once_without_restart(self):
        self.update(0)
        self.power['healthy_rapiers']=0
        self.update(1)
        self.assertEqual(self.transitions,[('edr','aed_rapier_unavailable')])
        self.assertEqual(self.state['lf_reserve'],100)
        self.assertEqual(self.state['ox_reserve'],100)

    def test_forecast_assist_budget_does_not_cut_usable_diversion_power(self):
        self.update(0)
        self.ship['airspeed']=280
        self.state['aed_assist_time']=100
        self.state['aed_assist_dv']=500
        self.update(1)
        self.assertGreater(self.kos.globals.get_value('dapthrottle'),0)
        self.assertEqual(self.state['lf_reserve'],100)
        self.assertEqual(self.transitions,[])
        self.assertTrue(self.state['target']['selected'])
        self.assertTrue(any(n=='aed_powered_extension' for n,d in self.events))

    def unfinished_search(self):
        candidate=dict(self.target,distance=10000,bearing=90,runway_distance=10000)
        search={'complete':False,'reason':'timeout','index':0,'family':'drag',
                'prediction':{'steps':10},'started':0,'best':{'selected':False},
                'rejections':{},'candidates':[candidate]}
        self.kos.globals['recovery_aed_search']=lambda *a:search
        return search

    def test_search_timeout_retains_rapiers_and_turns_toward_provisional_diversion(self):
        search=self.unfinished_search()
        self.update(0)
        self.assertEqual(self.transitions,[])
        self.assertTrue(self.state['aed_powered'])
        self.assertTrue(self.state['target']['provisional'])
        self.assertFalse(search['complete'])
        self.assertEqual(search['family'],'drag')
        self.assertEqual(search['prediction']['steps'],10)
        self.assertTrue(any(n=='aed_search_result' and 'reason=timeout' in d for n,d in self.events))
        self.ship['airspeed']=280
        self.kos.globals['heading_to_target']=lambda p:115
        self.update(1)
        self.update(2)
        self.assertLess(self.dap['aoa']['target_bank'],0)
        self.assertGreater(self.kos.globals.get_value('dapthrottle'),0)
        self.assertNotIn(('rapiersoff',()),self.actions)
        self.assertFalse(self.state.get('handoff_ready',False))

    def test_live_team_capture_accepts_provisional_destination_without_forecast(self):
        search=self.unfinished_search()
        self.update(0)
        self.ship['geoposition']['lng']=-15000
        self.ship['verticalspeed']=2
        self.kos.globals['heading_to_target']=lambda p:115
        self.kos.globals['roll_for']=lambda:25
        self.update(1)
        self.assertFalse(self.state.get('handoff_ready',False))
        self.assertEqual(self.state['phase'],'capture')
        self.update(1.49)
        self.assertFalse(self.state.get('handoff_ready',False))
        self.update(1.51)
        self.assertTrue(self.state['handoff_ready'])
        self.assertEqual(self.state['handoff_phase'],'TEAM')
        self.assertTrue(self.state['target']['provisional'])
        self.assertFalse(search['best']['selected'])
        self.assertTrue(any(n=='aed_TEAM_capture' and 'provisional=True' in d for n,d in self.events))

    def test_live_capture_timer_resets_on_unsafe_speed(self):
        self.unfinished_search()
        self.update(0)
        self.ship['geoposition']['lng']=0
        self.update(1)
        self.ship['airspeed']=500
        self.update(1.4)
        self.assertEqual(self.state['aed_capture_since'],-1)
        self.ship['airspeed']=330
        self.update(2)
        self.update(2.49)
        self.assertFalse(self.state.get('handoff_ready',False))

    def test_strategy_deadline_does_not_discard_usable_power(self):
        self.unfinished_search()
        self.update(0)
        self.update(1201)
        self.update(1202)
        self.assertEqual(self.transitions,[])
        self.assertTrue(self.state['aed_powered'])
        self.assertEqual(sum(n=='aed_powered_replan' for n,d in self.events),1)

    def test_fuel_reserve_is_released_before_powered_diversion_is_abandoned(self):
        self.unfinished_search()
        self.update(0)
        self.ship['liquidfuel']=50
        self.ship['oxidizer']=50
        self.kos.globals['recovery_power']=lambda s,*a:dict(self.power,
            healthy_rapiers=2 if s['lf_reserve']==0 else 0,
            thrust=300 if s['lf_reserve']==0 else 0,dv=100 if s['lf_reserve']==0 else 0)
        self.update(1)
        self.assertEqual(self.transitions,[])
        self.assertEqual(self.state['lf_reserve'],0)
        self.assertEqual(self.state['ox_reserve'],0)
        self.assertTrue(any(n=='aed_reserve_released' for n,d in self.events))

    def test_reserve_shutdown_restarts_real_survivors_before_power_assessment(self):
        from test_recovery_engines import RecoveryEngineTest, CRAFT, CONTROL
        from test_ascent_abort import source_block
        factory=RecoveryEngineTest()
        parts=[factory.engine(i,'rapier',side) for i,side in enumerate((-4,-2,2,4),1)]
        for part in parts:
            # Reproduce the KSP state observed after reserve protection shuts
            # an engine down: flameout clears only when activation occurs.
            part['shutdown']=lambda part=part:(part.__setitem__('ignition',False),
                                               part.__setitem__('flameout',True))
            part['activate']=lambda part=part:(part.__setitem__('ignition',True),
                                               part.__setitem__('flameout',False))
            part['consumedresources']['Oxidizer']['amount']=99
        self.ship.update(position=Vec(0,0,0),facing={'starvector':Vec(1,0,0)},
            partstitledpattern=lambda pattern:parts if pattern=='R.A.P.I.E.R' else [],
            mass=40,control={'mainthrottle':.6},altitude=15000,oxidizer=99)
        self.kos.load_source(CRAFT,'real-craft-policy')
        self.kos.load_source('\n'.join(source_block(CONTROL,'function '+name) for name in
            ('engine_blocked_by_abort','rapierson','rapiersoff','togglerapiermode')),'real-engine-commands')
        self.kos.globals['vdot']=dot
        self.kos.globals['constant']={'g0':9.80665,'degtorad':math.pi/180}
        self.kos.globals.get_value('recovery_register_engines')()
        registry=self.kos.globals.get_value('recovery_engines')
        for identity,part in [('part_1',parts[0]),('part_4',parts[3])]:
            registry[identity]['failed']=True
            part['shutdown']()
        self.kos.globals['abort_state']=self.state
        self.state['managed']=True
        self.state['source_step']='nerv_assist'
        self.unfinished_search()
        self.update(0)
        self.assertEqual(self.transitions,[])
        self.assertEqual(self.state['lf_reserve'],0)
        self.assertEqual(self.state['ox_reserve'],0)
        self.assertGreater(self.state['power']['thrust'],0)
        self.assertEqual(self.state['power']['healthy_rapiers'],2)
        self.assertTrue(parts[1]['ignition'])
        self.assertTrue(parts[2]['ignition'])
        self.assertFalse(parts[0]['ignition'])
        self.assertFalse(parts[3]['ignition'])
        self.assertTrue(any(n=='aed_propulsion_restart' for n,d in self.events))

    def test_lower_altitude_selects_jet_mode_and_high_altitude_returns_to_rocket(self):
        self.unfinished_search()
        self.update(0)
        self.assertEqual(self.state['aed_propulsion_mode'],'AirBreathing')
        self.assertIn(('togglerapiermode',('AIR',)),self.actions)
        self.ship['altitude']=15000
        self.update(2)
        self.assertEqual(self.state['aed_propulsion_mode'],'ClosedCycle')
        self.assertTrue(any(n=='aed_propulsion_mode' for n,d in self.events))

    def test_failed_jet_power_retries_closed_cycle_without_declaring_loss(self):
        self.unfinished_search()
        self.kos.globals['recovery_power']=lambda state,*a:dict(self.power,
            thrust=0 if state['aed_propulsion_mode']=='AirBreathing' else 300,
            dv=0 if state['aed_propulsion_mode']=='AirBreathing' else 100)
        self.update(0)
        self.assertEqual(self.transitions,[])
        self.update(1.1)
        self.assertEqual(self.transitions,[])
        self.assertEqual(self.state['aed_propulsion_mode'],'ClosedCycle')
        self.assertGreater(self.state['power']['thrust'],0)
        self.update(2)
        self.assertEqual(self.state['aed_propulsion_mode'],'ClosedCycle')

    def test_actual_fuel_exhaustion_transfers_instead_of_repeating_powered_search(self):
        self.unfinished_search()
        self.update(0)
        self.ship['liquidfuel']=0
        self.power['dv']=0
        self.update(1)
        self.assertEqual(self.transitions,[('edr','aed_rapier_unavailable')])


if __name__ == "__main__":
    unittest.main()
