"""Regression coverage for the low-altitude TEAM handoff freeze."""

from pathlib import Path
import unittest

from tools.pos_sim.gui_tester import GuiWorkbench


ROOT = Path(__file__).resolve().parents[1]
ENTRY_SOURCE = (ROOT / "Script/Libraries/Poseidon_SSTO/entry_guid.ks").read_text()
CRAFT_SOURCE = (ROOT / "Script/Libraries/Poseidon_SSTO/craft_Poseidon_SSTO.ks").read_text()
LOGGER_SOURCE = (ROOT / "Script/Libraries/Poseidon_SSTO/flight_log.ks").read_text()


def source_function(source, name):
    """Extract one real kOS function, including compact ``name{`` syntax."""
    start = source.index("function " + name)
    brace = source.index("{", start)
    depth = 1
    index = brace + 1
    while depth:
        if source[index] == "{":
            depth += 1
        elif source[index] == "}":
            depth -= 1
        index += 1
    return source[start:index]


class EntryBasicFreezeTest(unittest.TestCase):
    def setUp(self):
        self.runtime = GuiWorkbench().runtime
        self.runtime.load_source(LOGGER_SOURCE, "real-flight-logger")
        self.runtime.load_source(
            "\n".join(
                source_function(source, name)
                for source, name in (
                    (ENTRY_SOURCE, "reentry_basic_update"),
                    (CRAFT_SOURCE, "basic_entry_bank_magnitude"),
                    (CRAFT_SOURCE, "normalized_heading_error"),
                    (CRAFT_SOURCE, "goto_target"),
                )
            ),
            "real-entry-basic-update",
        )

        self.clock = {"seconds": 90.0}
        self.events = []
        self.goto_calls = []
        self.predictor_calls = []
        self.ega_aoa_calls = []
        self.target = {"lat": 1.0, "lng": 2.0}
        self.interface = {"target_altitude": 25035.0, "target_latlng": self.target}
        self.ship = {
            "altitude": 785.0,
            "airspeed": 386.0,
            "geoposition": {"lat": 0.0, "lng": 0.0},
        }
        self.dap = {"aoa": {"target_aoa": 15.0, "target_bank": -22.0}}
        self.aoa_command = self.dap["aoa"]["target_aoa"]
        self.bank_command = self.dap["aoa"]["target_bank"]
        self.aves = {
            "EntryHandoff": {"maximum_airspeed": 1500.0},
            "EGAOA": self.ega_aoa,
            "EG_rev°": 5.0,
        }
        g = self.runtime.globals
        g.update(
            {
                "ship": self.ship,
                "team_interface": self.interface,
                "reentry_target": self.target,
                "runway_altitude": 70.0,
                "aves": self.aves,
                "dap": self.dap,
                "time": self.clock,
                "step": "TEAM",
                "entry_basic_next_update": 0.0,
                "entry_turnside": "right",
                "location": "KSC",
                "runway_nr": "09",
                "pos_log_level": 1,
                "pos_log_entry_basic_ut": -1.0,
                "flight_log_event": lambda *args: self.events.append(args),
                "current_simstate": lambda: {"simstate": True},
                "calcdistance": self.distance,
                "calc_percentage": lambda value, total: value * 100.0 / total,
                "heading_to_target": lambda _target: 90.0,
                "compass_for_prograde": lambda: 90.0,
                "sim_with_bank": self.predict,
            }
        )
        self.runtime.host.brakes = True
        self.real_goto_target = g.get_value("goto_target")
        g["goto_target"] = self.goto_target_spy

    def ega_aoa(self, altitude):
        self.ega_aoa_calls.append(altitude)
        return 12.75

    def distance(self, _start, _finish):
        # A zero range-control error keeps the real goto_target path simple.
        return 100.0

    def predict(self, *args):
        self.predictor_calls.append(args)
        # Model the elapsed synchronous prediction time so the recovery event
        # proves that completion duration is measured around goto_target.
        self.clock["seconds"] += 1.25
        return {"final_state": {"latlong": {"lat": 0.0, "lng": 0.0}}}

    def goto_target_spy(self):
        self.goto_calls.append(self.clock["seconds"])
        self.real_goto_target()

    def update(self):
        self.runtime.globals.get_value("reentry_basic_update")()

    def event_phases(self):
        return [detail.split("|", 1)[0].split("=", 1)[1]
                for _name, detail in self.events]

    def test_below_interface_low_speed_preserves_team_commands_and_skips_predictors(self):
        self.update()

        self.assertEqual(self.goto_calls, [])
        self.assertEqual(self.predictor_calls, [])
        self.assertEqual(self.dap["aoa"]["target_aoa"], self.aoa_command)
        self.assertEqual(self.dap["aoa"]["target_bank"], self.bank_command)
        self.assertTrue(self.runtime.host.brakes)
        self.assertEqual(self.event_phases(), ["below_interface_hold"])
        self.assertEqual(self.runtime.globals.get_value("pos_log_entry_basic_ut"), 90.0)
        self.assertEqual(self.runtime.globals.get_value("entry_basic_next_update"), 95.0)

    def test_below_interface_high_speed_holds_level_with_entry_aoa_without_prediction(self):
        self.ship["airspeed"] = 1500.1

        self.update()

        self.assertEqual(self.goto_calls, [])
        self.assertEqual(self.predictor_calls, [])
        self.assertEqual(self.ega_aoa_calls, [785.0])
        self.assertEqual(self.dap["aoa"]["target_aoa"], 12.75)
        self.assertEqual(self.dap["aoa"]["target_bank"], 0.0)
        self.assertFalse(self.runtime.host.brakes)
        self.assertEqual(self.event_phases(), ["below_interface_hold"])
        self.assertEqual(self.runtime.globals.get_value("pos_log_entry_basic_ut"), 90.0)

    def test_above_interface_still_runs_real_goto_target_and_logs_elapsed_update(self):
        self.ship.update(altitude=26000.0, airspeed=1400.0)

        self.update()

        self.assertEqual(self.goto_calls, [90.0])
        self.assertEqual(len(self.predictor_calls), 1)
        self.assertEqual(self.predictor_calls[0][1:4], (0, 25035.0, self.target))
        self.assertEqual(self.event_phases(), ["basic_start", "basic_update"])
        self.assertIn("duration=0", self.events[0][1])
        self.assertIn("duration=1.25", self.events[1][1])
        self.assertFalse(self.runtime.host.brakes)
        self.assertEqual(self.runtime.globals.get_value("pos_log_entry_basic_ut"), 91.25)
        self.assertEqual(self.runtime.globals.get_value("entry_basic_next_update"), 96.25)


if __name__ == "__main__":
    unittest.main()
