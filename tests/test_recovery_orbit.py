"""Execute real ATO/EDR math and Orbit Main state ownership at standard IPU."""
import math
import re
from pathlib import Path
import unittest
from tools.pos_sim.kos_runtime import Runtime, OpcodeScheduler
from tools.pos_sim.math3d import Vec
from tools.pos_sim.source_steps import SourceStep
from test_navigation_math import source_function
import test_recovery_engines as engine_fixture

ROOT=Path(__file__).resolve().parents[1]
MATH=(ROOT/'Script/Libraries/Poseidon_SSTO/recovery_orbit.ks').read_text()
MAIN=(ROOT/'Script/Poseidon_SSTO/Poseidon_SSTO_Orbit_Main.ks').read_text()

class RecoveryOrbitMathTest(unittest.TestCase):
    def setUp(self):
        self.r=Runtime('\n'.join(source_function(MATH,n) for n in (
            'recovery_orbit_config','recovery_apsides','recovery_escape_prediction',
            'recovery_return_burn','recovery_return_prediction')))
        self.r.scheduler=OpcodeScheduler(ipu=2000,tick_seconds=.02)
        self.cfg=self.r.call('recovery_orbit_config')
    def test_apsides_match_independent_kepler_elements(self):
        mu=3.5316e12;radius=671000;vr=200;vt=2150
        result=self.r.call('recovery_apsides',mu,radius,vr,vt)
        semimajor=1/(2/radius-(vr*vr+vt*vt)/mu)
        e=math.sqrt(1-(radius*vt)**2/(mu*semimajor))
        self.assertAlmostEqual(result['ap_radius'],semimajor*(1+e))
        self.assertAlmostEqual(result['pe_radius'],semimajor*(1-e))
    def predict(self,**changes):
        args=dict(h=71000,vr=200,vt=2150,mass=50,force=120,fuel_seconds=360,pitch=30,drag=0)
        args.update(changes)
        return self.r.call('recovery_escape_prediction',3.5316e12,600000,70000,
            args['h'],args['vr'],args['vt'],args['mass'],args['force'],args['force']/(800*9.80665),
            args['fuel_seconds'],args['pitch'],args['drag'],self.cfg)
    def test_finite_admission_requires_both_apsides_and_fuel_time(self):
        nominal=self.predict()
        self.assertTrue(nominal['possible'])
        self.assertGreaterEqual(nominal['predicted_pe'],80000)
        self.assertGreaterEqual(nominal['predicted_ap'],100000)
        self.assertFalse(self.predict(fuel_seconds=20)['possible'])
        self.assertFalse(self.predict(force=12)['possible'])
        self.assertFalse(self.predict(h=35000,vt=1600,vr=100)['possible'])
    def test_apoapsis_alone_does_not_admit_escape(self):
        result=self.predict(h=45000,vt=2100,vr=200)
        self.assertGreater(result.get('predicted_ap',0),100000)
        self.assertLess(result.get('predicted_pe',0),80000)
        self.assertFalse(result['possible'])
    def test_return_burn_and_actual_entry_geometry(self):
        mu=3.5316e12;radius=700000;vt=math.sqrt(mu/radius)
        burn=self.r.call('recovery_return_burn',mu,600000,100000,vt,35000,3,500)
        self.assertTrue(burn['possible'])
        self.assertGreater(burn['dv'],0)
        after=self.r.call('recovery_apsides',mu,radius,0,vt-burn['dv'])
        self.assertAlmostEqual(after['pe_radius']-600000,35000,places=4)
        entry=self.r.call('recovery_return_prediction',mu,600000,70000,100000,0,
            vt-burn['dv'],0,1800)
        self.assertTrue(entry['possible'])
        self.assertLess(entry['entry_slope'],0)
        self.assertFalse(self.r.call('recovery_return_burn',mu,600000,100000,vt,35000,0,500)['possible'])
        self.assertFalse(self.r.call('recovery_return_burn',mu,600000,100000,vt,35000,3,0)['possible'])
    def test_steep_passive_entry_rejected(self):
        self.assertFalse(self.r.call('recovery_return_prediction',3.5316e12,600000,
            70000,69000,-1200,1000,0,1800)['possible'])

class RecoveryExecutiveTest(unittest.TestCase):
    engine=engine_fixture.RecoveryEngineTest.engine
    call=engine_fixture.RecoveryEngineTest.call
    def execute_step(self,label,state):
        self.g['abort_state']=state
        mode=state['mode']
        self.g['step']=mode
        self.steps[label].execute(recovery_tick_mode=mode)
        return state
    state=engine_fixture.RecoveryEngineTest.state
    def setUp(self):
        engine_fixture.RecoveryEngineTest.setUp(self)
        self.kos.load_source(MATH,'recovery_orbit.ks')
        self.kos.load_source((ROOT/'Script/Libraries/Poseidon_SSTO/recovery_aed.ks').read_text(),'recovery_aed.ks')
        self.kos.load_source((ROOT/'Script/Libraries/Poseidon_SSTO/contingency.ks').read_text(),'contingency.ks')
        self.steps={label:SourceStep(self.kos,MAIN,label,stop_before='ABORT HANDOFF' if label=='MANAGED ABORT TICK' else None)
                    for label in ('ATO STEP','EDR STEP','MANAGED ABORT TICK')}
        self.events=[]
        self.g['flight_log_event']=lambda *a:self.events.append(a)
        self.g['step']='ato'
        self.g['abort_set_fuel_dump']=lambda *a:None
        self.g['pitch_for']=lambda:10
        self.g['pitch_for_prograde']=lambda:10
        self.g['compass_for_prograde']=lambda:90
        self.g['cur_aeroaccel_ld']=lambda:{'load':Vec(0,0,0)}
        self.g['get_geoposition_along_heading']=lambda *a:{'lat':0,'lng':0}
        self.g['calcdistance_m']=lambda *a:1000
        self.g['heading_between']=lambda *a:90
        self.g['location_constants']={'kerbin':{}}
        self.g['kerbinrunwayalt']={}
        self.g['addons']={'tr':{'available':False}}
        self.g['recovery_nominal_cutoff']=False
        self.g['dap'].update(aoa={},aerostr={},vector={},update=lambda:None,set_off=lambda:None)
        self.ship.update(geoposition={'lat':0,'lng':0},body={'mu':3.5316e12,'radius':600000,'name':'Kerbin',
            'atm':{'height':70000},'angularvel':Vec(0,0,0)},status='FLYING',
            up={'vector':Vec(1,0,0)},velocity={'orbit':Vec(200,2150,0),'surface':Vec(200,2150,0)},
            orbit={'eccentricity':.2,'eta':{'apoapsis':200}},apoapsis=95000,periapsis=10000,
            airspeed=2150,altitude=71000,facing={'vector':Vec(0,1,0),'starvector':Vec(1,0,0)})
    def fail_engines(self,*indices):
        for index in indices:self.parts[index]['ignition']=False
        self.call('abort_engine_snapshot')
    def test_main_defines_no_functions_and_owns_three_explicit_steps(self):
        source=re.sub(r'//[^\n]*','',MAIN)
        self.assertIsNone(re.search(r'\bfunction\s+\w+',source,re.I))
        for mode in ('ATO','AED','EDR'):
            body=SourceStep(self.kos,MAIN,mode+' STEP').body
            self.assertEqual(body[0][0],'if')
            self.assertEqual(body[0][1],('binary','and',
                ('binary','=',('name','step'),('literal',mode.lower())),
                ('binary','=',('name','recovery_tick_mode'),('literal',mode.lower()))))

    def test_ato_rejection_does_not_run_aed_actuators_until_next_tick(self):
        self.fail_engines(0,1,2)
        self.ship.update(altitude=25000,verticalspeed=100,q=2)
        state=self.state()
        commands=[]
        nervsoff=self.g.get_value('nervsoff')
        self.g['nervsoff']=lambda:(commands.append('nervsoff'),nervsoff())[1]
        self.g['kuniverse']={'timewarp':{'warp':0}}
        self.g['dap']['aoa'].update(smooth_target_aoa=10,smooth_target_bank=0)
        self.g['current_simstate']=lambda:{'altitude':25000}
        self.g['recovery_aed_search']=lambda *a:{'complete':False,'best':{'selected':False},
            'rejections':{},'candidates':[]}
        self.g['recovery_aed_search_step']=lambda s,c:s
        self.execute_step('MANAGED ABORT TICK',state)
        self.assertEqual(state['mode'],'aed')
        self.assertEqual(state['phase'],'initialize')
        self.assertNotIn('aed_started',state)
        self.assertEqual(commands,[])
        self.execute_step('MANAGED ABORT TICK',state)
        self.assertEqual(commands,['nervsoff'])
        self.assertIn('aed_started',state)

    def test_same_side_pair_isolates_all_before_escape_admission(self):
        self.fail_engines(2,3)
        state=self.state()
        self.execute_step('ATO STEP',state)
        self.assertTrue(all(self.g.get_value('recovery_engines')[f'part_{i}']['isolated'] for i in (1,2)))
        self.assertEqual(self.call('abort_engine_snapshot')['rapier']['failed'],2)
        self.assertEqual(state['phase'],'nerv_only_escape')
    def test_opposite_pair_uses_rapier_assisted_candidate(self):
        self.fail_engines(0,3)
        state=self.state()
        self.execute_step('ATO STEP',state)
        self.assertFalse(self.g.get_value('recovery_engines')['part_2']['isolated'])
        # Low fixture fuel may reject the budget; it must not isolate the
        # accepted opposite-side pair or select single-side continuation.
        self.assertNotEqual(state['phase'],'nerv_only_escape')
    def test_early_three_ro_rejects_without_false_engine_failures(self):
        self.fail_engines(0,1,2);self.ship['altitude']=25000
        state=self.state()
        self.execute_step('ATO STEP',state)
        self.assertEqual(state['mode'],'aed')
        self.assertTrue(state['orbit_abandoned'])
        self.assertEqual(self.call('abort_engine_snapshot')['rapier']['failed'],3)
    def test_coast_alignment_and_orbit_completion_are_actual_gates(self):
        state=self.state();state.update(phase='coast_align',rapier_continue=False,
            orbit_started_ut=0,progress_ut=0,progress_value=10000,last_update_ut=0)
        self.execute_step('ATO STEP',state)
        self.assertEqual(self.g.get_value('dapthrottle'),0)
        self.ship['altitude']=90000;self.ship['orbit']['eta']['apoapsis']=0
        self.ship['facing']['vector']=Vec(1,0,0)
        self.execute_step('ATO STEP',state)
        self.assertEqual(state['phase'],'insert')
        self.assertEqual(self.g.get_value('dapthrottle'),0)
        self.ship['facing']['vector']=Vec(0,1,0)
        self.execute_step('ATO STEP',state)
        self.assertGreater(self.g.get_value('dapthrottle'),0)
        self.assertTrue(state['active'])
        self.ship['periapsis']=80001
        self.execute_step('ATO STEP',state)
        self.assertFalse(state['active'])
        self.assertEqual(state['result']['reason'],'ato_orbit_complete')
        self.assertEqual(self.g.get_value('dapthrottle'),0)
    def test_post_cutoff_no_selects_edr_and_lone_nerv_limit_survives(self):
        state=self.state();state['nominal_cutoff']=True
        self.fail_engines(4)
        self.call('abort_refresh_state',state)
        self.assertEqual(self.call('recovery_select_mode',state,'circ'),'edr')
        self.assertEqual(self.parts[5]['thrustlimit'],20)
    def test_edr_suborbital_return_does_not_burn_retrograde(self):
        state=self.state('edr','apoapsis_build')
        self.execute_step('EDR STEP',state)
        self.assertEqual(state['phase'],'passive_return')
        self.assertEqual(self.g.get_value('dapthrottle'),0)
        self.assertFalse(state['return_attempted'])
    def test_safe_orbit_without_propulsion_holds_for_pilot(self):
        state=self.state('edr','circ');self.ship['periapsis']=80000
        self.ship['liquidfuel']=state['lf_reserve']
        self.execute_step('EDR STEP',state)
        self.assertFalse(state['active'])
        self.assertIn('orbit_hold',state['result']['reason'])
        self.assertTrue(state['result']['pilot_control'])
        self.assertEqual(self.g.get_value('dapthrottle'),0)
    def test_edr_burn_waits_for_alignment_and_verifies_actual_return(self):
        state=self.state('edr','circ');state['nominal_cutoff']=True
        self.ship.update(altitude=100000,periapsis=100000,apoapsis=100000)
        circular_speed=(3.5316e12/700000)**.5
        self.ship['velocity']['orbit']=Vec(0,circular_speed,0)
        self.g['location_constants']={'kerbin':{'KSC_runway_09_start':{'lat':0,'lng':1000},
            'KSC_runway_09_end':{'lat':0,'lng':2800}}}
        self.g['kerbinrunwayalt']={'KSC_runway':70}
        self.execute_step('EDR STEP',state)
        self.assertEqual(state['phase'],'align_return')
        self.ship['facing']['vector']=Vec(1,0,0)
        self.execute_step('EDR STEP',state)
        self.assertEqual(self.g.get_value('dapthrottle'),0)
        self.ship['facing']['vector']=Vec(0,-1,0)
        self.execute_step('EDR STEP',state)
        self.assertEqual(state['phase'],'return_burn')
        self.assertGreater(self.g.get_value('dapthrottle'),0)
        self.ship['periapsis']=35000
        self.ship['velocity']['orbit']=Vec(0,circular_speed-state['return_plan']['dv'],0)
        self.execute_step('EDR STEP',state)
        self.assertEqual(state['phase'],'verify_return')
        self.assertFalse(state['entry_verified'])
        self.execute_step('EDR STEP',state)
        self.assertTrue(state['entry_verified'])
        self.assertFalse(state.get('handoff_ready',False))
        self.assertEqual(self.g.get_value('dapthrottle'),0)

    def test_failure_during_nominal_insertion_abandons_mission_context(self):
        state=self.state('ato','circ');state['nominal_cutoff']=True
        state['nominal_insertion']=True
        self.parts[4]['ignition']=False
        self.execute_step('MANAGED ABORT TICK',state)
        self.assertNotIn('nominal_insertion',state)
        self.assertEqual(state['mode'],'edr')

    def test_assist_transition_uses_elapsed_acceleration(self):
        state=self.state('ato','nerv_assist')
        state.update(phase='nominal_continue',rapier_continue=True,nominal_cutoff=False,
            orbit_started_ut=0,progress_ut=0,progress_value=20000,last_update_ut=0,
            pitch=10,assist_speed_ut=0,assist_speed=1000,assist_acceleration=1e9)
        self.g['aves']={'Ascent':{'nerv_pitch':10,'closed_cycle_min_altitude':23000,
            'rapier_cutoff_apoapsis':57000,'closed_cycle_pitch_max':30,'apoapsis_build_pitch':20}}
        self.ship.update(altitude=24000,airspeed=1003,apoapsis=50000,periapsis=-10000)
        self.g['time']['seconds']=2
        self.execute_step('ATO STEP',state)
        self.assertEqual(state['current_ascent_phase'],'nerv_assist')
        self.assertAlmostEqual(state['assist_acceleration'],1.5)
        self.g['time']['seconds']=4
        self.ship['airspeed']=1003.5
        self.execute_step('ATO STEP',state)
        self.assertEqual(state['current_ascent_phase'],'closed_cycle_climb')
        self.assertAlmostEqual(state['assist_acceleration'],.25)
        self.assertTrue(any(x[0]=='recovery_ascent_phase' for x in self.events))

    def test_new_no_cancels_ato_and_keeps_source(self):
        state=self.state();state['nominal_cutoff']=True
        self.parts[4]['ignition']=False
        self.execute_step('MANAGED ABORT TICK',state)
        self.assertEqual(state['mode'],'edr')
        self.assertEqual(state['source_step'],'closed_cycle_climb')
        self.assertEqual(self.g.get_value('dapthrottle'),0)
        self.assertTrue(any(x[0]=='recovery_mode' for x in self.events))

class RecoveryDynamicsTest(unittest.TestCase):
    def test_real_orbit_main_reaches_verified_safe_orbit(self):
        from tools.pos_sim.recovery_scenarios import RecoveryOrbitFixture
        result=RecoveryOrbitFixture().run()
        self.assertTrue(result['success'],result)
        self.assertGreaterEqual(result['periapsis'],80000)
        self.assertGreater(result['fuel'],result['lf_reserve'])
        self.assertIn('to=insert',str(result['phases']))
        self.assertIn('to=orbital_hold',str(result['phases']))
    def test_low_fuel_rejects_finite_escape_without_retry(self):
        from tools.pos_sim.recovery_scenarios import RecoveryOrbitFixture
        fixture=RecoveryOrbitFixture(fuel_units=350)
        result=fixture.run(stop_at_transfer=True)
        self.assertFalse(result['success'])
        self.assertEqual(result['mode'],'contingency_abort')
        self.assertTrue(fixture.state['orbit_abandoned'])
        self.assertTrue(fixture.state['suppress_orbit'])
        self.assertEqual(fixture.state['lf_reserve'],35)
    def test_new_nerv_failure_during_coast_transfers_to_edr(self):
        from tools.pos_sim.recovery_scenarios import RecoveryOrbitFixture
        fixture=RecoveryOrbitFixture(nerv_failure_at=50)
        result=fixture.run(stop_at_transfer=True)
        self.assertEqual(result['mode'],'edr')
        self.assertEqual(fixture.state['scenario']['nervs_out'],1)
        self.assertEqual(fixture.nerv_parts[1]['thrustlimit'],20)
        self.assertEqual(fixture.runtime.globals.get_value('dapthrottle'),0)
        self.assertFalse(fixture.state['return_attempted'])

if __name__=='__main__':unittest.main()
