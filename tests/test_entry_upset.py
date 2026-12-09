"""Exercise real envelope recovery across the atmosphere interface."""
from pathlib import Path
import unittest

from tools.pos_sim.kos_script_runtime import ScriptRuntime
from test_contingency import FixtureHost
from test_navigation_math import source_function

ROOT = Path(__file__).resolve().parents[1]


class EntryUpsetTest(unittest.TestCase):
    def setUp(self):
        self.kos = ScriptRuntime(ROOT, FixtureHost())
        source = (ROOT/'Script/Libraries/Poseidon_SSTO/control.ks').read_text()
        self.kos.load_source('\n'.join(source_function(source, n) for n in
            ('envelope_clamp', 'envelope_upset_release', 'envelope_refresh')), 'envelope.ks')
        self.cfg = dict(low_speed=115, minimum_safe_speed=110, low_speed_throttle=.75,
            high_speed=800, entry_speed=1350, max_aoa_normal=30, max_bank_normal=90,
            max_aoa_entry=20, max_bank_entry=120, recovery_safe_aoa=15,
            recovery_exit_pitch=30, entry_recovery_max_bank=10,
            entry_recovery_max_aoa_rate=2, entry_recovery_stable_time=1,
            rcs_error_aoa=.75, rcs_error_general=1.5, upset_aoa=35,
            upset_confirm_time=.75, rcs_pitchdown_confirm_time=.25,
            rcs_general_confirm_time=.5, rcs_release_time=1, Terrain={})
        self.env = dict(state='normal', last_aoa=180, last_speed=2200,
            last_pitch_error=0, pitchdown_timer=0, authority_timer=0,
            upset_timer=0, stable_timer=0, rcs_assist=False, restore_steering=False)
        self.ship = dict(altitude=69999, airspeed=2200, status='FLYING',
            body={'atm': {'exists': True, 'height': 70000}})
        self.aoa, self.bank, self.pitch = 180, 0, -8
        self.events = []
        g = self.kos.globals
        g['dap'] = dict(envelope=self.env, dt=.25, dap_mode='auto', str_mode='aoa',
                        aoa={'target_aoa': 20}, aerostr={'targetPitch': 12})
        g['aves'] = {'Envelope': self.cfg, 'TEAMAltitude': 15000}
        g['ship'] = self.ship
        g['step'] = 'reentry_low'
        g['calc_aoa'] = lambda: self.aoa
        g['roll_for'] = lambda: self.bank
        g['pitch_for'] = lambda: self.pitch
        g['envelope_terrain_reset'] = lambda *args: None
        g['envelope_terrain_refresh'] = lambda *args: None
        g['flight_log_event'] = lambda *args: self.events.append(args)

    def tick(self, count=1):
        for _ in range(count):
            self.kos.globals.get_value('envelope_refresh')()

    def test_backward_interface_then_stable_descent_restores_guidance(self):
        self.ship['altitude'] = 70001
        self.tick()
        self.assertEqual(self.env['state'], 'normal')
        self.ship['altitude'] = 69999
        self.tick(3)
        self.assertEqual(self.env['state'], 'upset_zero_aoa')
        self.aoa = 8
        self.tick()
        self.assertEqual(self.env['state'], 'upset_pullup')
        self.tick(3)
        self.assertEqual(self.env['state'], 'upset_pullup')
        self.tick()
        self.assertEqual(self.env['state'], 'normal')
        self.assertTrue(self.env['restore_steering'])
        self.assertEqual(self.env['min_throttle'], 0)
        self.assertEqual(self.env['upset_timer'], 0)
        self.assertFalse(self.env['rcs_assist'])
        self.assertEqual(self.events[-1][0], 'upset_recovered')
        self.tick()
        self.assertEqual(self.env['state'], 'normal')

    def test_unstable_or_inverted_attitude_resets_release_dwell(self):
        self.env.update(state='upset_pullup', last_aoa=8)
        self.aoa = 8
        self.tick(3)
        self.bank = 180
        self.tick()
        self.assertEqual(self.env['stable_timer'], 0)
        self.bank = 0
        self.aoa = 12  # Rapid AoA change is unsafe even inside the AoA limit.
        self.tick()
        self.assertEqual(self.env['stable_timer'], 0)
        self.aoa = 40
        self.tick(6)
        self.assertEqual(self.env['state'], 'upset_pullup')
        self.assertEqual(self.env['stable_timer'], 0)

    def test_non_entry_retains_pitch_recovery(self):
        self.kos.globals['step'] = 'TEAM'
        self.env.update(state='upset_pullup', last_aoa=8)
        self.aoa = 8
        self.tick(8)
        self.assertEqual(self.env['state'], 'upset_pullup')
        self.pitch = 30
        self.tick()
        self.assertEqual(self.env['state'], 'normal')

    def test_terrain_escape_keeps_priority(self):
        self.env.update(state='terrain_pullup', last_aoa=8)
        self.cfg['Terrain'] = {'pullup_aoa': 8}
        self.env['terrain_navigation'] = {'mode':'climb'}
        self.cfg['max_bank_recovery'] = 0
        self.aoa = 8
        self.tick(8)
        self.assertEqual(self.env['state'], 'terrain_pullup')
        self.assertEqual(self.env['min_throttle'], 1)
