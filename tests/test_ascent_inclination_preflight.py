"""Execute the real orbit-main inclination rejection/preflight branch."""
from pathlib import Path
import unittest

from tools.pos_sim.kos_script_runtime import ScriptRuntime
from test_contingency import FixtureHost


ROOT = Path(__file__).resolve().parents[1]
MAIN = ROOT / "Script/Poseidon_SSTO/Poseidon_SSTO_Orbit_Main.ks"


def inclination_preflight_source():
    source = MAIN.read_text(encoding="utf-8-sig")
    start = source.index("local inclination_command is ascent_inclination_guidance(")
    # Execute the actual rejection/guard and the first takeoff preflight
    # calculation. The full guarded guidance body contains legacy actuator
    # commands that the hosted offline parser does not model.
    end_marker = 'set ascent_display_state["takeoff_estimate"] to takeoff_estimate.'
    end = source.index(end_marker, start) + len(end_marker)
    return source[start:end] + "\n} // close the production valid-command guard for this focused slice\n"


class AscentInclinationPreflightTest(unittest.TestCase):
    def execute_branch(self, command):
        host = FixtureHost()
        runtime = ScriptRuntime(ROOT, host)
        globals_ = runtime.globals
        calls = []
        events = []
        estimate = {
            "reason": "stubbed estimate",
            "required_runway_m": 500,
            "remaining_runway_m": 1000,
            "required_departure_m": 600,
        }
        runway = {
            "heading": 90,
            "altitude": 0,
            "location": "KSC",
            "runway_num": "09",
            "start": "runway_start",
            "end": "runway_end",
        }
        globals_.update({
            "ascent_inclination_guidance": lambda target, latitude: command,
            "ship": {
                "latitude": 5,
                "airspeed": 0,
                "altitude": 0,
                "mass": 10,
                "geoposition": {"lat": 5, "lng": 0},
                "orbit": {"inclination": 0},
            },
            "targetinclination": 30,
            "running": True,
            "lastest_status": "launching",
            "ascent_rendezvous_enabled": False,
            "ascent_orbit_complete": False,
            "ascent": {"liftoff_height_above_runway": 80, "rotate_height_above_runway": 200},
            "active_runway": runway,
            "dap": {"aerostr": {"turn_heading": 90}},
            "ascent_display_state": {},
            "flight_log_event": lambda name, detail: events.append((name, detail)),
            "flight_log_inclination_observe": lambda *args: calls.append(("inclination_observe", args)),
            "ascent_display_init": lambda: calls.append(("display_init",)),
            "assess_takeoff_runway": lambda active: (calls.append(("takeoff_estimate", active)) or estimate),
        })

        runtime.load_source(inclination_preflight_source(), "orbit-main-inclination-preflight")
        return runtime, calls, events, estimate

    def test_valid_guard_contains_takeoff_and_guidance_until_rendezvous(self):
        source = MAIN.read_text(encoding="utf-8-sig")
        guard_start = source.index('if inclination_command["valid"] {')
        guard_end = source.index("} // Valid inclination preflight and guidance.", guard_start)
        guarded = source[guard_start:guard_end]

        for marker in (
            'local takeoff_estimate is assess_takeoff_runway(active_runway)',
            "brakes on.",
            'until running = false{',
            'if step = "launch"{',
            'flight_log_event("ascent_inclination_result"',
            "rendezvous_same_body(ascent_rendezvous_target)",
        ):
            with self.subTest(marker=marker):
                self.assertIn(marker, guarded)

    def test_invalid_command_is_logged_and_stops_before_takeoff_preflight(self):
        invalid = {"valid": False, "mode": "invalid", "heading": -1,
                   "northbound": True, "latitude_error": 0}
        runtime, calls, events, _ = self.execute_branch(invalid)

        self.assertFalse(runtime.globals.get_value("running"))
        self.assertEqual(runtime.globals.get_value("lastest_status"), "Invalid inclination target")
        rejected = [event for event in events if event[0] == "ascent_inclination_rejected"]
        self.assertEqual(len(rejected), 1)
        self.assertIn("target_inclination=30", rejected[0][1])
        self.assertIn("latitude=5", rejected[0][1])
        self.assertEqual(calls, [])

    def test_valid_command_enters_logged_preflight(self):
        valid = {"valid": True, "mode": "direct", "heading": 90,
                 "northbound": True, "latitude_error": 0}
        runtime, calls, events, estimate = self.execute_branch(valid)

        call_names = [call[0] for call in calls]
        self.assertEqual(call_names, ["inclination_observe", "display_init", "takeoff_estimate"])
        self.assertTrue(runtime.globals.get_value("running"))
        self.assertEqual(runtime.globals.get_value("ascent_display_state")["takeoff_estimate"],
                         estimate)
        self.assertFalse(any(event[0] == "ascent_inclination_rejected" for event in events))


if __name__ == "__main__":
    unittest.main()
