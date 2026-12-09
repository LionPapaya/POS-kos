"""Execute final descent protection against independent and flight-338 states."""
import unittest
from tools.pos_sim.kos_runtime import Runtime, OpcodeScheduler
from tools.pos_sim.terminal_energy_replay import EnergyReplay
from test_approach_speed import function_source, craft_config
from test_glideslope import glideslope_source


class FinalDescentTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.kos=Runtime('\n'.join(function_source(n) for n in
            ('terminal_final_descent_recovery','terminal_recovery_throttle_floor',
             'terminal_mass_speed_scale','terminal_sink_arrest_prediction',
             'terminal_final_profile_command','terminal_descent_rapier_mode',
             'terminal_fuel_dump_decision',
             'terminal_energy_throttle','terminal_brake_decision','approach_brake_band'))
             +'\n'+glideslope_source())
        cls.config=craft_config('TerminalRoute')
        cls.gs=craft_config('Glideslope')

    def unsafe(self, error=115, wanted=-4, measured=-40, phase='final'):
        return self.kos.call('terminal_final_descent_recovery',phase,error,wanted,measured,self.config)

    def test_logged_sink_requires_recovery_despite_good_speed_and_energy(self):
        self.assertTrue(self.unsafe())
        self.assertEqual(self.kos.call('terminal_recovery_throttle_floor','final',True,self.config),.7)
        self.assertEqual(self.kos.call('terminal_recovery_throttle_floor','go_around',False,self.config),.7)

    def test_steady_steep_glide_and_planned_preflare_do_not_trigger(self):
        for args in ({'error':0,'wanted':-40}, {'wanted':-40},
                     {'measured':-7}, {'error':60}, {'phase':'base'}):
            self.assertFalse(self.unsafe(**args))
        self.assertEqual(self.kos.call('terminal_recovery_throttle_floor','final',False,self.config),0)

    def test_sink_arrest_margin_recovers_before_large_profile_error_and_below_ground_is_inhibited(self):
        self.assertTrue(self.kos.call('terminal_final_descent_recovery',
            'final',54,-4,-14,self.config,100,250))
        self.assertFalse(self.kos.call('terminal_final_descent_recovery',
            'final',54,-4,-14,self.config,250,250))
        self.assertTrue(self.kos.call('terminal_final_descent_recovery',
            'final',115,-4,-40,self.config,-500,70))
        self.assertFalse(self.kos.call('terminal_final_descent_recovery',
            'final',115,-4,-40,self.config,-500,10))

    def test_escape_arrest_scales_for_mass_and_profile_preview_corrects_high_path(self):
        light=self.kos.call('terminal_sink_arrest_prediction',
            -38,-8,125,36,125,self.config)
        heavy=self.kos.call('terminal_sink_arrest_prediction',
            -38,-8,149,46.73,149,self.config)
        self.assertGreater(heavy['response_delay'],light['response_delay'])
        self.assertGreater(heavy['arrest_distance'],light['arrest_distance'])
        self.assertGreater(heavy['absolute_arrest_height'],0)
        profile=self.kos.call('calculate_glideslope_profile',1270,0,self.gs)
        command=self.kos.call('terminal_final_profile_command',1270,
            profile['altitude']+163,118,46.73,self.config,self.gs,0,True)
        self.assertLess(command['profile_error'],-160)
        self.assertEqual(command['preview_weight'],0)
        self.assertLess(command['altitude_correction'],-50)
        self.assertEqual(command['fraction'],0)
        self.assertEqual(command['desired_vs'],self.config['final_profile_min_vertical_speed'])

    def test_heavy_speed_floor_prevents_braking_below_required_lift_speed(self):
        scale=self.kos.call('terminal_mass_speed_scale',63.59,self.config)
        self.assertAlmostEqual((125*scale)**2/125**2,63.59/36)
        throttle=self.kos.call('terminal_energy_throttle',100,145,self.config,scale)
        self.assertGreater(throttle['command'],.5)
        brake=self.kos.call('terminal_brake_decision',True,'final',True,145,500,self.config,500,scale)
        self.assertFalse(brake['command'])
        self.assertEqual(self.kos.call('terminal_mass_speed_scale',30,self.config),1)

    def test_dump_stops_for_reserve_mass_or_escape_owner(self):
        def decision(phase='base',mass=63,lf=4400,recovery=False,
                     atmospheric=True,clearance=1000,vertical_speed=-20):
            return self.kos.call('terminal_fuel_dump_decision',phase,mass,lf,1000,
                recovery,atmospheric,clearance,vertical_speed,self.config)
        self.assertTrue(decision())
        self.assertTrue(decision(recovery=True))
        for args in ({'phase':'go_around'},{'mass':36},{'lf':1020},
                     {'atmospheric':False},{'clearance':120},{'vertical_speed':2}):
            self.assertFalse(decision(**args))

    def test_closed_cycle_is_only_selected_for_needed_thrust_with_paired_reserves(self):
        def mode(step='TEAM',throttle=.3,atmosphere=True,clearance=500,
                 engines=2,lf=5000,ox=1500,lf_floor=1000,ox_floor=300):
            return self.kos.call('terminal_descent_rapier_mode',step,'final',throttle,
                atmosphere,clearance,engines,lf,ox,lf_floor,ox_floor,self.config)
        self.assertEqual(mode(),'closed')
        for args in ({'throttle':0},{'step':'orbit_insert'},{'atmosphere':False},
                     {'clearance':100},{'engines':0},{'lf':1200},{'ox':350}):
            with self.subTest(args=args):
                self.assertNotEqual(mode(**args),'closed')
        self.assertEqual(mode(throttle=0),'idle')


class FinalDescentIntegrationTest(unittest.TestCase):
    def setUp(self):
        self.host=EnergyReplay()
        self.host.kos.globals.get_value("aves")["Landing"]=craft_config("Landing")
        self.host.kos.load_source(glideslope_source(),'real-glideslope-controllers')
        self.g=self.host.kos.globals
        self.commands=[]
        self.g.update({'dap':{'aoa':{},'aerostr':{'turn_pitch':9}},
            'terminal_route_target_arrow_enabled':False,'terminal_route_target_arrow_active':False,
            'rapierson':lambda:self.commands.append('rapiers'),
            'togglerapiermode':lambda mode:self.commands.append(mode)})
        self.row=dict(latitude=0,longitude=-8000/600000*180/3.141592653589793,
            runway_start_latitude=0,runway_start_longitude=0,runway_heading=90,runway_altitude=25,
            altitude=1900,airspeed=145,vertical_speed=-40,thrust=0,ut=0,throttle_actual=0,
            terminal_airbrake='True',terminal_gear='False',terminal_runway_heading_error=0,
            roll=0,aoa_actual=13)
        self.set_row()
        self.route=self.host.call('terminal_route_init')
        self.route['phase']='final'
        initial_profile=self.host.call('calculate_glideslope_profile',8000,25,
            self.host.kos.globals.get_value('aves')['glideslope'])
        self.row['altitude']=initial_profile['altitude']-125
        self.set_row()
        self.route['airbrake']=True

    def set_row(self):
        self.host.set_row(self.row)
        # These integration tests exercise route control with the analytic
        # fallback. The EnergyReplay force stub is not a FAR aircraft model.
        self.g['addons']={'available':lambda name:False,'far':{}}

    def update(self, seconds):
        self.row['ut']=seconds
        self.set_row()
        self.host.kos.scheduler=OpcodeScheduler(ipu=2000,tick_seconds=.02)
        self.host.call('terminal_route_update',self.route)

    def test_heavy_final_uses_bounded_preview_without_predictive_pitch_floor(self):
        distance=3800
        self.row.update(longitude=-distance/600000*180/3.141592653589793,
            altitude=25+(distance-450)*.268,airspeed=149,surface_speed=149,
            vertical_speed=-38,mass=46.73)
        self.set_row()
        self.route=self.host.call('terminal_route_init')
        self.route['phase']='final'
        initial_profile=self.host.call('calculate_glideslope_profile',distance,25,
            self.g.get_value('aves')['glideslope'])
        self.row['altitude']=initial_profile['altitude']
        self.set_row()
        self.update(0)
        self.assertEqual(self.route['profile_region'],'steep')
        # The revised profile begins its pull-up 200 m ahead of this sample.
        # Anticipation may start here, but must remain bounded and must not
        # activate the separate pitch-floor recovery law.
        self.assertGreater(self.route['preflare_predictive_fraction'],0)
        self.assertLess(self.route['preflare_predictive_fraction'],0.1)
        self.assertEqual(self.route['preflare_pitch_floor_fraction'],0)
        self.assertGreater(self.route['preflare_preview_seconds'],0)
        self.assertLessEqual(self.route['preflare_preview_distance'],149*3)

        near=1000
        near_profile=self.host.call('calculate_glideslope_profile',near,25,
            self.g.get_value('aves')['glideslope'])
        self.row.update(longitude=-near/600000*180/3.141592653589793,
            altitude=near_profile['altitude'],vertical_speed=-12,ut=1)
        self.set_row()
        self.host.call('terminal_route_update',self.route)
        self.assertGreater(self.route['preflare_predictive_fraction'],0)
        self.assertEqual(self.route['preflare_pitch_floor_fraction'],0)
        self.host.call('terminal_route_fly',self.route)

    def test_persistent_sink_releases_brakes_powers_then_goes_around(self):
        self.update(0)
        self.assertTrue(self.route['descent_recovery_active'])
        self.assertFalse(self.route['airbrake'])
        self.assertEqual(self.route['phase'],'final')
        self.host.call('terminal_route_fly',self.route)
        self.assertGreaterEqual(self.g.get_value('dapthrottle'),.7)
        self.assertIn('rapiers',self.commands)
        self.assertEqual(self.g.get_value('dap')['aerostr']['turn_pitch'],0)
        self.update(2.9)
        self.assertEqual(self.route['phase'],'final')
        self.update(3)
        self.assertEqual(self.route['phase'],'go_around')
        self.assertEqual(self.route['go_around_reason'],'unrecovered_descent')
        self.host.call('terminal_route_fly',self.route)
        self.assertGreaterEqual(self.g.get_value('dapthrottle'),.7)
        self.assertEqual(self.g.get_value('dap')['aoa']['target_bank'],0)
        self.assertTrue(any(n=='terminal_go_around' for n,d in self.host.events))

    def test_recovered_sink_resets_persistence_and_power_floor(self):
        self.update(0)
        self.row['vertical_speed']=-7
        self.update(2)
        self.assertFalse(self.route['descent_recovery_active'])
        self.assertEqual(self.route['descent_recovery_elapsed'],0)
        self.assertEqual(self.route['recovery_throttle_floor'],0)
        self.row['vertical_speed']=-40
        self.update(3)
        self.assertEqual(self.route['phase'],'final')
        self.assertEqual(self.route['descent_recovery_elapsed'],0)

    def test_managed_heavy_flight_dumps_to_reserve_and_escapes_low_energy_final(self):
        state={'active':True,'lf_reserve':0,'ox_reserve':0,
            'engines':{'rapier':{'working':2}},'policy':{'use_nervs':False}}
        self.g.update({'abort_state':state,'abort_refresh_state':lambda s:s,
            'abort_set_fuel_dump':lambda enabled:self.commands.append(('dump',enabled))})
        self.g['step']='TEAM'
        # Active aborts spend available OX in closed cycle before dumping LF.
        self.row.update(mass=63.59,liquidfuel=4411.73,oxidizer=250,altitude=9000)
        self.set_row()
        self.route=self.host.call('terminal_route_init')
        self.route['phase']='base'
        self.update(0)
        self.assertEqual(self.route['propulsion_mode'],'closed')
        self.assertFalse(self.route['fuel_dump'])
        self.assertEqual(self.route['dump_lf_floor'],300)
        self.assertEqual(self.route['dump_ox_floor'],0)
        self.row['liquidfuel']=320
        self.update(1)
        self.assertFalse(self.route['fuel_dump'])
        final_profile=self.host.call('calculate_glideslope_profile',8000,25,
            self.g.get_value('aves')['glideslope'])
        self.row.update(liquidfuel=4411.73,oxidizer=0,altitude=final_profile['altitude']-400)
        self.route['phase']='final'
        self.update(10)
        self.assertTrue(self.route['fuel_dump'])
        self.update(13)
        self.assertLess(self.route['energy_margin'],-500)
        self.assertEqual(self.route['phase'],'go_around')
        self.host.call('terminal_route_fly',self.route)
        self.assertEqual(self.g.get_value('dapthrottle'),.7)
        self.assertEqual(self.g.get_value('dap')['aoa']['target_bank'],0)

    def test_normal_and_managed_flights_dump_then_use_partial_cc_and_fall_back_at_reserve(self):
        for managed, lf_reserve, ox_reserve in ((False,300,300),(True,1200,400)):
            with self.subTest(managed=managed):
                host=EnergyReplay()
                host.kos.load_source(glideslope_source(),'real-glideslope-controllers')
                g=host.kos.globals
                commands=[]
                g.update({'step':'TEAM','dap':{'aoa':{},'aerostr':{}},
                    'terminal_route_target_arrow_enabled':False,
                    'terminal_route_target_arrow_active':False,
                    'rapierson':lambda:commands.append('rapiers'),
                    'togglerapiermode':lambda mode:commands.append(mode),
                    'recovery_engines':{'r':{'kind':'rapier','present':True,'failed':False,
                        'isolated':False,'part':{'thrustlimit':1,'flameout':False}}}})
                if managed:
                    g.update({'abort_state':{'active':True,'lf_reserve':lf_reserve,
                        'ox_reserve':ox_reserve,'engines':{'rapier':{'working':1}},
                        'policy':{'use_nervs':False}},'abort_refresh_state':lambda state:state})
                row=dict(latitude=0,longitude=-8000/600000*180/3.141592653589793,
                    runway_start_latitude=0,runway_start_longitude=0,runway_heading=90,
                    runway_altitude=25,altitude=9000,airspeed=149,surface_speed=149,
                    vertical_speed=-20,thrust=0,ut=0,throttle_actual=0,mass=46.73,
                    liquidfuel=5000,oxidizer=1320,terminal_airbrake='False',
                    terminal_gear='False',terminal_runway_heading_error=0,roll=0,aoa_actual=13)
                host.set_row(row)
                route=host.call('terminal_route_init')
                route['phase']='base'
                host.kos.scheduler=OpcodeScheduler(ipu=2000,tick_seconds=.02)
                host.call('terminal_route_update',route)
                paired_floor=route['dump_lf_paired_floor']
                self.assertGreater(paired_floor,lf_reserve)
                self.assertTrue(route['fuel_dump'])
                self.assertNotEqual(route['propulsion_mode'],'closed')

                final_profile=host.call('calculate_glideslope_profile',8000,25,
                    host.kos.globals.get_value('aves')['glideslope'])
                row.update(longitude=-8000/600000*180/3.141592653589793,
                    altitude=final_profile['altitude']-125,vertical_speed=-40,liquidfuel=paired_floor,ut=1)
                route['phase']='final'
                host.set_row(row)
                host.call('terminal_route_update',route)
                self.assertTrue(route['descent_recovery_active'])
                self.assertEqual(route['propulsion_mode'],'closed')
                self.assertFalse(route['fuel_dump'])
                host.call('terminal_route_fly',route)
                self.assertIn('closed',commands)
                self.assertGreater(g.get_value('dapthrottle'),0)

                cycles=0
                while route['propulsion_mode']=='closed' and cycles<8:
                    row['liquidfuel']=max(lf_reserve,row['liquidfuel']-100)
                    row['oxidizer']=max(ox_reserve,row['oxidizer']-80)
                    row['ut']+=.1
                    host.set_row(row)
                    host.call('terminal_route_update',route)
                    self.assertGreaterEqual(row['liquidfuel'],lf_reserve)
                    self.assertGreaterEqual(row['oxidizer'],ox_reserve)
                    cycles+=1
                self.assertGreater(cycles,0)
                self.assertEqual(route['propulsion_mode'],'air')
                self.assertTrue(any(name=='terminal_propulsion_mode' and '|to=air' in detail
                    for name,detail in host.events))

    def test_logger_samples_cached_recovery_state_without_changing_route(self):
        from pathlib import Path
        import copy
        source=(Path(__file__).resolve().parents[1]/'Script/Libraries/Poseidon_SSTO/flight_log.ks').read_text()
        self.host.kos.load_source(source[source.index('function flight_log_terminal_energy_header {'):
            source.index('function flight_log_entry_predictive_header {')],'cached-terminal-telemetry')
        self.update(0)
        before=copy.deepcopy(self.route)
        header=self.host.call('flight_log_terminal_energy_header').split(',')[1:]
        values=self.host.call('flight_log_terminal_energy_columns').split(',')[1:]
        sample=dict(zip(header,values))
        self.assertEqual(len(values),len(header))
        self.assertEqual(sample['terminal_descent_recovery_active'],'1')
        self.assertEqual(float(sample['terminal_recovery_throttle_floor']),.7)
        self.assertEqual(self.route,before)


if __name__=='__main__': unittest.main()
