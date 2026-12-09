"""Real-KerboScript tests for the aerodynamic preflare profile."""

import math
from pathlib import Path
import re
import unittest

from tools.pos_sim.kos_runtime import Runtime


ROOT = Path(__file__).resolve().parents[1]
AEROSTR = ROOT / "Script/Libraries/lib_aerostr.ks"
CRAFT = ROOT / "Script/Libraries/Poseidon_SSTO/craft_Poseidon_SSTO.ks"
TERMINAL_ROUTE = ROOT / "Script/Libraries/Poseidon_SSTO/terminal_route.ks"
REENTRY = ROOT / "Script/Poseidon_SSTO/Poseidon_SSTO_Reentry.ks"
LOGGER = ROOT / "Script/Libraries/Poseidon_SSTO/flight_log.ks"
CONTROL = ROOT / "Script/Libraries/Poseidon_SSTO/control.ks"


def glideslope_source():
    source = AEROSTR.read_text(encoding="utf-8-sig")
    start = source.index("function calculate_glideslope_profile")
    end = source.index("function calculate_vertical_glideslope_distance")
    return source[start:end]


def terminal_function_source(name):
    source = TERMINAL_ROUTE.read_text(encoding="utf-8-sig")
    start = re.search(r"^function " + re.escape(name) + r"\s*\{", source, re.M).start()
    next_function = re.search(r"^function ", source[start + 1 :], re.M)
    return source[start : start + 1 + next_function.start()] if next_function else source[start:]


class GlideslopeProfileTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.kos = Runtime(glideslope_source())
        cls.gs = {
            "angle1": 0.268,
            "angle2": math.tan(math.radians(3)),
            "target1": 450,
            "preflare_start": 1500,
            "preflare_end": 400,
            "shallow_aimpoint": 875,
        }

    def profile(self, distance):
        return self.kos.call("calculate_glideslope_profile", distance, 0, self.gs)

    def test_profile_has_steep_preflare_and_three_degree_regions(self):
        self.assertEqual(self.profile(1800)["region"], "steep")
        self.assertEqual(self.profile(1000)["region"], "preflare")
        self.assertEqual(self.profile(300)["region"], "shallow")
        self.assertAlmostEqual(self.profile(1800)["gradient"], 0.268)
        self.assertAlmostEqual(self.profile(300)["gradient"], math.tan(math.radians(3)))

    def test_profile_is_continuous_in_altitude_and_gradient(self):
        for boundary in (400, 1500):
            below = self.profile(boundary - 0.001)
            above = self.profile(boundary + 0.001)
            self.assertLess(abs(above["altitude"] - below["altitude"]), 0.001)
            self.assertLess(abs(above["gradient"] - below["gradient"]), 1e-6)

    def test_preflare_reduces_slope_monotonically_toward_runway(self):
        samples = [self.profile(distance) for distance in range(400, 1501, 10)]
        altitudes = [sample["altitude"] for sample in samples]
        gradients = [sample["gradient"] for sample in samples]
        self.assertTrue(all(a < b for a, b in zip(altitudes, altitudes[1:])))
        self.assertTrue(all(a <= b + 1e-10 for a, b in zip(gradients, gradients[1:])))
        self.assertGreaterEqual(min(gradients), self.gs["angle2"] - 1e-10)
        self.assertLessEqual(max(gradients), self.gs["angle1"] + 1e-10)

    def test_shallow_glide_leaves_room_for_height_based_flare(self):
        self.assertAlmostEqual(self.profile(400)["altitude"], 1275 * self.gs["angle2"])
        self.assertAlmostEqual(self.profile(0)["altitude"], 875 * self.gs["angle2"])
        flare_distance = 35 / self.gs["angle2"] - self.gs["shallow_aimpoint"]
        self.assertLess(flare_distance, 0)
        self.assertGreater(flare_distance, -250)

    def test_distance_inverse_round_trips_every_profile_region(self):
        for distance in (-100, 0, 200, 400, 700, 1000, 1500, 2200):
            with self.subTest(distance=distance):
                altitude = self.kos.call("calculate_glideslope_alt", distance, 0, self.gs)
                restored = self.kos.call("calculate_distance_from_alt", altitude, 0, self.gs)
                self.assertAlmostEqual(restored, distance, delta=0.01)

    def test_pitch_feedforward_unwinds_steep_trim_without_integrator_lag(self):
        steady = self.kos.call(
            "calculate_glideslope_pitch_command",
            -37, -37, 142, 7, 0.8, -20, 25,
        )
        self.assertAlmostEqual(steady["command"], -8.1, delta=0.2)
        self.assertFalse(steady["saturated"])

        # Representative flight-231 state near 700 m: the former integral
        # controller commanded only +5 degrees here and could not arrest the
        # -32.6 m/s sink before terrain impact.
        preflare = self.kos.call(
            "calculate_glideslope_pitch_command",
            -14.4, -32.6, 142, 7, 0.8, -20, 25,
        )
        self.assertGreater(preflare["command"], 15)
        self.assertFalse(preflare["saturated"])

        late = self.kos.call(
            "calculate_glideslope_pitch_command",
            -6.6, -31.1, 142, 7, 0.8, -20, 25,
        )
        self.assertGreater(late["command"], 23)

    def test_below_profile_preflare_blends_to_gpws_pitch_without_affecting_steep_glide(self):
        steep = self.kos.call(
            "calculate_preflare_pullup_command",
            "steep", 30, -8, 5, 15, 20,
        )
        self.assertEqual(steep["command"], -8)
        self.assertFalse(steep["active"])

        anticipatory = self.kos.call(
            "calculate_preflare_pullup_command",
            "steep", 0, -8, 5, 15, 20, 0.5,
        )
        self.assertEqual(anticipatory["command"], 10)
        self.assertEqual(anticipatory["fraction"], 0.5)
        self.assertTrue(anticipatory["active"])

        entering = self.kos.call(
            "calculate_preflare_pullup_command",
            "preflare", 10, 5, 5, 15, 20,
        )
        self.assertAlmostEqual(entering["fraction"], 0.5)
        self.assertEqual(entering["command"], 10)
        self.assertTrue(entering["active"])

        # Flight 232 was 18 m below profile near 690 m.  Normal guidance
        # asked for 13 degrees, while GPWS later held 20 degrees with engines.
        # Terminal guidance must now reach that attitude first, at idle power.
        full_pullup = self.kos.call(
            "calculate_preflare_pullup_command",
            "preflare", 18, 13, 5, 15, 20,
        )
        self.assertEqual(full_pullup["command"], 20)
        self.assertEqual(full_pullup["fraction"], 1)
        self.assertTrue(full_pullup["active"])

    def test_high_energy_final_uses_flight_253_altitude_to_go(self):
        runtime = Runtime(terminal_function_source("calculate_high_energy_final_command"))
        config = {
            "aim_distance": 1500,
            "minimum_time_to_aim": 1,
        }
        command = runtime.call(
            "calculate_high_energy_final_command",
            24970, 108220, 1290, 281.4, config,
        )
        self.assertAlmostEqual(command["desired_vertical_speed"], -298.4, delta=1)
        self.assertAlmostEqual(command["time_to_aim"], 82.73, delta=0.1)

    def test_high_energy_final_does_not_apply_the_normal_sink_rate_limit(self):
        runtime = Runtime(terminal_function_source("calculate_high_energy_final_command"))
        config = {
            "aim_distance": 1500,
            "minimum_time_to_aim": 1,
        }
        command = runtime.call(
            "calculate_high_energy_final_command",
            25000, 30000, 500, 281.4, config,
        )
        self.assertAlmostEqual(command["desired_vertical_speed"], -433.66, delta=0.1)
        self.assertLess(command["desired_vertical_speed"], -45)

    def test_closed_loop_guidance_handoff_and_logging_contract(self):
        terminal = TERMINAL_ROUTE.read_text(encoding="utf-8-sig")
        craft = CRAFT.read_text(encoding="utf-8-sig")
        reentry = REENTRY.read_text(encoding="utf-8-sig")
        logger = LOGGER.read_text(encoding="utf-8-sig")
        control = CONTROL.read_text(encoding="utf-8-sig")
        self.assertIn('function terminal_final_profile_command', terminal)
        self.assertIn('local profile_error is profile["altitude"]-measured_altitude_asl', terminal)
        self.assertIn('local altitude_correction is profile_error/max(1,config_TR["final_profile_correction_time"])', terminal)
        self.assertIn('set desired_vertical_speed to profile_command["desired_vs"]', terminal)
        self.assertIn("calculate_glideslope_pitch_command(", terminal)
        self.assertIn("calculate_preflare_pullup_command(", terminal)
        self.assertIn("calculate_high_energy_final_command(", terminal)
        self.assertIn('set route["high_energy_pitch_pid"] to pidloop(', terminal)
        self.assertIn('set route["high_energy_pitch_pid"]:setpoint to desired_vertical_speed.', terminal)
        self.assertIn(':update(time:seconds,ship:verticalspeed)', terminal)
        self.assertIn('set dap["aerostr"]["distance_pitch"] to pitch_bias.', terminal)
        self.assertIn('set dap["aoa"]["base_pitch"] to pitch_bias.', terminal)
        self.assertNotIn('local aerostr_final is route["phase"] = "final" and not route["high_energy_final_active"]', terminal)
        self.assertIn('"minimum_pitch",-30', craft)
        self.assertIn('"maximum_pitch",25', craft)
        self.assertIn('flight_log_event("terminal_high_energy_final"', terminal)
        self.assertNotIn("final_pitch_bias_pid", terminal)
        self.assertIn('route["profile_region"] = "shallow"', terminal)
        self.assertIn('flight_log_event("terminal_profile_region"', terminal)
        self.assertIn('flight_log_event("landing_handoff"', reentry)
        self.assertIn('flight_log_event("landing_commit_rejected"', reentry)
        self.assertIn('flight_log_event("landing_gate_ready"', terminal)
        self.assertIn('flight_log_event("terminal_preflare_pullup"', terminal)
        self.assertIn('flight_log_event("landing_flare_start"', reentry)
        self.assertIn('flight_log_event("landing_steering_handoff"', control)
        self.assertIn('set envelope["restore_steering"] to landing_restore_steering.', control)
        self.assertNotIn('step = "landing" {\n        set envelope["state"] to "normal"', control)
        self.assertIn('"final_inhibit_preflare_min_glideslope_error",-40', craft)
        self.assertIn('terminal_route_debug["preflare_pullup_active"]', control)
        self.assertIn('return "terminal_preflare_pullup"', control)
        self.assertIn("terminal_profile_feedforward_vs", logger)
        self.assertIn("landing_flare_fraction", logger)
        self.assertIn("global POS_LOG_SCHEMA_VERSION is 39.", logger)
        self.assertIn("terminal_preflare_pitch_floor_fraction", logger)
        self.assertIn("terminal_high_energy_final_active", logger)
        self.assertIn("terminal_high_energy_pitch_command", logger)
        self.assertIn("terminal_high_energy_pid_output", logger)
        self.assertIn("terminal_profile_pitch_feedforward", logger)
        self.assertIn("terminal_pitch_saturated", logger)
        self.assertIn("terminal_preflare_pullup_active", logger)
        self.assertIn("terminal_preflare_pullup_fraction", logger)
        self.assertIn("terminal_preflare_arrest_distance", logger)
        self.assertIn("terminal_descent_arrest_margin", logger)
        self.assertIn("terminal_propulsion_mode", logger)
        self.assertIn('"final_preflare_pullup_pitch",20', craft)
        self.assertIn('"minimum_along_track",-250,"stable_time",0.75', craft)

        header = re.search(
            r'function flight_log_write_headers.*?log "([^"]+)" \+ flight_log_vacuum_ascent_header\(\)',
            logger,
            re.S,
        ).group(1)
        vacuum_header_expression = re.search(
            r'function flight_log_vacuum_ascent_header \{\s*return (.*?)\.\s*\}',
            logger,
            re.S,
        ).group(1)
        vacuum_header = "".join(re.findall(r'"([^"]*)"', vacuum_header_expression)).lstrip(",")
        sample_line = next(
            line for line in logger.splitlines()
            if line.strip().startswith("log POS_LOG_SCHEMA_VERSION +") and "POS_LOG_SAMPLE_INDEX" in line
        )
        sample_before_pdi = sample_line.split("+ flight_log_pdi_columns()", 1)[0]
        self.assertEqual(
            len(header.split(",")) + len(vacuum_header.split(",")),
            sample_before_pdi.count('+ "," +') + 1,
        )


if __name__ == "__main__":
    unittest.main()
