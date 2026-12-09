"""Execute real onboard takeoff math and observers, with independent evidence."""
from pathlib import Path
import math
import unittest

from tools.pos_sim.kos_runtime import Runtime
from tools.pos_sim.kos_script_runtime import ScriptRuntime
from tools.pos_sim.gui_tester import GuiWorkbench
from tools.pos_sim.takeoff_calibration import ABORT_RUNS
from test_contingency import FixtureHost

ROOT = Path(__file__).resolve().parents[1]
LIB = ROOT/'Script/Libraries/Poseidon_SSTO'
CRAFT = LIB/'craft_Poseidon_SSTO.ks'
NAVIGATION = ROOT/'Script/Libraries/lib_navigation.ks'


def function_source(path, name, next_name):
    source=path.read_text()
    return 'function '+name+' {'+source.split('function '+name+' {',1)[1].split('\nfunction '+next_name,1)[0]


def takeoff_config():
    # Execute the exact production Takeoff lexicon. A duplicated Python model
    # here can silently drift away from the values consumed by the .ks helpers.
    source = CRAFT.read_text()
    start = source.index('Poseidon_SSTO:add("Takeoff",lex(')
    end = source.index('\n)).', start) + len('\n)).')
    runtime = ScriptRuntime(ROOT, FixtureHost())
    runtime.load_source(
        'global Poseidon_SSTO is lex().\n' + source[start:end] +
        '\nglobal AVES is Poseidon_SSTO.',
        'production-takeoff-config',
    )
    return runtime.globals.get_value('aves')['Takeoff']


class TakeoffPerformanceTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.model = takeoff_config()
        cls.kos = Runtime(function_source(CRAFT,'takeoff_performance','assess_takeoff_runway')+
            '\n'+function_source(NAVIGATION,'takeoff_runway_geometry','runway_start_distance_to_centerline'))
        cls.kos.globals.update({'aves':{'Takeoff':cls.model}})

    def estimate(self, mass=69.5, length=4000, rotate=110, pitch=20, density=1, thrust=1,
                 altitude=72.68, site='', direction=''):
        return self.kos.call('takeoff_performance', mass, length, rotate, pitch, density, thrust,
                             site, direction, 0, self.model, altitude)

    def test_rotation_liftoff_and_climb_are_separate(self):
        r = self.estimate()
        self.assertAlmostEqual(r['rotation_distance_m'], .107*110**2)
        self.assertGreater(r['liftoff_speed_mps'], 110)
        self.assertGreater(r['liftoff_distance_m'], r['rotation_distance_m'])
        self.assertGreater(r['required_departure_m'], r['liftoff_distance_m']+r['climb_distance_m'])
        self.assertTrue(r['sufficient'])

    def test_runway_can_fit_ground_roll_without_fitting_initial_climb(self):
        r = self.estimate(length=2500)
        self.assertTrue(r['liftoff_fits'])
        self.assertFalse(r['screen_fits'])
        self.assertTrue(r['sufficient'])
        self.assertEqual(r['reason'], 'estimated_runway_sufficient')
        self.assertEqual(self.estimate(length=1200)['reason'], 'runway_margin_unconfirmed')
        self.assertEqual(self.estimate(length=1200)['departure_status'], 'unknown')

    def test_nye_evidence_accepts_demonstrated_departure_without_fabricating_runway(self):
        nye = lambda mass=68.82, direction='15', offset=0, site='Nye-Island': self.kos.call(
            'takeoff_performance',mass,1521,110,20,1,1,site,direction,offset)
        r = nye()
        self.assertTrue(r['sufficient'])
        self.assertFalse(r['liftoff_fits'])
        self.assertFalse(r['screen_fits'])
        self.assertLess(r['runway_margin_m'],0)
        self.assertEqual(r['departure_status'],'demonstrated_departure')
        for args in ({'mass':70},{'direction':'33'},{'offset':100},{'site':'Sandy-Island'},
                     {'site':'Hazard-Shallows'},{'site':'Island'}):
            self.assertFalse(nye(**args)['sufficient'])
            self.assertEqual(nye(**args)['departure_evidence'],'none')

    def test_light_short_runway_is_candidate_without_claiming_flight_validation(self):
        r = self.estimate(mass=45,length=1521)
        self.assertTrue(r['estimated_feasible'])
        self.assertEqual(r['departure_status'],'estimated_feasible')
        self.assertFalse(r['model_valid'])
        self.assertFalse(r['sufficient'])

    def test_heavier_craft_needs_more_speed_roll_and_climb(self):
        light, heavy = self.estimate(mass=69), self.estimate(mass=70)
        for key in ('liftoff_speed_mps','liftoff_distance_m','climb_distance_m','required_runway_m'):
            self.assertGreater(heavy[key], light[key], key)
        r = self.estimate(mass=90, length=10000)
        self.assertGreater(r['required_runway_m'], heavy['required_runway_m'])
        self.assertFalse(r['model_valid'])
        self.assertFalse(r['sufficient'])

    def test_early_rotation_does_not_imply_early_liftoff_and_changes_are_extrapolated(self):
        normal, early = self.estimate(), self.estimate(rotate=100)
        self.assertLess(early['rotation_distance_m'], normal['rotation_distance_m'])
        self.assertEqual(early['liftoff_distance_m'], normal['liftoff_distance_m'])
        self.assertEqual(early['reason'], 'extrapolated')
        self.assertFalse(early['sufficient'])
        self.assertFalse(self.estimate(pitch=25)['model_valid'])

    def test_late_rotation_includes_pitch_response_distance(self):
        r = self.estimate(rotate=160)
        self.assertGreater(r['liftoff_speed_mps'],160)
        self.assertGreater(r['liftoff_distance_m'],r['rotation_distance_m'])

    def test_density_and_thrust_penalties_are_explicit_unvalidated_extrapolations(self):
        base = self.estimate()
        for r in (self.estimate(density=.8),self.estimate(thrust=.8)):
            self.assertGreater(r['required_runway_m'],base['required_runway_m'])
            self.assertFalse(r['model_valid'])
            self.assertFalse(r['sufficient'])

    def test_invalid_inputs_fail_closed_and_boundary_includes_distance_margin(self):
        for args in ({'mass':0},{'length':0},{'rotate':0},{'density':0},{'thrust':0}):
            self.assertEqual(self.estimate(**args)['reason'],'invalid_inputs')
        required = self.estimate()['required_runway_m']
        self.assertTrue(self.estimate(length=required)['sufficient'])
        self.assertFalse(self.estimate(length=required-.001)['sufficient'])

    def test_reference_stop_envelope_covers_all_twelve_measurements(self):
        for _, measured, speed in ABORT_RUNS:
            r = self.estimate(rotate=speed)
            self.assertGreaterEqual(r['reference_stop_at_rotation_m'],measured)
            self.assertTrue(r['stop_reference_valid'])
        self.assertFalse(self.estimate(rotate=130)['stop_reference_valid'])

    def test_runway_projection_does_not_count_runway_behind_or_across_craft(self):
        geometry_config = {'start_tolerance_m':5,'cross_track_tolerance_m':20,'facing_tolerance_deg':10}
        geometry = lambda d, bearing=0, heading=0: self.kos.call('takeoff_runway_geometry',2500,d,bearing,heading,geometry_config)
        self.assertEqual(geometry(500)['remaining_m'],2000)
        self.assertTrue(geometry(0)['valid'])
        self.assertFalse(geometry(2600)['valid'])
        self.assertFalse(geometry(100,180)['valid'])
        self.assertFalse(geometry(100,90)['valid'])
        self.assertFalse(geometry(500,0,180)['valid'])


class TakeoffIntegrationTest(unittest.TestCase):
    def setUp(self):
        self.runtime = GuiWorkbench().runtime
        self.runtime.load_source((LIB/'flight_log.ks').read_text(),'takeoff-logger')
        self.runtime.load_source(function_source(CRAFT,'takeoff_performance','assess_takeoff_runway')+
            '\n'+function_source(CRAFT,'assess_takeoff_runway','ask_abort_modes'),'takeoff-craft')
        self.runtime.load_source(function_source(NAVIGATION,'takeoff_runway_geometry','runway_start_distance_to_centerline'),'takeoff-navigation')
        self.events = []
        self.g = self.runtime.globals
        self.g.update({'flight_log_event':lambda *args:self.events.append(args),
            'aves':{'Takeoff':takeoff_config(),'Speed':{'Rotate':110},'Ascent':{'rotate_pitch':20}},
            'ship':{'mass':69.5,'altitude':72,'body':{'name':'Kerbin'},
                    'geoposition':'craft','status':'LANDED','verticalspeed':0,'airspeed':0,'thrust':300},
            'time':{'seconds':10},'pitch_for':lambda:0,'compass_for':lambda:90,
            'heading_between':lambda a,b:90,
            'normalized_heading_error':lambda a,b:a-b,
            'calcdistance_m':lambda a,b:4000 if b=='end' else 500})
        self.runway={'start':'start','end':'end','heading':90,'location':'KSC','runway_num':'09'}
        self.estimate=self.g.get_value('assess_takeoff_runway')(self.runway)
        self.evidence={'released':False,'rotated':False,'airborne':False,
                       'screen_reached':False,'next_sample':0,'base_altitude_m':72}

    def observe(self,phase='launch'):
        self.g.get_value('flight_log_takeoff_observe')(self.evidence,self.estimate,'start',10,phase)

    def test_assessment_uses_remaining_runway_and_rejects_body_atmosphere_heading(self):
        self.assertEqual(self.estimate['remaining_runway_m'],3500)
        self.assertTrue(self.estimate['model_valid'])
        for key,value in (('altitude',500),):
            self.g['ship'][key]=value
            assessment = self.g.get_value('assess_takeoff_runway')(self.runway)
            self.assertEqual(assessment['reason'],'ground_roll_fit_departure_unvalidated')
            self.assertTrue(assessment['roll_within_fit_bounds'])
            self.assertFalse(assessment['model_valid'])
        self.g['ship']['body']['name']='Mun'
        self.assertEqual(self.g.get_value('assess_takeoff_runway')(self.runway)['reason'],'unknown_runway_or_body')

    def test_harvester_ground_roll_fit_does_not_validate_full_departure(self):
        self.g['ship'].update({'mass':38.4,'altitude':3954.6})
        self.runway.update({'location':'Harvester','runway_num':'26'})
        self.g['calcdistance_m'] = lambda a,b: 1529 if b == 'end' else 0
        assessment = self.g.get_value('assess_takeoff_runway')(self.runway)
        self.assertTrue(assessment['geometry_valid'])
        self.assertTrue(assessment['roll_within_fit_bounds'])
        self.assertEqual(assessment['roll_evidence'],self.g['aves']['Takeoff']['roll_fit_evidence'])
        self.assertFalse(assessment['model_valid'])
        self.assertFalse(assessment['sufficient'])
        self.assertEqual(assessment['reason'],'ground_roll_fit_departure_unvalidated')
        self.assertTrue(assessment['liftoff_fits'])
        self.assertFalse(assessment['screen_fits'])
        self.assertGreater(assessment['required_departure_m'],assessment['remaining_runway_m'])
        self.assertEqual(assessment['departure_evidence'],'none')

    def test_flight_369_spawn_and_brake_release_produce_live_v1_estimate(self):
        # Execute the production config as well as the real assessment/display
        # functions, so a stale test-only tolerance cannot hide this regression.
        config_source = CRAFT.read_text().split('Poseidon_SSTO:add("Takeoff",lex(', 1)[1].split('\n)).', 1)[0]
        self.runtime.load_source('global Poseidon_SSTO is lex().\n'
            'Poseidon_SSTO:add("Takeoff",lex('+config_source+'\n)).', 'takeoff-config')
        self.g['aves']['Takeoff'] = self.g.get_value('poseidon_ssto')['Takeoff']
        display = (LIB/'ascent_gui.ks').read_text().split('function ascent_display_init', 1)[0]
        self.runtime.load_source(display, 'takeoff-display-math')
        workbench = GuiWorkbench()
        workbench.select('ascent')
        gui = workbench.runtime.globals
        # Projected geometry reconstructed independently from flight.csv lat/lon.
        for along, cross, mass, facing in ((-8.536752, -.138511, 68.837494, -.404152),
                                          (-6.954184, -.108435, 68.792412, .00943)):
            distance = math.hypot(along, cross)
            bearing_error = math.degrees(math.atan2(cross, along))
            self.g['ship']['mass'] = mass
            self.g['compass_for'] = lambda: 90 + facing
            self.g['heading_between'] = lambda a, b: 90 + bearing_error
            self.g['calcdistance_m'] = lambda a, b: 2431.598 if b == 'end' else distance
            estimate = self.g.get_value('assess_takeoff_runway')(self.runway)
            self.assertTrue(estimate['geometry_valid'])
            self.assertTrue(estimate['model_valid'])
            self.assertAlmostEqual(estimate['remaining_runway_m'], 2431.598)
            prediction = self.g.get_value('ascent_display_v1_prediction')(
                estimate['remaining_runway_m'], 0, mass, 110, self.g['aves']['Takeoff'])
            self.assertTrue(prediction['valid'])
            self.assertEqual(prediction['speed'], 110)
            self.assertTrue(prediction['limited'])
            sample = dict(gui.get_value('ascent_display_data'))
            sample.update(page='TAKEOFF', phase='launch', surface_speed=0, airspeed=0,
                          vr_speed=110, v1_estimate=prediction['speed'], v1_prediction=prediction,
                          v1_called=False, v1_actual_speed=-1)
            gui.get_value('update_assent_gui')(sample)
            self.assertEqual(gui.get_value('ascent_display_data')['v1_marker_speed'], 110)
            self.assertTrue(gui.get_value('ascent_display_vr_tick').visible)
            self.assertIn('Shared V1 / VR tick', gui.get_value('ascent_display_hero_note').text)
            self.assertIn('V1 >= 110', gui.get_value('ascent_display_v1_label').text)
            self.assertNotIn('CALLED', gui.get_value('ascent_display_v1_label').text)
            self.g['pos_log_level'] = 1
            self.g.get_value('flight_log_takeoff_prediction')(estimate, 'brake_release')
            detail = self.events[-1][1]
            for key in ('geometry_valid=True', 'along_track_m=', 'cross_track_m=', 'facing_error_deg='):
                self.assertIn(key, detail)
            for key in ('roll_coefficient=', 'roll_model=global_roll_v4',
                        'roll_within_fit_bounds=', 'roll_evidence='):
                self.assertIn(key, detail)
        config = self.g['aves']['Takeoff']['geometry']
        geometry = self.g.get_value('takeoff_runway_geometry')
        for distance, bearing, facing in ((15.01, 180, 0), (21, 90, 0), (0, 0, 11)):
            self.assertFalse(geometry(2431.598, distance, bearing, facing, config)['valid'])

    def test_low_logs_transitions_without_periodic_samples(self):
        self.g['pos_log_level']=1
        self.observe(); self.observe('rotate')
        self.g['ship'].update({'status':'FLYING','verticalspeed':.5})
        self.observe('rotate')
        self.g['ship']['altitude']=107
        self.observe('speed_build')
        self.assertEqual([e[0] for e in self.events],['takeoff_brake_release','takeoff_rotation','takeoff_liftoff','takeoff_screen_height'])

    def test_medium_and_high_obey_existing_cadence(self):
        for level,advance,count in ((2,.02,1),(2,1,2),(3,.02,2)):
            with self.subTest(level=level,advance=advance):
                self.events.clear(); self.evidence['next_sample']=0
                self.g['time']['seconds']=10; self.g['pos_log_level']=level
                self.observe(); self.g['time']['seconds']+=advance; self.observe()
                self.assertEqual(sum(e[0]=='takeoff_sample' for e in self.events),count)

    def test_disabled_logger_does_not_read_vessel_and_predictor_has_no_logger(self):
        self.g['pos_log_level']=0
        self.g.pop('ship')
        self.observe()
        self.assertFalse(self.events)
        craft_source=CRAFT.read_text()
        predictor=craft_source.split('function takeoff_performance {',1)[1].split('\nfunction assess_takeoff_runway',1)[0]
        self.assertNotIn('flight_log_', predictor)


if __name__ == '__main__':
    unittest.main()
