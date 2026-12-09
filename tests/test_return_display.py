"""Behavioral contracts for the passive entry and runway return display."""

from pathlib import Path
import math
import re
import unittest

from tools.pos_sim.gui_tester import GuiWorkbench
from tools.pos_sim import kos_runtime as kos_runtime_module
from tools.pos_sim.kos_runtime import Runtime

ROOT = Path(__file__).resolve().parents[1]
RETURN_GUI = ROOT / "Script/Libraries/Poseidon_SSTO/return_gui.ks"
ENTRY_GUI = ROOT / "Script/Libraries/Poseidon_SSTO/gui.ks"
FLIGHT_LOG = ROOT / "Script/Libraries/Poseidon_SSTO/flight_log.ks"


def source_function(source, name):
    start = re.search(r"^function " + name + r"\s*\{", source, re.M).start()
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


LOGGER_FUNCTION = source_function(FLIGHT_LOG.read_text(encoding="utf-8-sig"),
                                  "flight_log_return_display")


class ReturnDisplayMathTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        return_source = RETURN_GUI.read_text(encoding="utf-8-sig")
        entry_source = ENTRY_GUI.read_text(encoding="utf-8-sig")
        cls.runtime = Runtime("\n".join((
            source_function(return_source, "return_stop_observe"),
            source_function(return_source, "return_final_needles"),
            source_function(entry_source, "reentry_vsit_display_points"),
        )))
        cls.runtime.globals["range"] = lambda first, last: list(range(int(first), int(last)))
        # The compact interpreter does not model this stock kOS trig builtin;
        # use the host's independent degree-valued atan2 implementation.
        cls.runtime.globals["arctan2"] = lambda y, x: math.degrees(math.atan2(y, x))

    def test_entry_sampler_keeps_sixteen_fixed_page_energy_slots(self):
        path = [
            {"energy": 1000 - index * 10, "range": 5000 - index * 50}
            for index in range(101)
        ]
        points = self.runtime.call("reentry_vsit_display_points", path, 0, 1000, 0, 6000, 1000)
        self.assertEqual(len(points), 16)
        self.assertEqual([point["energy"] for point in points],
                         [1000 - 1000 * index / 15 for index in range(16)])

    def test_entry_sampler_hides_invalid_or_unavailable_prediction(self):
        short_path = [{"energy": 1000, "range": 5000}]
        points = self.runtime.call("reentry_vsit_display_points", short_path, 0, 1000, 0, 6000, 1000)
        self.assertEqual(points, [])

    def needles(self, cross, along, actual_height, profile_height):
        return self.runtime.call(
            "return_final_needles", cross, along, math.hypot(cross, along),
            actual_height, profile_height,
        )

    def test_gl_and_gs_angular_sign_zero_and_independent_numeric_expectations(self):
        centered = self.needles(0, 1000, 100, 100)
        right_and_high = self.needles(-25, 1000, 110, 100)
        left_and_low = self.needles(25, 1000, 90, 100)
        # GL is atan2(-cross, along); GS is the aircraft elevation angle
        # minus the profile elevation angle, all in degrees.
        expected_gl = math.degrees(math.atan2(25, 1000))
        expected_gs = math.degrees(math.atan2(110, math.hypot(25, 1000))) - math.degrees(math.atan2(100, math.hypot(25, 1000)))
        self.assertTrue(centered["valid"])
        self.assertAlmostEqual(centered["gl_angle"], 0)
        self.assertAlmostEqual(centered["gs_angle"], 0)
        self.assertAlmostEqual(right_and_high["gl_angle"], expected_gl)
        self.assertGreater(right_and_high["gl_angle"], 0)
        self.assertGreater(right_and_high["gs_angle"], 0)
        self.assertLess(left_and_low["gl_angle"], 0)
        self.assertLess(left_and_low["gs_angle"], 0)
        self.assertAlmostEqual(right_and_high["gs_angle"], expected_gs)

    def test_needle_clamps_at_requested_angular_scales(self):
        positive = self.needles(-1000, 1000, 1000, 0)
        negative = self.needles(1000, 1000, 0, 1000)
        self.assertEqual((positive["gl_x"], positive["gs_y"]), (470, 55))
        self.assertEqual((negative["gl_x"], negative["gs_y"]), (170, 225))
        self.assertGreaterEqual(positive["gl_x"], 170)
        self.assertLessEqual(positive["gl_x"], 470)
        self.assertGreaterEqual(positive["gs_y"], 55)
        self.assertLessEqual(positive["gs_y"], 225)

    def test_same_lateral_angle_at_scaled_positions_has_same_needle_deflection(self):
        near = self.needles(-100, 1000, 100, 100)
        far = self.needles(-1000, 10000, 100, 100)
        self.assertAlmostEqual(near["gl_angle"], far["gl_angle"])
        self.assertAlmostEqual(near["gl_x"], far["gl_x"])

    def test_same_metre_errors_deflect_less_at_farther_range(self):
        near = self.needles(-100, 1000, 200, 100)
        far = self.needles(-100, 10000, 200, 100)
        self.assertGreater(abs(near["gl_angle"]), abs(far["gl_angle"]))
        self.assertGreater(abs(near["gs_angle"]), abs(far["gs_angle"]))

    def test_glideslope_uses_difference_of_profile_and_aircraft_angles(self):
        actual_height, profile_height, horizontal_range = 250, 100, 1000
        result = self.runtime.call("return_final_needles", 0, horizontal_range,
                                   horizontal_range, actual_height, profile_height)
        expected = math.degrees(math.atan2(actual_height, horizontal_range)) - math.degrees(math.atan2(profile_height, horizontal_range))
        wrong_error_slope = math.degrees(math.atan2(actual_height-profile_height, horizontal_range))
        self.assertAlmostEqual(result["gs_angle"], expected)
        self.assertGreater(abs(result["gs_angle"] - wrong_error_slope), 0.05)

    def test_glideslope_angles_are_invariant_to_runway_elevation_offset(self):
        # Raising the runway, aircraft, and profile by the same amount leaves
        # both above-runway heights and the angular deviation unchanged.
        baseline = self.needles(0, 5000, 1000, 700)["gs_angle"]
        elevated = self.needles(0, 5000, (1070-70), (770-70))["gs_angle"]
        self.assertAlmostEqual(baseline, elevated)

    def test_needles_are_centered_and_invalid_at_or_past_threshold(self):
        for along, distance in ((0, 0), (-1, 1)):
            with self.subTest(along=along):
                result = self.runtime.call("return_final_needles", 10, along, distance, 120, 100)
                self.assertFalse(result["valid"])
                self.assertEqual((result["gl_x"], result["gs_y"]), (320, 140))
        no_range = self.runtime.call("return_final_needles", 0, 10, 0, 120, 100)
        self.assertFalse(no_range["valid"])
        self.assertEqual((no_range["gl_x"], no_range["gs_y"]), (320, 140))

    def test_stop_estimate_requires_braking_trend_and_reports_measured_margin_basis(self):
        state = {"stop_sample_ut": -1, "stop_sample_speed": 0, "stop_deceleration": 0,
                 "stop_distance": 0, "stop_margin": 0, "stop_valid": False,
                 "stop_reason": "not_on_ground"}
        first = self.runtime.call("return_stop_observe", state, 10, 40, True, True)
        second = self.runtime.call("return_stop_observe", first, 12, 30, True, True)
        self.assertFalse(first["stop_valid"])
        self.assertTrue(second["stop_valid"])
        self.assertAlmostEqual(second["stop_deceleration"], 5)
        self.assertAlmostEqual(second["stop_distance"], 90)

    def test_stop_observer_invalidates_on_brake_release_bounce_or_weak_deceleration(self):
        state = {"stop_sample_ut": 10, "stop_sample_speed": 40, "stop_deceleration": 5,
                 "stop_distance": 90, "stop_margin": 10, "stop_valid": True,
                 "stop_reason": "measured_deceleration"}
        released = self.runtime.call("return_stop_observe", state, 12, 30, True, False)
        bounced = self.runtime.call("return_stop_observe", state, 12, 30, False, True)
        weak = self.runtime.call("return_stop_observe", state, 12, 42, True, True)
        self.assertFalse(released["stop_valid"])
        self.assertEqual(released["stop_sample_ut"], -1)
        self.assertEqual(released["stop_reason"], "not_braking")
        self.assertFalse(bounced["stop_valid"])
        self.assertEqual(bounced["stop_reason"], "not_on_ground")
        self.assertFalse(weak["stop_valid"])
        self.assertEqual(weak["stop_reason"], "accelerating")

    def test_stop_observer_does_not_mutate_plain_dict_and_resets_after_clock_rewind_or_gap(self):
        state = {"stop_sample_ut": 10, "stop_sample_speed": 40, "stop_deceleration": 5,
                 "stop_distance": 90, "stop_margin": 10, "stop_valid": True,
                 "stop_reason": "measured_deceleration"}
        original = state.copy()
        rewound = self.runtime.call("return_stop_observe", state, 9, 35, True, True)
        self.assertEqual(state, original)
        self.assertFalse(rewound["stop_valid"])
        self.assertEqual(rewound["stop_sample_ut"], 9)
        self.assertEqual(rewound["stop_deceleration"], 0)

        stale = self.runtime.call("return_stop_observe", state, 13, 35, True, True)
        self.assertFalse(stale["stop_valid"])
        self.assertEqual(stale["stop_sample_ut"], 13)
        self.assertEqual(stale["stop_deceleration"], 0)


class ReturnDisplayLoggerTest(unittest.TestCase):
    def make_logger(self, level, seconds=0):
        runtime = Runtime(LOGGER_FUNCTION)
        runtime.globals.update({
            "pos_log_level": level,
            "pos_log_return_key": "",
            "pos_log_return_next_sample": -1,
            "time": {"seconds": seconds},
            "ship": {"groundspeed": 30, "status": "LANDED"},
            "brakes": True,
        })
        events = []
        runtime.globals["flight_log_event"] = lambda name, detail: events.append((name, detail))
        return runtime, events

    @staticmethod
    def observe(runtime, snapshot):
        # The compact interpreter leaves kOS's implicit string conversion to
        # tests that need to join numbers into event details.
        old_add = kos_runtime_module.OPS["+"]
        kos_runtime_module.OPS["+"] = lambda left, right: (
            str(left) + str(right)
            if isinstance(left, str) or isinstance(right, str)
            else old_add(left, right)
        )
        try:
            runtime.call("flight_log_return_display", snapshot)
        finally:
            kos_runtime_module.OPS["+"] = old_add

    def test_low_level_records_transitions_only_and_disabled_level_needs_no_inputs(self):
        runtime, events = self.make_logger(0)
        runtime.globals.pop("time")
        runtime.globals.pop("ship")
        runtime.globals.pop("brakes")
        self.observe(runtime, {})
        self.assertEqual(events, [])

        runtime, events = self.make_logger(1)
        snapshot = {"mode": "ROLLOUT", "guidance_state": "ROLLOUT", "stop_valid": False,
                    "stop_reason": "collecting_deceleration", "cross_track": 2,
                    "glideslope_error": 0, "stop_deceleration": 0, "stop_distance": 0,
                    "stop_margin": 0, "runway_remaining": 900}
        self.observe(runtime, snapshot)
        self.observe(runtime, snapshot)
        self.assertEqual([name for name, _ in events], ["return_display_state"])
        snapshot["stop_reason"] = "measured_deceleration"
        snapshot["stop_valid"] = True
        self.observe(runtime, snapshot)
        self.assertEqual([name for name, _ in events], ["return_display_state", "return_display_state"])

    def test_low_level_records_negative_stop_margin_crossing_once_per_side(self):
        runtime, events = self.make_logger(1)
        snapshot = {"mode": "ROLLOUT", "guidance_state": "ROLLOUT", "stop_valid": True,
                    "stop_reason": "measured_deceleration", "cross_track": 0,
                    "glideslope_error": 0, "stop_deceleration": 2, "stop_distance": 200,
                    "stop_margin": 25, "runway_remaining": 225}

        self.observe(runtime, snapshot)
        snapshot["stop_margin"] = -1
        self.observe(runtime, snapshot)
        snapshot["stop_margin"] = -10
        self.observe(runtime, snapshot)
        self.assertEqual([name for name, _ in events], [
            "return_display_state", "return_display_state",
        ])
        self.assertIn("stop_margin=25", events[0][1])
        self.assertIn("stop_margin=-1", events[1][1])

        # An invalid estimate cannot assert an overrun just because its stale
        # numerical margin remains negative. Its own validity transition is
        # still logged once, with subsequent unchanged invalid state suppressed.
        snapshot["stop_valid"] = False
        snapshot["stop_reason"] = "not_braking"
        self.observe(runtime, snapshot)
        self.observe(runtime, snapshot)
        self.assertEqual([name for name, _ in events], [
            "return_display_state", "return_display_state", "return_display_state",
        ])

    def test_medium_and_high_rollout_samples_obey_one_and_two_hertz(self):
        snapshot = {"mode": "ROLLOUT", "guidance_state": "ROLLOUT", "stop_valid": True,
                    "stop_reason": "measured_deceleration", "cross_track": 2,
                    "glideslope_error": 0, "stop_deceleration": 2, "stop_distance": 225,
                    "stop_margin": 675, "runway_remaining": 900}
        for level, period in ((2, 1.0), (3, 0.5)):
            with self.subTest(level=level):
                runtime, events = self.make_logger(level)
                self.observe(runtime, snapshot)
                self.assertEqual(sum(name == "landing_rollout_estimate" for name, _ in events), 1)
                runtime.globals["time"]["seconds"] = period - 0.001
                self.observe(runtime, snapshot)
                self.assertEqual(sum(name == "landing_rollout_estimate" for name, _ in events), 1)
                runtime.globals["time"]["seconds"] = period
                self.observe(runtime, snapshot)
                self.assertEqual(sum(name == "landing_rollout_estimate" for name, _ in events), 2)


class ReturnDisplayHandoffTest(unittest.TestCase):
    @staticmethod
    def set_runway_distance(workbench, distance_m, *, base_distance_m=None):
        """Place the aircraft/base fix at explicit distances from the runway threshold."""
        runtime = workbench.runtime.globals
        host = workbench.host
        latitude, runway_longitude = -0.05, -74.70
        radius = host.body.radius

        def point_at(distance):
            longitude = runway_longitude + math.degrees(
                distance / (radius * math.cos(math.radians(latitude)))
            )
            return host.latlng(latitude, longitude)

        aircraft_point = point_at(distance_m)
        from tools.pos_sim.math3d import Vec
        lat_r, lon_r = math.radians(aircraft_point.lat), math.radians(aircraft_point.lng)
        position_radius = radius + float(workbench.values["alt"])
        host.state.position = Vec(
            position_radius * math.cos(lat_r) * math.cos(lon_r),
            position_radius * math.cos(lat_r) * math.sin(lon_r),
            position_radius * math.sin(lat_r),
        )
        if base_distance_m is not None:
            runtime.get_value("terminal_route")["base_fix"] = point_at(base_distance_m)

    @classmethod
    def update_display(cls, workbench, *, mode="L/SIT 1", alt=1000):
        runtime = workbench.runtime.globals
        runtime.get_value("update_reentry_gui")({
            "mode": mode, "alt": alt, "spd": 120, "range_remaining": 0,
            "aoa": 0, "roll": 0,
        })
        return runtime.get_value("reentry_display_active_mode")

    def test_final_render_keeps_metre_readouts_and_adds_degree_needles(self):
        workbench = GuiWorkbench()
        workbench.select("lsit", {"phase": "final", "craft_along": 10000,
                                   "craft_cross": 0, "target_along": 80000,
                                   "target_cross": 0})
        runtime = workbench.runtime.globals
        runtime.get_value("return_display_state")["next_update"] = -1
        self.assertEqual(self.update_display(workbench, alt=1000), "FINAL")

        state = runtime.get_value("return_display_state")
        rows = runtime.get_value("return_rows")
        detail = runtime.get_value("return_detail").text
        self.assertTrue(state["angular_valid"])
        self.assertAlmostEqual(state["gl_angle"], 0, delta=0.02)
        # Fixture profile is 5% of range in ASL; at 10 km it is 500 m ASL.
        expected_gs = math.degrees(math.atan2(1000-70, 10000)) - math.degrees(math.atan2(500-70, 10000))
        self.assertAlmostEqual(state["gs_angle"], expected_gs, delta=0.03)
        self.assertIn("GL 0.1 m RIGHT", detail)
        self.assertIn("GS 500 m HIGH", detail)
        self.assertIn("GL 0 deg / GS 2.85 deg", detail)
        self.assertIn("m RIGHT", rows["GL / centerline"]["now"].text)
        self.assertEqual(rows["GL / centerline"]["goal"].text, "0 m")
        self.assertIn("m HIGH", rows["GS / glideslope"]["now"].text)
        self.assertTrue(runtime.get_value("return_gl_needle").visible)
        self.assertTrue(runtime.get_value("return_gs_needle").visible)

    def test_final_render_hides_needles_at_threshold_but_retains_metre_values(self):
        workbench = GuiWorkbench()
        workbench.select("lsit", {"phase": "final", "craft_along": -10,
                                   "craft_cross": 20, "target_along": 80000,
                                   "target_cross": 0})
        runtime = workbench.runtime.globals
        runtime.get_value("return_display_state")["next_update"] = -1
        self.assertEqual(self.update_display(workbench, alt=1000), "FINAL")
        state = runtime.get_value("return_display_state")
        detail = runtime.get_value("return_detail").text
        rows = runtime.get_value("return_rows")
        self.assertFalse(state["angular_valid"])
        self.assertFalse(runtime.get_value("return_gl_needle").visible)
        self.assertFalse(runtime.get_value("return_gs_needle").visible)
        self.assertIn("Threshold passed", runtime.get_value("return_legend").text)
        self.assertIn("GL ", detail)
        self.assertIn("m", rows["GL / centerline"]["now"].text)
        self.assertIn("m", rows["GS / glideslope"]["now"].text)

    def test_final_phase_gates_on_live_custom_base_distance(self):
        # The live base fix is 35 km from the threshold, deliberately not the
        # legacy 14 km assumption. Final remains TEAM-side beyond that range.
        workbench = GuiWorkbench()
        workbench.select("lsit", {"phase": "final"})
        self.set_runway_distance(workbench, 40000, base_distance_m=35000)
        self.assertEqual(self.update_display(workbench), "L/SIT 1")

        self.set_runway_distance(workbench, 35000)
        self.assertEqual(self.update_display(workbench), "FINAL")

        self.set_runway_distance(workbench, 20000)
        self.assertEqual(self.update_display(workbench), "FINAL")

    def test_phase_transition_bypasses_two_hz_throttle_at_same_ut(self):
        workbench = GuiWorkbench()
        workbench.select("lsit", {"phase": "final"})
        runtime = workbench.runtime.globals
        self.set_runway_distance(workbench, 20000, base_distance_m=35000)
        # Initial fixture update already set next_update to UT + 0.5. Move
        # outside the gate at the same UT and require the mode transition now.
        self.assertEqual(self.update_display(workbench), "FINAL")
        self.set_runway_distance(workbench, 40000)
        self.assertEqual(self.update_display(workbench), "L/SIT 1")
        self.assertEqual(runtime.get_value("return_display_state")["next_update"], 0.5)

    def test_landing_stage_obeys_base_gate_until_ground_contact(self):
        workbench = GuiWorkbench()
        workbench.select("lsit", {"phase": "final"})
        runtime = workbench.runtime.globals
        runtime["step"] = "landing"
        self.set_runway_distance(workbench, 40000, base_distance_m=35000)
        self.assertEqual(self.update_display(workbench), "L/SIT 1")

        self.set_runway_distance(workbench, 30000)
        self.assertEqual(self.update_display(workbench), "FINAL")

        runtime["landing_ground_contact_seen"] = True
        self.assertEqual(self.update_display(workbench), "ROLLOUT")

    def test_go_around_phase_keeps_team_display(self):
        workbench = GuiWorkbench()
        workbench.select("lsit", {"phase": "final"})
        runtime = workbench.runtime.globals
        runtime["terminal_route"]["phase"] = "go_around"
        self.set_runway_distance(workbench, 1000, base_distance_m=35000)
        self.assertEqual(self.update_display(workbench), "L/SIT 1")

    def test_entry_distinguishes_valid_held_and_basic_fallback_states(self):
        workbench = GuiWorkbench()
        workbench.select("reentry", {"mode": "TRAJ 2 V/SIT"})
        runtime = workbench.runtime.globals
        update = runtime.get_value("update_reentry_gui")
        runtime["entry_traj"] = {"converged": True}
        runtime["basice_reentry_guidance"] = False
        runtime["entry_predictive_frozen"] = False
        runtime["entry_predictive_valid"] = True
        runtime["entry_predictive_next_update"] = 8
        runtime["entry_predictive_lower_bank"] = -25
        runtime["entry_predictive_upper_bank"] = 31
        runtime["entry_predictive_lower_range_error"] = 2500
        runtime["entry_predictive_upper_range_error"] = -4300
        runtime.get_value("return_display_state")["next_update"] = -1
        update({"mode": "TRAJ 2 V/SIT", "alt": 50000, "spd": 2200,
                "range_remaining": 500000, "aoa": 20, "roll": 0,
                "prediction_path": [], "prediction_path_valid": False})
        self.assertEqual(runtime.get_value("return_state_label").text, "CONVERGED / PREDICTIVE")
        self.assertIn("LOWER BANK -25 deg", runtime.get_value("return_lower").text)
        self.assertIn("+2.5 km", runtime.get_value("return_lower").text)
        self.assertIn("UPPER BANK 31 deg", runtime.get_value("return_upper").text)
        self.assertIn("-4.3 km", runtime.get_value("return_upper").text)

        runtime["entry_predictive_frozen"] = True
        runtime["entry_predictive_valid"] = False
        runtime.get_value("return_display_state")["next_update"] = -1
        update({"mode": "TRAJ 2 V/SIT", "alt": 50000, "spd": 2200,
                "range_remaining": 500000, "aoa": 20, "roll": 0,
                "prediction_path": [], "prediction_path_valid": False})
        self.assertEqual(runtime.get_value("return_state_label").text, "PREDICTIVE / BANK HELD")
        self.assertIn("frozen", runtime.get_value("return_detail").text)

        runtime["basice_reentry_guidance"] = True
        runtime.get_value("return_display_state")["next_update"] = -1
        update({"mode": "TRAJ 2 V/SIT", "alt": 50000, "spd": 2200,
                "range_remaining": 500000, "aoa": 20, "roll": 0,
                "prediction_path": [], "prediction_path_valid": False})
        self.assertEqual(runtime.get_value("return_state_label").text, "BASIC FALLBACK")
        self.assertIn("unavailable", runtime.get_value("return_detail").text)

    def test_final_to_rollout_handoff_keeps_rollout_after_contact_and_bounce_invalidates_estimate(self):
        workbench = GuiWorkbench()
        workbench.select("lsit", {"phase": "final"})
        runtime = workbench.runtime.globals
        self.assertEqual(runtime.get_value("reentry_display_active_mode"), "FINAL")

        runtime["landing_ground_contact_seen"] = True
        runtime["step"] = "landing"
        runtime["terminal_route"]["phase"] = "final"
        runtime.get_value("return_display_state")["next_update"] = -1
        runtime.get_value("update_reentry_gui")({"mode": "FINAL", "alt": 10, "spd": 35,
                                                  "range_remaining": 0, "aoa": 0, "roll": 0})
        self.assertEqual(runtime.get_value("reentry_display_active_mode"), "ROLLOUT")
        self.assertTrue(runtime.get_value("return_rows")["Est. stop distance"]["box"].visible)

        observer = runtime.get_value("return_stop_observe")
        state = runtime.get_value("return_display_state")
        state["stop_sample_ut"] = 10
        state["stop_sample_speed"] = 40
        state["stop_deceleration"] = 5
        bounced = observer(state, 12, 30, False, True)
        self.assertFalse(bounced["stop_valid"])


if __name__ == "__main__":
    unittest.main()
