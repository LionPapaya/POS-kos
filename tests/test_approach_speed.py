"""Execute the onboard speed/brake laws, including the configured thresholds."""
from pathlib import Path
import re
import unittest
from types import SimpleNamespace

from tools.pos_sim.kos_script_runtime import ScriptRuntime
from tools.pos_sim.kos_runtime import Runtime

ROOT = Path(__file__).resolve().parents[1]
LIB = ROOT / "Script/Libraries/Poseidon_SSTO"


def function_source(name):
    source = (LIB / "terminal_route.ks").read_text()
    match = re.search(r"^function " + name + r"\s*\{", source, re.M)
    following = re.search(r"^function ", source[match.end():], re.M)
    end = match.end() + following.start() if following else len(source)
    return source[match.start():end]


def craft_config(name):
    source = (LIB / "craft_Poseidon_SSTO.ks").read_text()
    start = source.index('Poseidon_SSTO:add("' + name + '",lex(')
    start = source.index('lex(', start)
    end = source.index(')).', start) + 1
    return Runtime('function fixture_config_value { return ' + source[start:end] + '. }').call('fixture_config_value')


class ApproachSpeedTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.kos = Runtime('\n'.join(function_source(name) for name in (
            'approach_brake_band', 'terminal_speed_control_active',
            'terminal_brake_decision', 'landing_brake_decision',
        )))
        cls.config = craft_config('TerminalRoute')
        cls.landing = craft_config('Landing')

    def terminal(self, previous, speed, energy=100, phase='final', active=True):
        return self.kos.call('terminal_brake_decision', previous, phase, active,
                             speed, energy, self.config)

    def land(self, previous, speed, ground=False, height=25):
        return self.kos.call('landing_brake_decision', previous, speed,
                             ground, height, self.landing)

    def test_final_activation_leaves_early_descent_and_other_legs_on_energy_control(self):
        for phase, distance, expected in (
            ('final', 10001, False), ('final', 10000, True),
            ('final', 1500, True), ('final', 400, True),
            ('base', 1000, False), ('go_around', 1000, False),
        ):
            with self.subTest(phase=phase, distance=distance):
                self.assertEqual(self.kos.call('terminal_speed_control_active',
                    phase, distance, self.config['ApproachSpeed']), expected)
        self.assertEqual(self.config['ApproachSpeed']['target_speed'], 125)

    def test_final_brakes_before_old_energy_boundary_and_retains_state_in_band(self):
        # Overspeed with no excess total energy still requires final speed control.
        self.assertTrue(self.terminal(False, 131)['command'])
        self.assertFalse(self.terminal(False, 130)['command'])
        self.assertTrue(self.terminal(True, 130)['command'])
        self.assertFalse(self.terminal(False, 127)['command'])
        self.assertTrue(self.terminal(True, 127)['command'])
        self.assertFalse(self.terminal(True, 125)['command'])
        # Being high must not keep airbrakes deployed below the speed release.
        self.assertFalse(self.terminal(True, 124, energy=300)['command'])

    def test_small_speed_disturbances_do_not_repeat_switches(self):
        state = False
        changes = 0
        for speed in [129.9, 130.1, 129.8, 130.2, 128, 125.1, 125,
                      125.2, 124.9, 126, 129.9]:
            next_state = self.terminal(state, speed)['command']
            changes += state != next_state
            state = next_state
        self.assertEqual(changes, 2)

    def test_protections_release_even_when_speed_band_would_hold_brakes(self):
        for speed, energy, phase, reason in (
            (135, -221, 'final', 'low_energy'),
            (119, 400, 'final', 'low_speed'),
            (150, 400, 'go_around', 'go_around'),
        ):
            result = self.terminal(True, speed, energy, phase)
            self.assertFalse(result['command'])
            self.assertEqual(result['reason'], reason)

    def test_earlier_descent_uses_energy_hysteresis(self):
        self.assertTrue(self.terminal(False, 143, energy=151, active=False)['command'])
        self.assertTrue(self.terminal(True, 143, energy=149, active=False)['command'])
        self.assertFalse(self.terminal(True, 143, energy=50, active=False)['command'])
        self.assertEqual(self.terminal(False, 143, active=False)['mode'], 'energy')

    def test_landing_brakes_release_above_approach_reference(self):
        self.assertFalse(self.land(False, 125))
        self.assertFalse(self.land(True, 130))
        self.assertTrue(self.land(True, 132))
        self.assertFalse(self.land(False, 135))
        self.assertTrue(self.land(False, 135.1))
        self.assertFalse(self.land(True, 120))

    def test_contact_and_low_bounce_keep_wheel_brakes_on_below_speed_band(self):
        self.assertTrue(self.land(False, 80, height=10))
        self.assertTrue(self.land(False, 80, height=3))
        self.assertTrue(self.land(False, 0, ground=True, height=25))
        self.assertFalse(self.land(True, 96, height=11))

    def test_brake_events_preserve_logging_levels_and_diagnostic_fields(self):
        source = (LIB / 'flight_log.ks').read_text()
        start = source.index('function flight_log_approach_brake {')
        end = source.index('function flight_log_event {', start)
        def unknown_name(name):
            raise NameError(name)
        host = SimpleNamespace(resolve_name=unknown_name, builtins=lambda: {})
        kos = ScriptRuntime(ROOT, host)
        kos.load_source(source[start:end], 'flight_log_approach_brake')
        emit = kos.globals.get_value('flight_log_approach_brake')
        events = []
        kos.globals['flight_log_event'] = lambda name, detail: events.append((name, detail))
        # Disabled logging must return before even accessing the vessel.
        kos.globals['pos_log_level'] = 0
        emit('landing', 'speed_band', True,
                 125, 100, 97, 0)
        self.assertEqual(events, [])
        kos.globals['ship'] = {'airspeed': 110, 'verticalspeed': -5, 'status': 'FLYING'}
        for level in (1, 2, 3):
            kos.globals['pos_log_level'] = level
            emit('landing', 'speed_band', True,
                     125, 100, 97, 0)
        self.assertEqual(len(events), 3)
        for name, detail in events:
            self.assertEqual(name, 'approach_brake')
            for field in ('mode=landing', 'reason=speed_band', 'airspeed=110',
                          'reference_speed=125', 'engage_speed=100',
                          'release_speed=97', 'vessel_status=FLYING'):
                self.assertIn(field, detail)

    def test_switching_law_runs_under_standard_scheduler(self):
        _, profile = self.kos.call_timed('terminal_brake_decision', True,
            'final', True, 128, 0, self.config, ipu=2000, tick_seconds=0.02)
        self.assertLess(profile.total_opcodes, 2000)


if __name__ == '__main__':
    unittest.main()
