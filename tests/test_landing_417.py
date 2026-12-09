"""Local flight-417 regression evidence; execute production KerboScript."""
import unittest

from tools.pos_sim.kos_runtime import Runtime
import test_terminal_guidance_laws as laws
from test_terminal_guidance_laws import (
    LIB, function_source,
    landing_config, terminal_config,
)
from test_approach_speed import craft_config


class Landing417Test(unittest.TestCase):
    def setUp(self):
        self.fixture = laws.TerminalPreflareCommitSourceReplayTest()
        self.fixture.setUp()
        self.host = self.fixture.host
        self.g = self.host.kos.globals
        self.config = terminal_config()

    def set_landing_row(self, sample, brakes=True):
        self.fixture._set_row(sample, True, brakes, step='landing')
        if not hasattr(self, 'route'):
            self.route = self.host.call('terminal_route_init')
            self.route['phase'] = 'final'
            self.route['landing_handoff_kind'] = 'preflare'
        self.g.update({
            'terminal_route': self.route, 'step': 'landing',
            'landing_preflare_active': True,
            'landing_ground_contact_seen': False,
            'landing_preflare_brakes': brakes,
            'landing_preflare_escape_since': -1,
        })

    def test_speed_preview_bounds_and_contact_cutoff(self):
        helper = Runtime(function_source(LIB/'terminal_route.ks',
                                         'terminal_landing_speed_command'))
        config = landing_config()
        def command(speed, previous=-1, dt=-1, scale=1, ground=False, height=100):
            return helper.call('terminal_landing_speed_command', speed, previous,
                               dt, scale, ground, height, config, 125)
        self.assertEqual(command(130)['command'], 0)
        self.assertAlmostEqual(command(125, 126, 1)['predicted'], 122)
        self.assertGreater(command(125, 126, 1)['command'], 0)
        self.assertEqual(command(110)['command'], .7)
        self.assertEqual(command(110, ground=True)['command'], 0)
        self.assertEqual(command(110, height=10)['command'], 0)
        self.assertEqual(command(110, 160, 0)['predicted'], 110)
        self.assertEqual(command(110, 160, 2)['predicted'], 110)
        self.assertEqual(command(130, 160, .02)['predicted'], 115)
        self.assertEqual(command(125, scale=1.12)['target'], 140)
        _, profile = helper.call_timed('terminal_landing_speed_command',
            125, 126, .3, 1, False, 100, config, 125, ipu=2000, tick_seconds=.02)
        self.assertLess(profile.total_opcodes, 2000)

    def test_gpws_allows_tracking_but_retains_capture_limits(self):
        source = LIB/'control.ks'
        self.host.kos.load_source('\n'.join(function_source(source, name) for name in (
            'envelope_terrain_final_sink_limit', 'envelope_terrain_final_cross_track_limit', 'envelope_terrain_landing_inhibit_reason')),
            'real-gpws-final-capture')
        self.g.get_value('aves')['Envelope'] = craft_config('Envelope')
        terrain = self.g.get_value('aves')['Envelope']['Terrain']
        self.assertEqual(self.host.call('envelope_terrain_final_sink_limit',
                                       terrain, self.config), -53)
        sample = dict(self.fixture.samples[-1], vertical_speed=-52, altitude=2200,
                      airspeed=155, surface_speed=155)
        self.set_landing_row(sample)
        self.g['step'] = 'TEAM'
        self.g['terminal_route_geometry'] = lambda: {
            'distance': 5500, 'cross_track': 0, 'heading_error': 0, 'along_track': 5500}
        self.g['calculate_glideslope_alt'] = lambda distance: 2100
        def capture():
            return self.host.call('envelope_terrain_landing_inhibit_reason',
                                  {'terrain_final_captured': False})
        self.assertEqual(capture(), 'terminal_final_captured')
        ship = self.g.get_value('ship')
        ship['verticalspeed'] = -54
        self.assertEqual(capture(), '')
        ship['verticalspeed'] = -45
        ship['altitude'] = 2070
        self.assertEqual(capture(), '')
        ship['altitude'] = 2200
        ship['airspeed'] = 110
        self.assertEqual(capture(), '')
        ship['airspeed'] = 155
        self.g['terminal_route_geometry'] = lambda: {
            'distance': 5500, 'cross_track': 301, 'heading_error': 0, 'along_track': 5500}
        self.assertEqual(capture(), '')

    def test_power_starts_while_speed_still_above_reference_and_releases_brakes(self):
        sample = dict(self.fixture.samples[-1], ut=310050, altitude=1400,
                      radar_altitude=212, airspeed=130, surface_speed=130,
                      vertical_speed=-10)
        self.set_landing_row(sample)
        self.route['landing_speed_previous'] = 131
        self.route['landing_speed_time'] = 310049.7
        # Isolate ownership from the independently tested preflare geometry.
        self.g['terminal_landing_preflare_guidance'] = lambda route: {'desired_vs': -7, 'unsafe': False}
        self.host.call('replay_production_landing_step')
        self.assertGreater(self.g.get_value('dapthrottle'), 0)
        self.assertFalse(self.g.get_value('brakes'))
        self.assertFalse(self.g.get_value('landing_preflare_brakes'))
        self.assertEqual(self.g.get_value('terminal_route_debug')['throttle'],
                         self.g.get_value('dapthrottle'))

    def test_low_speed_requests_escape_before_clearance_is_exhausted(self):
        sample = dict(self.fixture.samples[-1], ut=310050, altitude=1350,
                      radar_altitude=162, airspeed=121, surface_speed=121,
                      vertical_speed=-10)
        self.set_landing_row(sample, brakes=False)
        command = self.host.call('terminal_landing_preflare_guidance', self.route)
        self.assertTrue(command['unsafe'])
        self.assertEqual(command['escape_reason'], 'low_airspeed')
        self.assertGreater(sample['altitude'] - 1188, 100)

    def test_landing_speed_logger_is_passive_and_records_only_transitions(self):
        self.host.kos.load_source(function_source(LIB/'flight_log.ks',
                                  'flight_log_landing_speed'), 'real-speed-observer')
        self.g['pos_log_last_landing_speed_assist'] = False
        self.g['pos_log_level'] = 0
        self.host.call('flight_log_landing_speed', {}, False, 100)
        self.assertFalse(self.host.events)
        self.fixture._set_row(self.fixture.samples[-1], True, False, step='landing')
        for level in (1, 2, 3):
            self.g['pos_log_level'] = level
            self.g['pos_log_last_landing_speed_assist'] = False
            for _ in range(2):
                self.host.call('flight_log_landing_speed',
                    {'command': .5, 'target': 125, 'predicted': 121}, False, 100)
        events = [detail for name, detail in self.host.events if name == 'landing_speed_assist']
        self.assertEqual(len(events), 3)
        for detail in events:
            self.assertIn('target_speed=125', detail)
            self.assertIn('predicted_speed=121', detail)
            self.assertIn('brakes=False', detail)
