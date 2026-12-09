"""Execute the real contingency source with independent energy/terrain fixtures."""
import math
from pathlib import Path
import unittest

from tools.pos_sim.kos_runtime import Runtime, OpcodeScheduler
from tools.pos_sim.math3d import Vec
from tools.pos_sim.kos_script_runtime import ScriptRuntime
from test_navigation_math import source_function

ROOT = Path(__file__).resolve().parents[1]
SOURCE = (ROOT / 'Script/Libraries/Poseidon_SSTO/contingency.ks').read_text()


class FixtureHost:
    maximum_loop_iterations = 10000
    def __init__(self):
        self.states = {}
        self.unlocked = []
    def builtins(self): return {}
    def resolve_name(self, name):
        if name in self.states: return self.states[name]
        raise NameError(name)
    def action(self, name, value): self.states[name] = value
    def command(self, *args): pass
    def lock(self, *args): pass
    def unlock(self, name): self.unlocked.append(name)


class ContingencyTest(unittest.TestCase):
    def setUp(self):
        self.host = FixtureHost()
        self.kos = ScriptRuntime(ROOT, self.host)
        self.kos.load_source(SOURCE, 'contingency.ks')
        self.cfg = self.kos.globals.get_value('contingency_config')()
        self.events = []
        self.actions = []
        self.ship = {'altitude': 3000, 'airspeed': 160, 'verticalspeed': -8,
                     'groundspeed': 160, 'status': 'FLYING', 'periapsis': -100,
                     'geoposition': self.point(0), 'body': {'name': 'Kerbin',
                     'mu': 9.81*600000**2, 'radius': 600000, 'atm': {'height': 70000}},
                     'control': {'mainthrottle': 0}, 'liquidfuel': 50, 'oxidizer': 20,
                     'apoapsis': 80000, 'mass': 40, 'orbit': {'eccentricity': .2}, 'bounds': {'bottomalt': 25}, 'partstitledpattern': lambda pattern: []}
        self.dap = {'envelope': {'min_throttle': 0, 'terrain_state': 'normal'},
                    'aerostr': {}, 'aoa': {}, 'vector': {}, 'update': lambda: None,
                    'set_off': lambda: self.actions.append('off')}
        g = self.kos.globals
        g['ship'] = self.ship
        g['nervs'] = False
        g['dap'] = self.dap
        g['dapthrottle'] = 0
        g['time'] = {'seconds': 0}
        g['aves'] = {'Landing': {'flare_start_altitude': 35, 'touchdown_altitude': 3,
            'approach_vertical_speed': -7, 'touchdown_vertical_speed': -.7,
            'pitch_gain': 2.9, 'maximum_turn_pitch': 25}, 'Envelope': {'minimum_safe_speed': 110}}
        for name in ('rapiersoff', 'nervsoff', 'nervson', 'abort_set_fuel_dump'):
            g[name] = lambda *args, name=name: self.actions.append((name, args))
        g['flight_log_event'] = lambda name, detail: self.events.append((name, detail))
        g['compass_for_prograde'] = lambda: 90
        g['calc_aoa'] = lambda: 5
        g['roll_for'] = lambda: 0
        g['pitch_for_prograde'] = lambda: 10
        g['engine_blocked_by_abort'] = lambda kind, part: part.get('blocked', False)
        g['heading_to_target'] = lambda p: 90
        g['heading_between'] = lambda a, b: 90
        g['normalized_heading_error'] = lambda a, b: (a-b+180) % 360-180
        g['calcdistance_m'] = lambda a, b: abs(b['lng']-a['lng'])
        g['get_geoposition_along_heading'] = lambda p, h, d: self.point(p['lng']+d)
        g['location_constants'] = {'kerbin': {}}
        g['kerbinrunwayalt'] = {}
        self.state = {'active': True, 'mode': 'contingency_abort', 'phase': 'initialize',
            'phase_entered': 0, 'target': {'selected': False}, 'result': {},
            'scenario': {'rapiers_out': 4, 'nervs_out': 0}}

    @staticmethod
    def point(x, terrain=0):
        return {'lat': 0, 'lng': x, 'terrainheight': terrain}

    def call(self, name, *args):
        self.kos.scheduler = OpcodeScheduler(ipu=2000, tick_seconds=.02,
            on_tick=lambda dt: self.kos.globals.get_value('time').__setitem__('seconds',
                self.kos.globals.get_value('time')['seconds']+dt))
        return self.kos.globals.get_value(name)(*args)

    def test_energy_matches_work_energy_and_turn_arc(self):
        result = self.call('contingency_energy', 3000, 200, 9.81, 2000, 30, self.cfg)
        usable = 2850+(200**2-132**2)/(2*9.81)
        radius = 200**2/(9.81*math.tan(math.radians(15)))
        required = (2000+math.radians(30)*radius)/4
        self.assertAlmostEqual(result['margin'], usable*.65-required)
        self.assertTrue(result['reachable'])
        self.assertFalse(self.call('contingency_energy', 80, 200, 9.81, 10, 0, self.cfg)['reachable'])
        self.assertFalse(self.call('contingency_energy', 3000, 110, 9.81, 10, 0, self.cfg)['reachable'])
        self.assertFalse(self.call('contingency_energy', 1000, 132, 9.81, 10000, 0, self.cfg)['reachable'])

    def test_corridor_rejects_coast_and_rough_land(self):
        self.kos.globals['get_geoposition_along_heading'] = lambda p, h, d: self.point(p['lng']+d, -10)
        self.assertTrue(self.call('contingency_corridor', self.point(0), 90, 'ocean', self.cfg)['valid'])
        self.assertFalse(self.call('contingency_corridor', self.point(0), 90, 'land', self.cfg)['valid'])
        self.kos.globals['get_geoposition_along_heading'] = lambda p, h, d: self.point(p['lng']+d, 20 if d > 0 else 0)
        self.assertFalse(self.call('contingency_corridor', self.point(0), 90, 'land', self.cfg)['valid'])
        self.assertFalse(self.call('contingency_corridor', self.point(0), 90, 'ocean', self.cfg)['valid'])

    def test_ridge_rejects_otherwise_reachable_target(self):
        target = self.call('contingency_candidate', self.point(6000), self.point(7800), 90, 0, 'land', self.cfg)
        self.assertTrue(target['selected'])
        self.kos.globals['get_geoposition_along_heading'] = lambda *a: self.point(0, 4000)
        self.assertFalse(self.call('contingency_candidate', self.point(6000), self.point(7800), 90, 0, 'land', self.cfg)['selected'])

    def test_runway_then_ocean_then_land_priority(self):
        self.kos.globals['location_constants'] = {'kerbin': {'KSC_runway_09_start': self.point(6000),
                                                           'KSC_runway_09_end': self.point(7800)}}
        self.kos.globals['kerbinrunwayalt'] = {'KSC_runway': 70}
        self.kos.globals['contingency_corridor'] = lambda *a: {'valid': True, 'height': 0, 'relief': 0}
        self.assertEqual(self.call('contingency_select', self.cfg)['kind'], 'runway')
        self.kos.globals['location_constants'] = {'kerbin': {}}
        self.assertEqual(self.call('contingency_select', self.cfg)['kind'], 'ocean')
        self.kos.globals['contingency_corridor'] = lambda p, h, kind, cfg: {'valid': kind == 'land', 'height': 0, 'relief': 0}
        self.assertEqual(self.call('contingency_select', self.cfg)['kind'], 'land')

    def assert_control_retained(self):
        self.assertTrue(self.state['active'])
        self.assertNotIn('off', self.actions)
        self.assertNotIn('throttle', self.host.unlocked)
        self.assertFalse(self.ship['control'].get('neutralize', False))
        self.assertFalse(self.state['result'].get('pilot_control', False))

    def test_no_corridor_selects_emergency_landing_and_keeps_control(self):
        self.kos.globals['contingency_select'] = lambda cfg, *args: {'selected': False}
        self.call('contingency_update', self.state)
        self.assert_control_retained()
        self.assertEqual(self.state['phase'], 'emergency_glide')
        self.assertTrue(self.state['target']['emergency'])
        self.assertEqual(self.state['recovery_reason'], 'no_reachable_verified_corridor')
        self.assertTrue(any(name == 'contingency_emergency_target' for name, _ in self.events))

    def test_ground_stop_requires_actual_stopped_contact(self):
        self.ship['status'] = 'LANDED'
        self.call('contingency_update', self.state)
        self.assertTrue(self.state['active'])
        self.assertEqual(self.state['phase'], 'ground_stop')
        self.ship['groundspeed'] = .5
        self.call('contingency_update', self.state)
        self.assertTrue(self.state['result']['success'])
        self.assertFalse(self.state['active'])

    def test_high_energy_timeout_keeps_coasting_but_stable_orbit_finishes(self):
        self.ship['altitude'] = 40000
        self.call('contingency_update', self.state)
        self.assertEqual(self.state['phase'], 'entry_coast')
        self.assertEqual(self.dap['aoa']['target_bank'], 0)
        self.kos.globals['time'] = {'seconds': 1300}
        self.call('contingency_update', self.state)
        self.assert_control_retained()
        self.assertEqual(self.state['phase'], 'entry_coast')
        self.assertIn('entry_timeout', self.state['degraded_reasons'])
        self.assertEqual(self.kos.globals.get_value('dapthrottle'), 0)
        self.ship.update(altitude=90000, periapsis=80000)
        self.call('contingency_update', self.state)
        self.assertFalse(self.state['active'])
        self.assertEqual(self.state['result']['reason'], 'stable_orbit_preserved')
        self.assertTrue(self.state['result']['success'])
        self.assertFalse(self.state['result']['pilot_control'])
        self.assertEqual(self.ship['control']['pilotmainthrottle'], 0)

    def test_selected_ocean_flare_keeps_gear_up_and_splash_finishes(self):
        target = self.call('contingency_candidate', self.point(6000), self.point(7800), 90, 0, 'ocean', self.cfg)
        self.kos.globals['contingency_select'] = lambda cfg, *args: target
        self.call('contingency_update', self.state)
        self.assertEqual(self.state['phase'], 'glide')
        self.ship['altitude'] = 30
        self.ship['geoposition']['lng'] = 6000
        self.ship['geoposition']['terrainheight'] = -10
        self.call('contingency_update', self.state)
        self.assertEqual(self.state['phase'], 'ocean_approach')
        self.assertFalse(self.host.states['gear'])
        self.ship['status'] = 'SPLASHED'
        self.call('contingency_update', self.state)
        self.assertEqual(self.state['result']['reason'], 'ocean_contact')

    def test_flight341_sink_captures_water_approach_before_search_or_final(self):
        self.arm_nervs()
        self.ship.update(altitude=303.066, airspeed=174.15, verticalspeed=-17.046,
                         mass=67, liquidfuel=5197.676, geoposition=self.point(0, -10))
        self.ship['bounds']['bottomalt'] = 298.60
        self.dap['aoa'].update(target_aoa=15, smooth_target_aoa=15)
        self.dap['envelope'].update(terrain_state='pullup', max_aoa=20)
        self.kos.globals['get_geoposition_along_heading'] = lambda *a: self.fail('late search delays flare')
        self.call('contingency_update', self.state)
        self.assertEqual(self.state['phase'], 'ocean_approach')
        self.assertGreater(self.ship['bounds']['bottomalt'], self.cfg['capture_height'])
        self.assertEqual(self.state['ditch_aoa'], 20)
        self.assertEqual(self.dap['aoa']['smooth_target_aoa'], 20)
        self.assertEqual(self.dap['aoa']['target_bank'], 0)
        self.assertFalse(self.host.states['brakes'])  # arrest sink before losing speed
        self.assertEqual(self.kos.globals.get_value('dapthrottle'), 0)
        self.assertTrue(self.state['fuel_dump_active'])
        self.assertAlmostEqual(self.state['dump_lf_floor'], 519.7676)
        self.assert_control_retained()

    def test_water_controller_math_preserves_lift_and_holds_until_stall(self):
        kos = Runtime('\n'.join(source_function(SOURCE, name) for name in
            ('contingency_config', 'contingency_water_entry_height', 'contingency_water_command')))
        cfg = kos.call('contingency_config')
        command = lambda *a: kos.call_timed('contingency_water_command', *a, cfg,
            ipu=2000, tick_seconds=.02)[0]
        # Required command lead increases for a fast descent instead of
        # allowing the old sub-second 15 m water entry.
        gate = kos.call('contingency_water_entry_height', -50, cfg)
        self.assertGreaterEqual(gate/50, 10)
        self.assertGreater(kos.call('contingency_water_entry_height', -29.5, cfg)/29.5, 10)
        for speed in (140, 132.01, 131.99, 110, 90):
            with self.subTest(speed=speed):
                falling = command(100, speed, -14, 15, .02, True, False)
                self.assertGreater(falling['aoa'], 15)
                self.assertLessEqual(falling['aoa']-15, .06+1e-10)
                self.assertFalse(falling['brakes'])
                hold = command(3, speed, 0, 20, .02, True, True)
                self.assertEqual(hold['aoa'], 20)
                self.assertEqual(hold['throttle'], 0)
                self.assertTrue(hold['brakes'])
                settling = command(3, speed, -1, 20, .02, True, True)
                self.assertGreater(settling['aoa'], 20)
        safe_descent = command(100, 160, -1, 20, .02, True, False)
        self.assertTrue(safe_descent['brakes'])
        self.assertEqual(safe_descent['throttle'], 0)
        slow = command(100, 120, -1, 20, .02, True, False)
        self.assertGreater(slow['throttle'], 0)
        self.assertFalse(slow['brakes'])
        unpowered = command(100, 120, -1, 20, .02, False, False)
        self.assertEqual(unpowered['throttle'], 0)
        bounded = command(3, 110, -30, 20, 100, False, True)
        self.assertLessEqual(bounded['aoa']-20, .6+1e-10)

    def test_flight344_low_speed_sink_uses_lift_authority_and_full_assist(self):
        kos = Runtime('\n'.join(source_function(SOURCE, name) for name in
            ('contingency_config', 'contingency_water_command')))
        cfg = kos.call('contingency_config')
        c, _ = kos.call_timed('contingency_water_command', 159.4, 125.5, -13, 20,
            .02, True, False, cfg, -1, ipu=2000, tick_seconds=.02)
        self.assertGreater(c['aoa'], 20)
        self.assertEqual(c['throttle'], 1)
        self.assertFalse(c['brakes'])
        fast = kos.call('contingency_water_command', 244, 218, -35, 15, .02,
            True, False, cfg, 1)
        self.assertEqual(fast['throttle'], 0)
        fading = kos.call('contingency_water_command', 260, 147, -1, 15, .02,
            True, False, cfg)
        self.assertFalse(fading['brakes'])

    def test_flight345_fast_water_hold_does_not_command_contact(self):
        kos = Runtime('\n'.join(source_function(SOURCE, name) for name in
            ('contingency_config', 'contingency_water_command')))
        cfg = kos.call('contingency_config')
        for speed in (202, 162, 132, 110, 90):
            c, _ = kos.call_timed('contingency_water_command', 3, speed, 0, 15,
                .02, True, True, cfg, ipu=2000, tick_seconds=.02)
            self.assertEqual(c['desired_vs'], 0)
            self.assertEqual(c['throttle'], 0)
            self.assertTrue(c['brakes'])
            self.assertEqual(c['aoa'], 15)
        early = kos.call('contingency_water_command', 10, 175, -2, 18, .02,
            False, True, cfg)
        self.assertAlmostEqual(early['predicted_height'], 4)
        self.assertAlmostEqual(early['desired_vs'], -.4)
        self.assertGreater(early['aoa'], 18)
        low = kos.call('contingency_water_command', 3, 162, -1.3, 18, .02,
            False, True, cfg)
        self.assertGreater(low['desired_vs'], 0)
        self.assertGreater(low['aoa'], 18)

    def test_water_hold_latches_before_clearance_capture_without_high_sink_power_cut(self):
        self.arm_nervs()
        self.set_final_target('ocean')
        self.ship.update(altitude=26, airspeed=175, verticalspeed=-2,
                         geoposition=self.point(6000, -10))
        self.ship['bounds']['bottomalt'] = 20
        self.call('contingency_update', self.state)
        self.assertEqual(self.state['phase'], 'ocean_ditch')
        self.assertEqual(self.state['water_clearance_target'], 3)
        self.assertEqual(self.state['water_hold_gate'], 21)
        self.assertTrue(any(n == 'contingency_water_hold' for n, _ in self.events))
        self.assertEqual(self.kos.globals.get_value('dapthrottle'), 0)
        self.ship['bounds']['bottomalt'] = 30
        self.call('contingency_update', self.state)
        self.assertEqual(self.state['phase'], 'ocean_ditch')
        self.state['phase'] = 'ocean_approach'
        self.ship.update(airspeed=125, verticalspeed=-26)
        self.ship['bounds']['bottomalt'] = 75
        self.call('contingency_update', self.state)
        self.assertEqual(self.state['phase'], 'ocean_approach')
        self.assertEqual(self.kos.globals.get_value('dapthrottle'), 1)

    def test_water_approach_owns_gpws_and_retains_transferred_steering(self):
        source = (ROOT/'Script/Libraries/Poseidon_SSTO/control.ks').read_text()
        self.kos.load_source(source_function(source, 'envelope_refresh'), 'envelope.ks')
        self.state['phase'] = 'ocean_approach'
        self.dap.update(dap_mode='auto', str_mode='aoa')
        self.kos.globals['abort_state'] = self.state
        self.kos.globals['step'] = 'contingency_abort'
        self.kos.globals['envelope_terrain_reset'] = lambda *a: None
        self.dap['aerostr']['targetPitch'] = 0
        self.dap['envelope'].update(state='terrain_pullup', restore_steering=False,
                                  min_throttle=1, max_aoa=20, max_bank=25)
        self.call('envelope_refresh')
        self.assertEqual(self.dap['envelope']['min_throttle'], 0)
        self.assertEqual(self.dap['envelope']['max_aoa'], 25)
        self.assertEqual(self.dap['envelope']['max_bank'], 0)
        self.assertTrue(self.dap['envelope']['restore_steering'])

    def test_gpws_pitch_offset_transfers_to_prograde_aoa_without_pitch_drop(self):
        self.dap['aoa'].update(target_aoa=15, smooth_target_aoa=15)
        self.dap['envelope'].update(terrain_state='pullup', max_aoa=20)
        self.kos.globals.get_value('aves')['Envelope']['Terrain'] = {
            'pullup_aoa': 20, 'pullup_min_base_pitch': 0}
        self.kos.globals['pitch_for_prograde'] = lambda: -4
        self.assertEqual(self.call('contingency_water_initial_aoa', self.cfg), 24)
        self.kos.globals['pitch_for_prograde'] = lambda: -12
        self.assertEqual(self.call('contingency_water_initial_aoa', self.cfg), 25)

    def test_normal_captured_water_corridor_starts_flare_early(self):
        self.set_final_target('ocean')
        self.state['phase'] = 'glide'
        self.ship.update(altitude=300, geoposition=self.point(6000, -10), verticalspeed=-17)
        self.ship['bounds']['bottomalt'] = 295
        self.call('contingency_update', self.state)
        self.assertEqual(self.state['phase'], 'ocean_approach')
        self.assert_control_retained()

    def test_emergency_land_does_not_drop_aoa_at_132_while_sinking(self):
        for speed in (132.01, 131.99):
            command = self.call('contingency_emergency_command', 120, speed, -14, 15, .02, True, self.cfg)
            self.assertEqual(command['aoa'], 15)

    def test_flight342_land_target_crossing_coast_captures_water_above_15m(self):
        self.ship.update(altitude=140, airspeed=182, verticalspeed=15,
                         geoposition=self.point(0, 17))
        self.ship['bounds']['bottomalt'] = 133
        self.dap['aoa'].update(target_aoa=0, smooth_target_aoa=0)
        self.dap['envelope'].update(terrain_state='pullup', max_aoa=20)
        self.call('contingency_update', self.state)
        self.assertEqual(self.state['target']['kind'], 'land')
        self.assertEqual(self.state['phase'], 'emergency_glide')
        self.assertEqual(self.dap['aoa']['smooth_target_aoa'], 15)
        self.ship.update(altitude=155, geoposition=self.point(300, -10), verticalspeed=12)
        self.ship['bounds']['bottomalt'] = 150
        self.kos.globals['time']['seconds'] += .18
        self.call('contingency_update', self.state)
        self.assertEqual(self.state['phase'], 'ocean_approach')
        self.assertEqual(self.state['target']['kind'], 'ocean')
        self.assertEqual(self.state['target']['start'], self.ship['geoposition'])
        self.assertEqual(self.state['target']['altitude'], 0)
        self.assertEqual(self.state['recovery_reason'], 'emergency_water_surface_detected')
        self.assertFalse(self.host.states['gear'])
        self.assert_control_retained()
        self.ship['verticalspeed'] = 10
        self.kos.globals['time']['seconds'] += .2
        before = self.state['ditch_aoa']
        self.call('contingency_update', self.state)
        self.assertLess(self.state['water_predicted_vs'], -2)
        self.assertGreaterEqual(self.state['ditch_aoa'], before)
        self.assertFalse(self.host.states['brakes'])

    def test_normal_land_final_crossing_coast_uses_early_water_gate(self):
        self.set_final_target('land')
        self.ship.update(altitude=100, geoposition=self.point(6000, -10))
        self.ship['bounds']['bottomalt'] = 95
        self.call('contingency_update', self.state)
        self.assertEqual(self.state['phase'], 'ocean_approach')
        self.assert_control_retained()

    def test_vertical_trend_restores_lift_before_descent_and_gates_brakes(self):
        kos = Runtime('\n'.join(source_function(SOURCE, name) for name in
            ('contingency_config', 'contingency_water_command',
             'contingency_emergency_command', 'contingency_vertical_acceleration',
             'contingency_recovery_throttle')))
        cfg = kos.call('contingency_config')
        # Recorded climb decayed rapidly after unloading: positive climb is
        # not a reason to keep unloading while its trend predicts large sink.
        acceleration = kos.call('contingency_vertical_acceleration', 6, 7.2, .2)
        self.assertAlmostEqual(acceleration, -6)
        water, _ = kos.call_timed('contingency_water_command', 160, 178, 6, 10, .02,
            False, False, cfg, acceleration, ipu=2000, tick_seconds=.02)
        self.assertGreater(water['aoa'], 10)
        self.assertFalse(water['brakes'])
        self.assertLess(water['predicted_vs'], -4)
        land = kos.call('contingency_emergency_command', 160, 178, 6, 10, .02,
            False, cfg, acceleration)
        self.assertGreater(land['aoa'], 10)
        self.assertFalse(land['brakes'])
        # Upward acceleration catches the converse overshoot: do not keep
        # pulling at the maximum rate after the descent is already arresting.
        catching = kos.call('contingency_water_command', 100, 160, -4, 15, .02,
            False, False, cfg, 4)
        self.assertLess(catching['aoa'], 15)
        self.assertFalse(catching['brakes'])
        dangerous_hold = kos.call('contingency_water_command', 3, 140, -10, 20, .02,
            False, True, cfg, -1)
        self.assertFalse(dangerous_hold['brakes'])
        self.assertEqual(dangerous_hold['throttle'], 0)
        self.assertGreater(dangerous_hold['aoa'], 20)
        self.assertEqual(kos.call('contingency_vertical_acceleration', -4, 6, 0), 0)
        self.assertEqual(kos.call('contingency_vertical_acceleration', -4, 6, 5), 0)

    def test_water_sink_control_stabilizes_independent_lagged_lift_plant(self):
        # A synthetic control-stability test, not Poseidon/FAR calibration.
        # Truth is an independent lagged actuator plus linear lift response;
        # it does not use the onboard vertical-trend prediction as physics.
        kos = Runtime('\n'.join(source_function(SOURCE, name) for name in
            ('contingency_config', 'contingency_water_command')))
        cfg = kos.call('contingency_config')
        for lag_seconds in (.5, 1, 2):
            with self.subTest(lag=lag_seconds):
                clearance, vertical, actual_aoa, requested_aoa, acceleration = 150., 15., 10., 15., 0.
                worst_sink = vertical
                for _ in range(3000):
                    command, _profile = kos.call_timed('contingency_water_command', clearance,
                        160, vertical, requested_aoa, .02, False, clearance <= 15,
                        cfg, acceleration, ipu=2000, tick_seconds=.02)
                    requested_aoa = command['aoa']
                    actual_aoa += (requested_aoa-actual_aoa)*(1-math.exp(-.02/lag_seconds))
                    acceleration = .8*(actual_aoa-10)
                    vertical += acceleration*.02
                    clearance += vertical*.02
                    worst_sink = min(worst_sink, vertical)
                    self.assertGreater(clearance, 0)
                self.assertAlmostEqual(vertical, -2, delta=.02)
                self.assertGreater(worst_sink, -10)

    def test_low_water_hold_captures_clearance_with_delayed_lift(self):
        # Independent constant-speed lift plant exercises the unsaturated
        # height feedback, not only the high-altitude constant sink request.
        kos = Runtime('\n'.join(source_function(SOURCE, name) for name in
            ('contingency_config', 'contingency_water_command')))
        cfg = kos.call('contingency_config')
        for lag_seconds in (.5, 1, 2):
            with self.subTest(lag=lag_seconds):
                clearance, vertical, actual, requested, acceleration = 30., -2., 10., 10., 0.
                for _ in range(6000):
                    c, _ = kos.call_timed('contingency_water_command', clearance, 160,
                        vertical, requested, .02, False, True, cfg, acceleration,
                        ipu=2000, tick_seconds=.02)
                    requested = c['aoa']
                    actual += (requested-actual)*(1-math.exp(-.02/lag_seconds))
                    acceleration = .8*(actual-10)
                    vertical += acceleration*.02
                    clearance += vertical*.02
                    self.assertGreater(clearance, 2.5)
                    self.assertEqual(c['throttle'], 0)
                self.assertAlmostEqual(clearance, 3, delta=.1)
                self.assertAlmostEqual(vertical, 0, delta=.02)

    def test_logger_records_cached_coast_and_vertical_response_without_probing(self):
        self.set_final_target('land')
        self.ship.update(altitude=100, geoposition=self.point(6000, -10))
        self.ship['bounds']['bottomalt'] = 95
        self.call('contingency_update', self.state)
        source = (ROOT/'Script/Libraries/Poseidon_SSTO/flight_log.ks').read_text()
        self.kos.load_source(source_function(source, 'flight_log_contingency_sample'), 'logger.ks')
        self.kos.globals['get_geoposition_along_heading'] = lambda *a: self.fail('logger terrain probe')
        self.call('flight_log_contingency_sample', self.state)
        sample = [d for n, d in self.events if n == 'contingency_sample'][-1]
        for field in ('water_predicted_height=', 'water_clearance_target=3', 'water_hold_gate=',
                      'water_aoa_saturated=', 'water_aoa_tracking_error=',
                      'local_terrain_height=-10', 'water_predicted_vs=',
                      'water_vertical_acceleration=', 'water_brakes=', 'phase=ocean_approach'):
            self.assertIn(field, sample)

    def test_contact_event_preserves_speed_before_water_drag_and_part_loss(self):
        self.set_final_target('ocean')
        self.ship.update(altitude=10, airspeed=135, verticalspeed=-29.5,
                         mass=66.72, geoposition=self.point(6000, -10))
        self.ship['bounds']['bottomalt'] = 5
        self.call('contingency_update', self.state)
        self.kos.globals['time']['seconds'] += .02
        self.ship['bounds']['bottomalt'] = -1
        self.ship.update(airspeed=20, verticalspeed=-2, mass=65)
        self.call('contingency_update', self.state)
        self.ship.update(status='SPLASHED', airspeed=.2, verticalspeed=0, mass=63.44)
        self.call('contingency_update', self.state)
        contacts = [d for n, d in self.events if n == 'contingency_contact']
        self.assertEqual(len(contacts), 1)
        self.assertIn('precontact_speed=135', contacts[0])
        self.assertIn('precontact_vs=-29.5', contacts[0])
        self.assertIn('precontact_mass=66.72', contacts[0])
        summary = [d for n, d in self.events if n == 'contingency_touchdown_summary'][0]
        self.assertIn('precontact_speed=135', summary)
        self.assertIn('mass_now=63.44', summary)

    def test_fuel_dump_floor_is_fixed_and_remaining_fuel_is_usable(self):
        self.arm_nervs(fuel=5000)
        self.ship.update(altitude=300, geoposition=self.point(0, -10))
        self.ship['bounds']['bottomalt'] = 295
        self.call('contingency_update', self.state)
        self.assertTrue(self.state['fuel_dump_active'])
        self.assertEqual(self.state['dump_lf_floor'], 500)
        self.assertEqual(self.state['lf_reserve'], 0)
        self.ship.update(liquidfuel=500, airspeed=120)
        self.call('contingency_update', self.state)
        self.assertFalse(self.state['fuel_dump_active'])
        self.assertEqual(self.state['dump_lf_floor'], 500)
        self.assertTrue(self.state['nerv_power']['usable'])
        self.assertGreater(self.kos.globals.get_value('dapthrottle'), 0)
        self.ship.update(liquidfuel=490)
        self.call('contingency_update', self.state)
        self.assertFalse(self.state['fuel_dump_active'])
        self.assertEqual(self.state['dump_lf_floor'], 500)
        self.assertEqual(sum(n == 'contingency_fuel_dump' for n, _ in self.events), 2)

    def test_dump_math_rejects_vacuum_orbit_and_protected_fuel(self):
        kos = Runtime(source_function(SOURCE, 'contingency_dump_decision'))
        for atmospheric, committed in ((False, True), (True, False), (False, False)):
            self.assertFalse(kos.call('contingency_dump_decision', 5000, 500, atmospheric, committed))
        self.assertTrue(kos.call('contingency_dump_decision', 501, 500, True, True))
        self.assertFalse(kos.call('contingency_dump_decision', 500, 500, True, True))
        self.assertFalse(kos.call('contingency_dump_decision', 490, 500, True, True))

    def test_orbit_rescue_never_dumps_and_splash_stops_dumping(self):
        self.arm_nervs(orbit=True)
        self.ship.update(altitude=30000, airspeed=1800, verticalspeed=300)
        self.call('contingency_update', self.state)
        self.assertFalse(self.state['fuel_dump_active'])
        self.assertNotIn(('abort_set_fuel_dump', (True,)), self.actions)
        self.setUp()
        self.call('contingency_update', self.state)
        self.assertTrue(self.state['fuel_dump_active'])
        self.ship['status'] = 'SPLASHED'
        self.call('contingency_update', self.state)
        self.assertFalse(self.state['fuel_dump_active'])
        self.assertIn(('abort_set_fuel_dump', (False,)), self.actions)

    def test_water_approach_coast_exit_keeps_control_for_local_land(self):
        self.set_final_target('ocean')
        self.state.update(phase='ocean_approach', ditch_aoa=20, ditch_last_ut=0)
        self.ship.update(altitude=100, geoposition=self.point(6000, 10))
        self.ship['bounds']['bottomalt'] = 95
        self.call('contingency_update', self.state)
        self.assertEqual(self.state['phase'], 'emergency_final')
        self.assertEqual(self.state['target']['kind'], 'land')
        self.assert_control_retained()

    def test_pure_ditch_controller_executes_in_math_runtime(self):
        math_runtime = Runtime('\n'.join(source_function(SOURCE, name) for name in
            ('contingency_config', 'contingency_energy', 'contingency_ditch_command')))
        cfg = math_runtime.call('contingency_config')
        command = lambda h, vs, aoa, dt: math_runtime.call_timed(
            'contingency_ditch_command', h, vs, aoa, dt, cfg, ipu=2000, tick_seconds=.02)[0]
        self.assertEqual(command(3, 0, 15, .02), 15)
        self.assertGreater(command(1, -1, 15, .02), 15)
        self.assertLess(command(8, 0, 15, .02), 15)
        self.assertEqual(command(0, -5, 25, .02), 25)
        self.assertLessEqual(command(0, -5, 15, 10)-15, .6+1e-10)
        # Below Vapp the controller still requests lift; no speed gate dives
        # the aircraft into the sea to enforce the normal stall protection.
        self.assertGreater(command(3, -2, 20, .02), 20)

    def test_ditch_phase_holds_clearance_until_actual_contact(self):
        self.state['target'] = self.call('contingency_candidate', self.point(6000),
            self.point(7800), 90, 0, 'ocean', self.cfg)
        self.state['phase'] = 'final'
        self.ship['geoposition'] = self.point(6000, -10)
        self.ship['altitude'] = 12
        self.ship['bounds']['bottomalt'] = 3
        self.ship['airspeed'] = 90
        self.ship['verticalspeed'] = -1
        self.call('contingency_update', self.state)
        self.assertEqual(self.state['phase'], 'ocean_ditch')
        self.kos.globals['time']['seconds'] += .02
        self.call('contingency_update', self.state)
        self.assertGreater(self.state['ditch_aoa'], 5)
        self.assertEqual(self.dap['str_mode'], 'aoa')
        self.assertEqual(self.dap['aoa']['target_bank'], 0)
        self.assertTrue(self.host.states['brakes'])
        self.assertFalse(self.host.states['gear'])
        self.assertTrue(self.state['active'])
        self.ship['status'] = 'SPLASHED'
        self.call('contingency_update', self.state)
        self.assertFalse(self.state['active'])

    def test_final_outside_corridor_lands_locally_without_handoff(self):
        self.state['target'] = self.call('contingency_candidate', self.point(6000),
            self.point(7800), 90, 0, 'land', self.cfg)
        self.state['phase'] = 'glide'
        self.ship['altitude'] = 30
        self.call('contingency_update', self.state)
        self.assertEqual(self.state['recovery_reason'], 'landing_corridor_not_captured')
        self.assert_control_retained()
        self.assertEqual(self.state['phase'], 'emergency_final')
        self.assertEqual(self.dap['aoa']['target_bank'], 0)

    def test_ditch_owns_protection_below_normal_stall_speed(self):
        source = (ROOT/'Script/Libraries/Poseidon_SSTO/control.ks').read_text()
        self.kos.load_source(source_function(source, 'envelope_refresh'), 'envelope.ks')
        env = self.dap['envelope']
        env.update(restore_steering=False, state='low_speed', max_aoa=10,
                   min_throttle=1, max_bank=25)
        self.state['phase'] = 'ocean_ditch'
        self.kos.globals['abort_state'] = self.state
        self.kos.globals['step'] = 'contingency_abort'
        self.kos.globals['envelope_terrain_reset'] = lambda *args: None
        self.ship['airspeed'] = 90
        self.call('envelope_refresh')
        self.assertEqual(env['min_throttle'], 0)
        self.assertEqual(env['max_aoa'], 25)
        self.assertEqual(env['max_bank'], 0)
        self.assertEqual(env['state'], 'normal')

    def test_logger_preserves_low_medium_high_cadence(self):
        source = (ROOT/'Script/Libraries/Poseidon_SSTO/flight_log.ks').read_text()
        self.kos.load_source('\n'.join(source_function(source, name) for name in
            ('flight_log_tick', 'flight_log_contingency_sample')), 'logger.ks')
        self.kos.globals['abort_state'] = self.state
        self.dap.update(dap_mode='auto', str_mode='aoa')
        self.dap['envelope'].update(terrain_inhibit_reason='', terrain_worst_clearance=3,
                                    terrain_required_clearance=3, state='normal', regime='normal')
        g = self.kos.globals
        for key, value in {'pos_log_last_body': 'Kerbin', 'pos_log_last_step': 'contingency_abort',
            'pos_log_last_substep': '', 'pos_log_last_dap_mode': 'auto',
            'pos_log_last_steering_mode': 'aoa', 'pos_log_last_gpws_state': 'normal',
            'pos_log_last_gpws_reason': '', 'pos_log_last_envelope_state': 'normal',
            'pos_log_next_sample_time': 0}.items(): g[key] = value
        g['flight_log_write_sample'] = lambda *args: None
        g['pos_log_level'] = 1
        self.call('flight_log_tick', 'ascent', 'contingency_abort', '')
        self.assertFalse(any(n == 'contingency_sample' for n, _ in self.events))
        g['roll_for'] = lambda: 0
        g['pitch_for'] = lambda: -8
        self.dap['envelope']['state'] = 'upset_pullup'
        self.call('flight_log_tick', 'ascent', 'contingency_abort', '')
        self.assertEqual(sum(n == 'envelope_state' for n, _ in self.events), 1)
        g['pos_log_level'] = 2
        self.call('flight_log_tick', 'ascent', 'contingency_abort', '')
        self.call('flight_log_tick', 'ascent', 'contingency_abort', '')
        self.assertEqual(sum(n == 'contingency_sample' for n, _ in self.events), 1)
        g['time']['seconds'] += 1
        self.call('flight_log_tick', 'ascent', 'contingency_abort', '')
        self.assertEqual(sum(n == 'contingency_sample' for n, _ in self.events), 2)
        g['pos_log_level'] = 3
        self.call('flight_log_tick', 'ascent', 'contingency_abort', '')
        self.assertEqual(sum(n == 'contingency_sample' for n, _ in self.events), 3)

    def arm_nervs(self, orbit=False, fuel=3000):
        engines = [dict(ignition=True, flameout=False, availablethrust=120,
                        isp=800, vacuumisp=800, uid=1, blocked=False),
                   dict(ignition=True, flameout=False, availablethrust=120,
                        isp=800, vacuumisp=800, uid=2, blocked=False)]
        self.ship['partstitledpattern'] = lambda pattern: engines
        self.ship['liquidfuel'] = fuel
        self.state['nervs_were_active'] = orbit
        self.ship['up'] = {'vector': Vec(1, 0, 0)}
        self.ship['velocity'] = {'orbit': Vec(300, 1800, 0)}
        self.ship['facing'] = {'vector': Vec(0, 1, 0)}
        self.ship['orbit'] = {'eccentricity': .2, 'eta': {'apoapsis': 150}}
        return engines

    def test_nerv_power_uses_only_healthy_available_thrust_and_fuel(self):
        engines = self.arm_nervs()
        self.state['lf_reserve'] = 300
        engines[1]['blocked'] = True
        power = self.call('contingency_nerv_power', self.state, self.cfg)
        self.assertEqual(power['healthy'], 1)
        self.assertEqual(power['thrust_kn'], 120)
        self.assertEqual(power['acceleration'], 3)
        self.assertAlmostEqual(power['dv'], 800*9.80665*math.log(40/(40-13.5)))
        engines[0]['flameout'] = True
        self.assertFalse(self.call('contingency_nerv_power', self.state, self.cfg)['usable'])

    def test_orbit_first_only_when_nervs_were_already_active(self):
        self.arm_nervs(orbit=True)
        self.ship.update(altitude=30000, airspeed=1800, verticalspeed=300)
        self.call('contingency_update', self.state)
        self.assertEqual(self.state['phase'], 'orbit_raise')
        self.assertEqual(self.kos.globals.get_value('dapthrottle'), 1)
        self.assertEqual(self.state['orbit_pitch'], 25)
        self.assertTrue(any(n == 'contingency_orbit_attempt' for n, _ in self.events))
        self.assertFalse(any(a[0] == 'nervsoff' for a in self.actions if isinstance(a, tuple)))

    def test_early_failure_activates_nervs_for_recovery_without_orbit_attempt(self):
        self.arm_nervs(orbit=False)
        self.kos.globals['contingency_select'] = lambda cfg, *args: self.kos.globals.get_value(
            'contingency_candidate')(self.point(9000), self.point(10800), 90, 0, 'runway', cfg, *args)
        self.call('contingency_update', self.state)
        self.assertFalse(self.state['orbit_attempted'])
        self.assertEqual(self.state['phase'], 'glide')
        self.assertIn(('nervson', ()), self.actions)
        # Future thrust credited in selection must actually be requested.
        self.assertGreater(self.kos.globals.get_value('dapthrottle'), 0)

    def test_orbit_insufficient_fuel_falls_back_to_powered_recovery(self):
        self.arm_nervs(orbit=True, fuel=1)
        self.ship.update(altitude=30000, airspeed=1800, verticalspeed=300)
        self.call('contingency_update', self.state)
        self.assertTrue(self.state['orbit_abandoned'])
        self.assertEqual(self.state['phase'], 'entry_coast')
        self.assertTrue(self.state['active'])
        self.assertTrue(any(n == 'contingency_orbit_rejected' and 'fuel_or_thrust_budget' in d
                            for n, d in self.events))

    def test_orbit_progress_guard_abandons_failed_apoapsis_raise(self):
        self.arm_nervs(orbit=True)
        self.ship.update(altitude=30000, airspeed=1800, verticalspeed=300)
        self.call('contingency_update', self.state)
        self.kos.globals['time']['seconds'] += 31
        self.call('contingency_update', self.state)
        self.assertTrue(self.state['orbit_abandoned'])
        self.assertTrue(any(n == 'contingency_orbit_rejected' and 'apoapsis_not_growing' in d
                            for n, d in self.events))

    def test_orbit_coast_and_alignment_gate_control_insertion(self):
        self.arm_nervs(orbit=True)
        self.ship.update(altitude=85000, apoapsis=110000, airspeed=1800)
        self.call('contingency_update', self.state)
        self.assertEqual(self.state['phase'], 'orbit_coast')
        self.assertEqual(self.kos.globals.get_value('dapthrottle'), 0)
        self.ship['orbit']['eta']['apoapsis'] = 0
        self.call('contingency_update', self.state)
        self.assertEqual(self.state['phase'], 'orbit_insert')
        self.ship['facing']['vector'] = Vec(1, 0, 0)
        self.call('contingency_update', self.state)
        self.assertEqual(self.kos.globals.get_value('dapthrottle'), 0)
        self.ship['facing']['vector'] = Vec(0, 1, 0)
        self.call('contingency_update', self.state)
        self.assertGreater(self.kos.globals.get_value('dapthrottle'), 0)

    def test_safe_bound_orbit_completes_and_keeps_nervs_available(self):
        self.arm_nervs(orbit=True)
        self.ship.update(altitude=100000, periapsis=81000)
        self.call('contingency_update', self.state)
        self.assertFalse(self.state['active'])
        self.assertEqual(self.state['result']['reason'], 'stable_orbit_preserved')
        self.assertTrue(self.state['result']['success'])
        self.assertEqual(self.ship['control']['pilotmainthrottle'], 0)
        self.assertFalse(any(a[0] == 'nervsoff' for a in self.actions if isinstance(a, tuple)))

    def test_nerv_assist_is_cut_for_final_and_water_hold(self):
        self.arm_nervs()
        self.state['phase'] = 'final'
        self.state['target'] = self.call('contingency_candidate', self.point(6000),
            self.point(7800), 90, 0, 'ocean', self.cfg)
        self.ship.update(altitude=12, airspeed=90, verticalspeed=-1,
                         geoposition=self.point(6000, -10))
        self.ship['bounds']['bottomalt'] = 3
        self.call('contingency_update', self.state)
        self.assertEqual(self.state['phase'], 'ocean_ditch')
        self.assertEqual(self.kos.globals.get_value('dapthrottle'), 0)
        self.assertIn(('nervsoff', ()), self.actions)

    def test_pure_orbit_and_assist_math_against_independent_equations(self):
        kos = Runtime('\n'.join(source_function(SOURCE, name) for name in
            ('contingency_config', 'contingency_orbit_budget', 'contingency_orbit_pitch',
             'contingency_assist_height', 'contingency_recovery_throttle')))
        cfg = kos.call('contingency_config')
        budget, _ = kos.call_timed('contingency_orbit_budget', 3.5316e12, 600000, 30000,
            1800, 300, 100000, 2000, 3, cfg, ipu=2000, tick_seconds=.02)
        required = max(0, math.sqrt(3.5316e12*(2/630000-1/700000))-1800)+200
        self.assertAlmostEqual(budget['required_dv'], required)
        self.assertTrue(budget['possible'])
        self.assertEqual(kos.call('contingency_orbit_pitch', 10, 1800, 30000, 70000, cfg), 25)
        self.assertEqual(kos.call('contingency_orbit_pitch', 10, 1800, 75000, 70000, cfg), 60)
        self.assertEqual(kos.call('contingency_orbit_pitch', 10, 100, 3000, 70000, cfg), 10)
        self.assertAlmostEqual(kos.call('contingency_assist_height', 150, 9.81, 1, 1000, cfg),
                               ((150+10)**2-150**2)/(2*9.81))
        for phase in ('final', 'ocean_ditch', 'ground_stop'):
            self.assertEqual(kos.call('contingency_recovery_throttle', 90, -500, True, phase, cfg), 0)

    def test_failed_orbit_selects_and_flies_toward_runway_entry(self):
        self.arm_nervs(orbit=True, fuel=1000)
        self.ship.update(altitude=30000, airspeed=700, verticalspeed=100)
        self.ship['velocity']['orbit'] = Vec(100, 700, 0)
        self.kos.globals['get_geoposition_along_heading'] = lambda p, h, d: self.point(
            p['lng']+(-d if h % 360 > 180 else d))
        self.kos.globals['location_constants'] = {'kerbin': {
            'KSC_runway_09_start': self.point(145000), 'KSC_runway_09_end': self.point(147000)}}
        self.kos.globals['kerbinrunwayalt'] = {'KSC_runway': 70}
        # Low orbital speed makes insertion infeasible with the remaining fuel.
        self.call('contingency_update', self.state)
        self.assertTrue(self.state['orbit_abandoned'])
        self.assertEqual(self.state['phase'], 'powered_entry')
        self.assertEqual(self.state['entry_target']['location'], 'KSC')
        self.assertEqual(self.state['entry_target']['start']['lng'], 125000)
        self.assertGreater(self.kos.globals.get_value('dapthrottle'), 0)
        self.assertTrue(any(n == 'contingency_runway_entry' for n, _ in self.events))

    def test_orbital_coast_clears_stale_atmospheric_throttle_floor(self):
        source = (ROOT/'Script/Libraries/Poseidon_SSTO/control.ks').read_text()
        self.kos.load_source(source_function(source, 'envelope_refresh'), 'envelope.ks')
        self.state['phase'] = 'orbit_coast'
        self.kos.globals['abort_state'] = self.state
        self.kos.globals['step'] = 'contingency_abort'
        self.kos.globals['envelope_terrain_reset'] = lambda *args: None
        self.ship['altitude'] = 90000
        self.dap['envelope'].update(min_throttle=1, state='upset_pullup')
        self.call('envelope_refresh')
        self.assertEqual(self.dap['envelope']['min_throttle'], 0)
        self.assertEqual(self.dap['envelope']['regime'], 'contingency_orbit')

    def test_real_source_reaches_orbit_in_independent_vacuum_physics(self):
        from tools.pos_sim.contingency_scenarios import NervOrbitFixture
        fixture = NervOrbitFixture()
        result = fixture.run(stop_at_fallback=True)
        self.assertTrue(result['success'], result)
        self.assertEqual(result['reason'], 'nerv_orbit_complete')
        self.assertGreaterEqual(result['periapsis'], 79900)
        self.assertGreater(result['fuel'], 300)
        self.assertEqual({row['phase'] for row in fixture.trace},
                         {'orbit_raise', 'orbit_coast', 'orbit_insert'})
        self.assertTrue(all(row['throttle'] == 0 for row in fixture.trace if row['phase'] == 'orbit_coast'))
        self.assertTrue(all(row['alignment_deg'] <= 10 for row in fixture.trace
                            if row['phase'] == 'orbit_insert' and row['throttle'] > 0))
        self.assertEqual(result['ipu'], 2000)
        self.assertEqual(result['physics_tick'], .02)

    def test_orbit_screen_uses_vacuum_isp_but_assistance_uses_current_isp(self):
        engines = self.arm_nervs()
        self.state['lf_reserve'] = 300
        for engine in engines: engine['isp'] = 300
        power = self.call('contingency_nerv_power', self.state, self.cfg)
        self.assertAlmostEqual(power['vacuum_dv']/power['dv'], 800/300)
        self.assertEqual(power['isp'], 300)
        self.assertEqual(power['vacuum_isp'], 800)

    def test_fuel_reserve_is_used_until_actual_exhaustion(self):
        self.arm_nervs(orbit=False)
        self.kos.globals['contingency_select'] = lambda cfg, *args: self.kos.globals.get_value(
            'contingency_candidate')(self.point(6000), self.point(7800), 90, 0, 'runway', cfg, *args)
        self.call('contingency_update', self.state)
        reserve = self.state['dump_lf_floor']
        self.assertEqual(self.state['lf_reserve'], 0)
        self.assertTrue(self.state['fuel_dump_active'])
        self.ship['liquidfuel'] = reserve
        self.ship['airspeed'] = 120
        self.call('contingency_update', self.state)
        self.assertEqual(self.state['lf_reserve'], 0)
        self.assertEqual(self.state['released_lf_reserve'], reserve)
        self.assertFalse(self.state['fuel_dump_active'])
        self.assertTrue(self.state['nerv_power']['usable'])
        self.assertGreater(self.kos.globals.get_value('dapthrottle'), 0)
        self.assertTrue(any(n == 'contingency_reserve_released' for n, _ in self.events))
        self.ship['liquidfuel'] = 0
        self.call('contingency_update', self.state)
        self.assertEqual(self.kos.globals.get_value('dapthrottle'), 0)
        self.assertIn(('nervsoff', ()), self.actions)
        self.assertFalse(self.state['nerv_power']['usable'])
        self.assertTrue(any(n == 'contingency_nerv_status' and 'usable=False' in d
                            for n, d in self.events))

    def set_final_target(self, kind='land'):
        self.state['target'] = self.call('contingency_candidate', self.point(6000),
            self.point(7800), 90, 0, kind, self.cfg)
        self.state['phase'] = 'final'
        self.ship.update(altitude=30, geoposition=self.point(6000), airspeed=150,
                         verticalspeed=-3)
        self.ship['bounds']['bottomalt'] = 25

    def test_unsafe_final_speed_bank_and_alignment_keep_control(self):
        for fault in ('speed', 'bank', 'alignment', 'low_speed'):
            with self.subTest(fault=fault):
                self.setUp()
                self.set_final_target()
                if fault == 'speed':
                    self.ship['airspeed'] = 200
                    self.ship['verticalspeed'] = 0
                if fault == 'bank': self.kos.globals['roll_for'] = lambda: 30
                if fault == 'alignment': self.state['target']['heading'] = 135
                if fault == 'low_speed': self.ship['airspeed'] = 90
                self.call('contingency_update', self.state)
                self.assert_control_retained()
                self.assertEqual(self.state['phase'], 'emergency_final')
                self.assertEqual(self.dap['aoa']['target_bank'], 0)
                self.assertEqual(self.host.states['brakes'], fault == 'speed')
                self.assertNotIn('contingency_outcome', [n for n, _ in self.events])

    def test_low_clearance_uses_local_surface_without_search_yields(self):
        self.ship.update(altitude=30, airspeed=100)
        self.ship['bounds']['bottomalt'] = 25
        self.kos.globals['contingency_select'] = lambda *a: self.fail('screened search at low height')
        self.kos.globals['get_geoposition_along_heading'] = lambda *a: self.fail('terrain scan at impact height')
        self.call('contingency_update', self.state)
        self.assert_control_retained()
        self.assertEqual(self.state['phase'], 'emergency_final')
        self.assertEqual(self.state['target']['location'], 'local_surface')
        self.assertEqual(self.dap['aoa']['target_bank'], 0)

    def test_ground_stop_and_water_hold_continue_after_timeout(self):
        self.ship['status'] = 'LANDED'
        self.call('contingency_update', self.state)
        self.kos.globals['time']['seconds'] = 1500
        self.call('contingency_update', self.state)
        self.call('contingency_update', self.state)
        self.assert_control_retained()
        self.assertTrue(self.host.states['brakes'])
        self.assertEqual(sum(n == 'contingency_degraded' and 'reason=ground_stop_timeout|' in d
                             for n, d in self.events), 1)
        self.setUp()
        self.set_final_target('ocean')
        self.ship.update(altitude=12, airspeed=90, verticalspeed=-1,
                         geoposition=self.point(6000, -10))
        self.ship['bounds']['bottomalt'] = 3
        self.call('contingency_update', self.state)
        self.kos.globals['time']['seconds'] = 1500
        self.call('contingency_update', self.state)
        self.assert_control_retained()
        self.assertEqual(self.state['phase'], 'ocean_ditch')
        self.assertIn('ditch_timeout', self.state['degraded_reasons'])
        self.assertEqual(self.kos.globals.get_value('dapthrottle'), 0)

    def test_water_hold_crossing_coast_converts_to_land_touchdown(self):
        self.set_final_target('ocean')
        self.state['phase'] = 'ocean_ditch'
        self.state.update(ditch_aoa=15, ditch_last_ut=0)
        self.ship['geoposition']['terrainheight'] = 5
        self.ship['bounds']['bottomalt'] = 12
        self.call('contingency_update', self.state)
        self.assert_control_retained()
        self.assertEqual(self.state['phase'], 'emergency_final')
        self.assertEqual(self.state['target']['kind'], 'land')
        self.assertTrue(self.host.states['gear'])
        self.assertEqual(self.kos.globals.get_value('dapthrottle'), 0)
        self.assertEqual(self.dap['aoa']['target_bank'], 0)

    def test_emergency_final_retains_control_through_ground_bounce(self):
        self.ship.update(altitude=25, airspeed=90)
        self.ship['bounds']['bottomalt'] = 20
        self.call('contingency_update', self.state)
        self.ship['status'] = 'LANDED'
        self.ship['groundspeed'] = 80
        self.call('contingency_update', self.state)
        self.ship['status'] = 'FLYING'
        self.ship['verticalspeed'] = 3  # upward bounce must retain final protection
        self.ship['bounds']['bottomalt'] = 2
        self.call('contingency_update', self.state)
        self.assert_control_retained()
        self.assertEqual(self.state['phase'], 'emergency_final')
        self.assertEqual(self.kos.globals.get_value('dapthrottle'), 0)
        self.ship.update(status='LANDED', groundspeed=.5)
        self.call('contingency_update', self.state)
        self.assertFalse(self.state['active'])
        self.assertTrue(self.state['result']['success'])

    def test_recovery_timeout_switches_to_emergency_without_repeated_events(self):
        self.state['target'] = self.call('contingency_candidate', self.point(6000),
            self.point(7800), 90, 0, 'land', self.cfg)
        self.state['phase'] = 'glide'
        self.state['started_ut'] = 0
        self.kos.globals['time']['seconds'] = 1500
        self.call('contingency_update', self.state)
        self.call('contingency_update', self.state)
        self.assert_control_retained()
        self.assertEqual(self.state['phase'], 'emergency_glide')
        self.assertEqual(sum(n == 'contingency_degraded' and 'reason=recovery_timeout|' in d
                             for n, d in self.events), 1)

    def test_emergency_final_owns_protection_and_throttle_without_speed_dive(self):
        source = (ROOT/'Script/Libraries/Poseidon_SSTO/control.ks').read_text()
        self.kos.load_source(source_function(source, 'envelope_refresh'), 'envelope.ks')
        self.dap['envelope'].update(restore_steering=False, state='low_speed', max_aoa=5,
                                  min_throttle=1, max_bank=25)
        self.state['phase'] = 'emergency_final'
        self.kos.globals['abort_state'] = self.state
        self.kos.globals['step'] = 'contingency_abort'
        self.kos.globals['envelope_terrain_reset'] = lambda *a: None
        self.ship['airspeed'] = 90
        self.call('envelope_refresh')
        self.assertEqual(self.dap['envelope']['min_throttle'], 0)
        self.assertEqual(self.dap['envelope']['state'], 'normal')
        self.assertEqual(self.dap['envelope']['max_aoa'], self.cfg['emergency_land_max_aoa'])
        self.assertEqual(self.dap['envelope']['max_bank'], 0)

    def test_emergency_math_executes_real_functions_with_independent_expectations(self):
        kos = Runtime('\n'.join(source_function(SOURCE, name) for name in
            ('contingency_config', 'contingency_recovery_throttle',
             'contingency_emergency_score', 'contingency_emergency_command')))
        cfg = kos.call('contingency_config')
        score = lambda *a: kos.call('contingency_emergency_score', *a)
        self.assertLess(score(300, 0, 0, 0, 0, 0), score(300, 0, 0, 1, 0, 1))
        self.assertLess(score(300, 0, 0, 0, 0, 0), score(3000, 0, 0, 0, -100, 1))
        self.assertLess(score(300, 0, 0, 0, 0, 1), score(300, 0, 0, 0, 0, 0))
        slow, _ = kos.call_timed('contingency_emergency_command', 25, 90, -4, 8, .02,
            True, cfg, ipu=2000, tick_seconds=.02)
        self.assertGreater(slow['aoa'], 8)
        self.assertLessEqual(slow['aoa']-8, 3*.02+1e-10)
        self.assertEqual(slow['throttle'], 1)
        self.assertFalse(slow['brakes'])
        impact = kos.call('contingency_emergency_command', 2, 90, -4, 8, .02, True, cfg)
        self.assertEqual(impact['throttle'], 0)
        self.assertGreater(impact['aoa'], 8)
        limited = kos.call('contingency_emergency_command', 25, 90, -4, 15, .02, False, cfg)
        self.assertGreaterEqual(limited['aoa'], 15-3*.02-1e-10)
        self.assertEqual(limited['throttle'], 0)

    def test_emergency_selection_prefers_uniform_water_over_flat_land(self):
        self.kos.globals['get_geoposition_along_heading'] = lambda p, h, d: self.point(p['lng']+d, -10)
        candidate = self.call('contingency_select_emergency', self.cfg, 0)
        self.assertEqual(candidate['kind'], 'ocean')
        self.assertEqual(candidate['water_fraction'], 1)
        self.assertLess(self.kos.globals.get_value('time')['seconds'], 2)
        self.kos.globals['get_geoposition_along_heading'] = lambda p, h, d: self.point(p['lng']+d, 5)
        candidate = self.call('contingency_select_emergency', self.cfg, 0)
        self.assertEqual(candidate['kind'], 'land')
        self.assertEqual(candidate['water_fraction'], 0)

    def test_escape_trajectory_is_not_successful_stable_orbit(self):
        self.ship.update(altitude=90000, periapsis=80000)
        self.ship['orbit']['eccentricity'] = 1.1
        self.call('contingency_update', self.state)
        self.assert_control_retained()
        self.assertEqual(self.state['phase'], 'entry_coast')

    def test_emergency_logger_records_cached_decisions_without_scanning(self):
        self.ship.update(altitude=25, airspeed=90)
        self.call('contingency_update', self.state)
        source = (ROOT/'Script/Libraries/Poseidon_SSTO/flight_log.ks').read_text()
        self.kos.load_source(source_function(source, 'flight_log_contingency_sample'), 'logger.ks')
        self.kos.globals['get_geoposition_along_heading'] = lambda *a: self.fail('logger terrain scan')
        self.call('flight_log_contingency_sample', self.state)
        sample = [d for n, d in self.events if n == 'contingency_sample'][-1]
        for field in ('recovery_reason=insufficient_height_to_search', 'emergency=True',
                      'released_lf_reserve=', 'emergency_aoa=', 'emergency_desired_vs=',
                      'risk_score=', 'ridge=', 'bottom_height=', 'bank='):
            self.assertIn(field, sample)

    def test_emergency_power_and_flare_use_clearance_above_high_terrain(self):
        self.arm_nervs()
        self.ship.update(altitude=1030, airspeed=90, verticalspeed=-4,
                         geoposition=self.point(0, 1000))
        self.ship['bounds']['bottomalt'] = 1025
        self.call('contingency_update', self.state)
        self.assert_control_retained()
        self.assertEqual(self.state['phase'], 'emergency_final')
        self.assertEqual(self.state['emergency_bottom_clearance'], 25)
        self.assertEqual(self.state['emergency_desired_vs'], -2.5)
        self.assertGreater(self.kos.globals.get_value('dapthrottle'), 0)
        self.ship['altitude'] = 1010
        self.ship['bounds']['bottomalt'] = 1005
        self.call('contingency_update', self.state)
        self.assertEqual(self.kos.globals.get_value('dapthrottle'), 0)
        self.assertEqual(self.state['emergency_desired_vs'], -.7)

    def test_land_target_reaching_water_commits_to_gear_up_ditch(self):
        self.set_final_target('land')
        self.ship.update(altitude=12, geoposition=self.point(6000, -10))
        self.ship['bounds']['bottomalt'] = 3
        self.call('contingency_update', self.state)
        self.assert_control_retained()
        self.assertEqual(self.state['phase'], 'ocean_ditch')
        self.assertEqual(self.state['target']['kind'], 'ocean')
        self.assertFalse(self.host.states['gear'])
        self.assertEqual(self.kos.globals.get_value('dapthrottle'), 0)

    def test_emergency_replans_lost_target_without_turning_back(self):
        self.kos.globals['contingency_select'] = lambda *a: {'selected': False}
        self.call('contingency_update', self.state)
        self.kos.globals['heading_to_target'] = lambda *a: 270
        self.call('contingency_update', self.state)
        self.assertEqual(self.dap['aoa']['target_bank'], 0)
        targets_before = sum(n == 'contingency_emergency_target' for n, _ in self.events)
        self.kos.globals['time']['seconds'] = self.state['emergency_replan_ut']+1
        self.call('contingency_update', self.state)
        self.assert_control_retained()
        self.assertEqual(sum(n == 'contingency_emergency_target' for n, _ in self.events), targets_before+1)
        self.assertIn('emergency_target_lost', self.state['degraded_reasons'])
        self.assertEqual(self.dap['aoa']['target_bank'], 0)

    def test_live_descent_shortens_emergency_search_before_impact(self):
        self.ship.update(altitude=180, verticalspeed=-100, airspeed=120)
        def tick(dt):
            self.kos.globals.get_value('time')['seconds'] += dt
            self.ship['altitude'] -= 100*dt
        self.kos.scheduler = OpcodeScheduler(ipu=2000, tick_seconds=.02, on_tick=tick)
        candidate = self.kos.globals.get_value('contingency_select_emergency')(self.cfg, 0)
        self.assertTrue(candidate['selected'])
        self.assertLess(self.kos.globals.get_value('time')['seconds'], .5)
        self.assertGreater(self.ship['altitude'], 130)

    def test_emergency_screen_penalizes_coast_and_intervening_ridge(self):
        flat = self.call('contingency_emergency_candidate', self.point(3000), 90, self.cfg, 0)
        self.kos.globals['get_geoposition_along_heading'] = lambda p, h, d: self.point(p['lng']+d, 5000)
        ridge = self.call('contingency_emergency_candidate', self.point(3000), 90, self.cfg, 0)
        self.assertGreater(ridge['ridge'], 0)
        self.assertGreater(ridge['score'], flat['score'])
        # Alternate water and dry samples cannot be reported as a water corridor.
        self.kos.globals['get_geoposition_along_heading'] = lambda p, h, d: self.point(p['lng']+d, -10 if d < 500 else 5)
        mixed = self.call('contingency_emergency_candidate', self.point(3000, -10), 90, self.cfg, 0)
        self.assertEqual(mixed['kind'], 'land')
        self.assertGreater(mixed['water_fraction'], 0)
        self.assertLess(mixed['water_fraction'], 1)

    def test_success_completion_is_idempotent_and_does_not_reacquire_control(self):
        self.ship.update(status='LANDED', groundspeed=.5)
        self.call('contingency_update', self.state)
        count = len(self.actions)
        self.call('contingency_update', self.state)
        self.assertEqual(len(self.actions), count)
        self.assertFalse(self.state['active'])

    def test_failure_refresh_does_not_reset_contingency_phase(self):
        source = (ROOT/'Script/Libraries/Poseidon_SSTO/craft_Poseidon_SSTO.ks').read_text()
        kos = ScriptRuntime(ROOT, self.host)
        kos.load_source(source_function(source, 'abort_refresh_state') + '\n' +
                        source_function(source, 'recovery_apply_limits'), 'refresh.ks')
        kos.globals['rapiers'] = False
        kos.globals['nervs'] = False
        kos.globals['abort_engine_snapshot'] = lambda: {}
        kos.globals['aves'] = {'Abort': {'contingency_rapiers_out': 4}}
        kos.globals['time'] = {'seconds': 10}
        kos.globals['flight_log_event'] = lambda *a: None
        self.state['engines'] = {'rapier': {'failed': 4}, 'nerv': {'failed': 0}}
        self.state['phase'] = 'final'
        kos.globals.get_value('abort_refresh_state')(self.state)
        self.assertEqual(self.state['phase'], 'final')
        self.state['mode'] = 'rtls'
        self.state['handoff'] = {'started': True}
        kos.globals.get_value('abort_refresh_state')(self.state)
        self.assertEqual(self.state['phase'], 'initialize')
        self.assertFalse(self.state['handoff']['started'])


if __name__ == '__main__':
    unittest.main()
