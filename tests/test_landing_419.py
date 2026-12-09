"""Local source regressions for flight-419 flare/contact/brake refinement."""
import unittest

import test_terminal_guidance_laws as laws
from tools.pos_sim.kos_runtime import Runtime


class Landing419Test(unittest.TestCase):
    def setUp(self):
        self.config = laws.landing_config()
        self.route_config = laws.terminal_config()
        self.kos = Runtime('\n'.join(laws.function_source(laws.LIB/'terminal_route.ks', name)
            for name in ('terminal_landing_flare_command', 'terminal_landing_rollout_pitch',
                         'terminal_brake_timing')))

    def test_flare_never_steepens_preflare_and_keeps_progress_after_height_increase(self):
        previous = -4
        targets = []
        for height in (35, 34.5, 30, 25, 28, 20, 15, 10, 3, 7, 0):
            command = self.kos.call('terminal_landing_flare_command',
                                    height, -4, previous, self.config)
            self.assertGreaterEqual(command['desired_vs'], previous)
            self.assertLessEqual(command['desired_vs'], -.7)
            self.assertGreaterEqual(command['fraction'], 0)
            self.assertLessEqual(command['fraction'], 1)
            previous = command['desired_vs']
            targets.append(previous)
        self.assertEqual(targets[0], -4)
        self.assertAlmostEqual(targets[-1], -.7)
        # Smooth endpoints, including the exact 35 m boundary.
        near = self.kos.call('terminal_landing_flare_command', 34.999, -4, -4, self.config)
        self.assertAlmostEqual(near['desired_vs'], -4, places=6)
        for entry in (-45, -7, -4, -1):
            command = self.kos.call('terminal_landing_flare_command',35, entry, entry, self.config)
            self.assertGreaterEqual(command['desired_vs'], entry)

    def fixture(self):
        fixture = laws.TerminalPreflareCommitSourceReplayTest()
        fixture.setUp()
        return fixture

    def test_live_owner_preserves_pitch_at_flare_boundary(self):
        fixture = self.fixture()
        g = fixture.host.kos.globals
        sample = dict(fixture.samples[-1], ut=310092.2, altitude=1223.1,
                      airspeed=125.5, surface_speed=125.5, vertical_speed=-7.41)
        fixture._set_row(sample, True, False, step='landing')
        route = fixture.host.call('terminal_route_init')
        route['phase'] = 'final'
        g.update({'terminal_route': route, 'landing_preflare_active': True,
                  'landing_preflare_escape_since': -1, 'step': 'landing'})
        g['terminal_landing_preflare_guidance'] = lambda route: {'desired_vs': -4, 'unsafe': False}
        fixture.host.call('replay_production_landing_step')
        before_pitch = g.get_value('dap')['aerostr']['turn_pitch']
        sample.update(ut=310092.4, altitude=1222.5)
        fixture._set_row(sample, True, False, step='landing')
        fixture.host.call('replay_production_landing_step')
        self.assertAlmostEqual(route['landing_flare_entry_vs'], -4)
        self.assertGreaterEqual(g.get_value('terminal_route_debug')['landing_desired_vs'], -4)
        self.assertGreaterEqual(g.get_value('dap')['aerostr']['turn_pitch'], before_pitch)
        self.assertTrue(g.get_value('landing_flare_started'))

    def test_confirmed_contact_keeps_brakes_and_power_cut_during_high_bounce(self):
        fixture = self.fixture()
        g = fixture.host.kos.globals
        sample = dict(fixture.samples[-1], ut=310097, altitude=1190,
                      airspeed=123, surface_speed=123, vertical_speed=-2)
        fixture._set_row(sample, True, False, step='landing', overrides={'status': 'LANDED'})
        route = fixture.host.call('terminal_route_init')
        route['phase'] = 'final'
        g.update({'terminal_route': route, 'step': 'landing', 'landing_preflare_active': False})
        g['pitch_for'] = lambda: 8
        fixture.host.call('replay_production_landing_step')
        self.assertEqual(g.get_value('dap')['aerostr']['turn_pitch'], 8)
        sample.update(ut=310097.2, altitude=1203, vertical_speed=3, airspeed=115, surface_speed=115)
        fixture._set_row(sample, True, False, step='landing')
        fixture.host.call('replay_production_landing_step')
        self.assertEqual(g.get_value('dapthrottle'), 0)
        self.assertTrue(g.get_value('brakes'))
        self.assertAlmostEqual(g.get_value('dap')['aerostr']['turn_pitch'], 7.4)

    def test_rollout_nose_lowering_is_bounded_and_ignores_suspension_vs(self):
        previous = 9
        for _ in range(30):
            pitch = self.kos.call('terminal_landing_rollout_pitch', previous, .16, self.config)
            self.assertLessEqual(pitch, previous)
            self.assertGreaterEqual(pitch, 0)
            self.assertLessEqual(previous-pitch, .480001)
            previous = pitch
        self.assertEqual(previous, 0)

    def test_brake_delay_is_continuous_and_protections_and_urgency_bypass_it(self):
        config = self.route_config['BrakeTiming']
        def command(prior, request, pending, released, now, urgent=False):
            return self.kos.call('terminal_brake_timing', prior, request,
                                  pending, released, now, urgent, config)
        first = command(False, True, -1, 100, 100.1)
        self.assertFalse(first['command'])
        self.assertFalse(command(False, True, first['pending_since'],100,105.9)['command'])
        self.assertTrue(command(False, True, first['pending_since'],100,106)['command'])
        self.assertTrue(command(False, True, -1,100,100.2,True)['command'])
        self.assertFalse(command(True,False,-1,100,100.2)['command'])
        self.assertEqual(command(False,False,100,100,100.2)['pending_since'],-1)
        self.assertTrue(command(True,True,-1,100,100.2)['command'])

    def test_contact_logger_distinguishes_rebound_confirmation_and_bounce(self):
        fixture = self.fixture()
        host = fixture.host
        g = host.kos.globals
        host.kos.load_source(laws.function_source(laws.LIB/'flight_log.ks', 'flight_log_flare_transition')+'\n'+laws.function_source(laws.LIB/'flight_log.ks', 'flight_log_landing_contact'), 'real-contact-observer')
        g['pos_log_flare_corridor_active'] = False
        for level in (0, 1, 2, 3):
            g['pos_log_level'] = level
            g['pos_log_landing_contact'] = {'status': '', 'confirmed': False,
                'rebound_seen': False, 'previous_vs': 0, 'previous_ut': -1}
            host.events.clear()
            for index, (status, confirmed, vs) in enumerate((
                ('FLYING',False,-7), ('FLYING',False,3), ('LANDED',True,-2),
                ('FLYING',True,2), ('LANDED',True,-1), ('LANDED',True,0))):
                sample = dict(fixture.samples[-1], ut=310096+index*.16, vertical_speed=vs)
                fixture._set_row(sample, True, True, step='landing', overrides={'status': status})
                host.call('flight_log_landing_contact',confirmed,3,8)
            details = [detail for name, detail in host.events if name=='landing_contact_state']
            if level==0:
                self.assertEqual(details, [])
            else:
                self.assertEqual(len(details),4)
                for state,detail in zip(('unconfirmed_rebound','touchdown','bounce','recontact'),details):
                    self.assertIn('state='+state,detail)
                    self.assertIn('previous_vertical_speed=',detail)
                    self.assertIn('sample_dt=',detail)

    def test_pure_helpers_fit_standard_ipu_budget(self):
        for name, args in (
            ('terminal_landing_flare_command', (34.5,-4,-4,self.config)),
            ('terminal_landing_rollout_pitch', (8,.16,self.config)),
            ('terminal_brake_timing', (False,True,-1,100,102,False,self.route_config['BrakeTiming'])),
        ):
            _, profile = self.kos.call_timed(name,*args,ipu=2000,tick_seconds=.02)
            self.assertLess(profile.total_opcodes,2000)
