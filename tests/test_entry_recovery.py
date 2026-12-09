"""Execute the live kOS entry helpers around heading wrap and setup gates."""

import unittest
from pathlib import Path

from tools.pos_sim.gui_tester import GuiWorkbench
from tools.pos_sim.kos_runtime import OpcodeScheduler, Runtime


class EntryRecoveryTest(unittest.TestCase):
    def aerobrake_runtime(self):
        workbench = GuiWorkbench()
        workbench.select("aerobrake")
        self.assertEqual(workbench.error, "")
        self.assertTrue(workbench.runtime.globals.get_value("dap")["setup_done"])
        return workbench.runtime

    def test_aerostr_heading_limit_crosses_north_by_shortest_turn(self):
        runtime = self.aerobrake_runtime()
        runtime.globals["compass_for_prograde"] = lambda: 359
        runtime.globals["roll_for"] = lambda: 0
        aerostr = runtime.globals.get_value("dap")["aerostr"]
        aerostr["aerostr_heading"] = 1
        aerostr["aerostr_roll"] = 0
        aerostr["aerostr_pitch"] = 0

        runtime.globals.get_value("checksrt_inputs")(0, 1, 0)

        self.assertEqual(aerostr["aerostr_heading"], 1)

    def test_basic_entry_banks_toward_target_across_north(self):
        runtime = self.aerobrake_runtime()
        runtime.globals["reentry_target"] = "target"
        runtime.globals["entry_turnside"] = "left"
        runtime.globals["current_simstate"] = lambda: {}
        runtime.globals["sim_with_bank"] = lambda *_args: {
            "final_state": {"latlong": "impact"}
        }
        runtime.globals["calcdistance"] = lambda _start, finish: 100 if finish == "target" else 120
        runtime.globals["heading_to_target"] = lambda _target: 6
        runtime.globals["compass_for_prograde"] = lambda: 359

        runtime.globals.get_value("goto_target")()

        self.assertEqual(runtime.globals.get_value("entry_turnside"), "right")
        self.assertLess(runtime.globals.get_value("dap")["aoa"]["target_bank"], 0)

    def test_basic_entry_chooses_initial_left_turn_for_small_error(self):
        runtime = self.aerobrake_runtime()
        runtime.globals["reentry_target"] = "target"
        runtime.globals["entry_turnside"] = ""
        runtime.globals["current_simstate"] = lambda: {}
        runtime.globals["sim_with_bank"] = lambda *_args: {
            "final_state": {"latlong": "impact"}
        }
        runtime.globals["calcdistance"] = lambda _start, finish: 100 if finish == "target" else 120
        runtime.globals["heading_to_target"] = lambda _target: 357
        runtime.globals["compass_for_prograde"] = lambda: 359

        runtime.globals.get_value("goto_target")()

        self.assertEqual(runtime.globals.get_value("entry_turnside"), "left")
        self.assertGreater(runtime.globals.get_value("dap")["aoa"]["target_bank"], 0)

    def test_basic_entry_initializes_turn_side_at_exact_alignment(self):
        runtime = self.aerobrake_runtime()
        runtime.globals["reentry_target"] = "target"
        runtime.globals["entry_turnside"] = ""
        runtime.globals["current_simstate"] = lambda: {}
        runtime.globals["sim_with_bank"] = lambda *_args: {
            "final_state": {"latlong": "impact"}
        }
        runtime.globals["calcdistance"] = lambda _start, finish: 100 if finish == "target" else 120
        runtime.globals["heading_to_target"] = lambda _target: 359
        runtime.globals["compass_for_prograde"] = lambda: 359

        runtime.globals.get_value("goto_target")()

        self.assertEqual(runtime.globals.get_value("entry_turnside"), "right")

    def test_basic_entry_bank_grows_continuously_with_predicted_overshoot(self):
        runtime = self.aerobrake_runtime()
        runtime.globals["reentry_target"] = "target"
        runtime.globals["entry_turnside"] = "right"
        runtime.globals["current_simstate"] = lambda: {}
        runtime.globals["sim_with_bank"] = lambda *_args: {
            "final_state": {"latlong": "impact"}
        }
        runtime.globals["heading_to_target"] = lambda _target: 90
        runtime.globals["compass_for_prograde"] = lambda: 90
        commands = []
        # Target range is 100 km: these impact ranges produce exact percentage
        # samples around both edges of the bank law, plus its midpoint.
        for overshoot in (0, 1.99, 2, 2.01, 4.5, 6.99, 7, 7.01, 10):
            with self.subTest(overshoot=overshoot):
                runtime.globals["calcdistance"] = (
                    lambda _start, finish, overshoot=overshoot:
                    100 if finish == "target" else 100 + overshoot
                )
                runtime.globals.get_value("goto_target")()
                commands.append(abs(runtime.globals.get_value("dap")["aoa"]["target_bank"]))

        self.assertEqual(commands[:3], [0, 0, 0])
        self.assertAlmostEqual(commands[4], 35)
        self.assertEqual(commands[-3:], [70, 70, 70])
        self.assertEqual(commands, sorted(commands))
        self.assertLess(commands[3] - commands[2], 0.15)
        self.assertLess(commands[6] - commands[5], 0.15)

    def test_basic_entry_prediction_stops_at_selected_team_interface_altitude(self):
        runtime = self.aerobrake_runtime()
        runtime.globals["reentry_target"] = "target"
        runtime.globals["team_interface"] = {
            "target_altitude": 10070, "target_latlng": "target"
        }
        runtime.globals["current_simstate"] = lambda: {}
        predictions = []

        def predict(*args):
            predictions.append(args)
            return {"final_state": {"latlong": "impact"}}

        runtime.globals["sim_with_bank"] = predict
        runtime.globals["calcdistance"] = lambda _start, finish: 100 if finish == "target" else 120
        runtime.globals["heading_to_target"] = lambda _target: 90
        runtime.globals["compass_for_prograde"] = lambda: 90
        runtime.globals.get_value("goto_target")()

        self.assertEqual(predictions[0][2:4], (10070, "target"))

    def setup_reentry_with_tr(self, tr):
        workbench = GuiWorkbench()
        runtime = workbench.runtime
        runtime.globals["addons"] = {"tr": tr}
        runtime.globals["maxthrust"] = 0
        runtime.globals["dap"]["setup"] = lambda: None
        runtime.globals["createreentrydisplay"] = lambda *_args: None
        runtime.globals["create_reentry_display"] = lambda *_args: None
        runtime.globals["reset_sys"] = lambda: None
        runtime.globals["flight_log_set_runway"] = lambda *_args: None
        runtime.globals["flight_log_event"] = lambda *_args: None
        runtime.globals["location"] = "KSC"
        runtime.globals["runway_nr"] = "09"
        runtime.globals["reentry_mode"] = "Auto"
        runtime.globals["location_constants"] = {
            "kerbin": {
                "KSC_runway_09_start": {"lat": 0, "lng": 0},
                "KSC_runway_09_end": {"lat": 0, "lng": 1},
            }
        }
        runtime.globals["kerbinrunwayalt"] = {"KSC_runway": 70}
        runtime.globals["heading_between"] = lambda _start, _end: 90
        runtime.globals.get_value("setup_reentry_script")("KSC", "09")
        return runtime

    def test_lateral_undershoot_uses_turn_only_when_predicted_miss_improves(self):
        for turn_miss, expected_bank in ((30, -25), (60, 0)):
            with self.subTest(turn_miss=turn_miss):
                runtime = self.aerobrake_runtime()
                runtime.globals["reentry_target"] = "target"
                runtime.globals["current_simstate"] = lambda: {}
                calls = []

                def predict(*args):
                    calls.append(args)
                    return {"final_state": {"latlong": "straight" if args[1] == 0 else "turn"}}

                def distance(start, finish):
                    if start == "straight":
                        return 50
                    if start == "turn":
                        return turn_miss
                    return 100 if finish == "target" else 80

                runtime.globals["sim_with_bank"] = predict
                runtime.globals["calcdistance"] = distance
                runtime.globals["heading_to_target"] = lambda _target: 120
                runtime.globals["compass_for_prograde"] = lambda: 90
                runtime.globals.get_value("goto_target")()
                self.assertEqual([args[1] for args in calls], [0, 25])
                self.assertEqual(runtime.globals.get_value("dap")["aoa"]["target_bank"], expected_bank)

    def test_basic_prediction_below_team_interface_still_projects_a_descent(self):
        runtime = self.aerobrake_runtime()
        live_altitude = runtime.globals.get_value("ship").altitude
        runtime.globals["runway_altitude"] = 70
        runtime.globals["team_interface"] = {
            "target_altitude": live_altitude + 1000, "target_latlng": "target"
        }
        runtime.globals["reentry_target"] = "target"
        runtime.globals["current_simstate"] = lambda: {}
        predictions = []

        def predict(*args):
            predictions.append(args)
            return {"final_state": {"latlong": "impact"}}

        runtime.globals["sim_with_bank"] = predict
        runtime.globals["calcdistance"] = lambda _start, finish: 100 if finish == "target" else 80
        runtime.globals["heading_to_target"] = lambda _target: 90
        runtime.globals["compass_for_prograde"] = lambda: 90
        runtime.globals.get_value("goto_target")()
        self.assertAlmostEqual(predictions[0][2], live_altitude - 1000)

    def test_reentry_setup_defers_trajectories_target_when_unavailable(self):
        runtime = self.setup_reentry_with_tr({"available": False})
        self.assertTrue(runtime.globals.get_value("reentry_tr_target_pending"))

    def test_reentry_setup_defers_trajectories_target_without_impact(self):
        calls = []
        tr = {
            "available": True,
            "isvertwofour": True,
            "resetdescentprofile": lambda angle: calls.append(("reset", angle)),
            "hasimpact": False,
        }
        runtime = self.setup_reentry_with_tr(tr)
        self.assertTrue(runtime.globals.get_value("reentry_tr_target_pending"))
        self.assertEqual(calls, [("reset", 20)])

    def test_reentry_setup_arms_target_when_impact_is_available(self):
        calls = []
        tr = {
            "available": True,
            "isvertwofour": True,
            "resetdescentprofile": lambda angle: calls.append(("reset", angle)),
            "hasimpact": True,
            "settarget": lambda target: calls.append(("target", target)),
        }
        runtime = self.setup_reentry_with_tr(tr)
        self.assertFalse(runtime.globals.get_value("reentry_tr_target_pending"))
        self.assertEqual(calls[0], ("reset", 20))
        self.assertEqual(calls[1][0], "target")

    def test_low_altitude_start_confirms_runway_without_trajectories_impact(self):
        for tr in ({"available": False}, {"available": True, "hasimpact": False}):
            with self.subTest(trajectories=tr):
                workbench = GuiWorkbench()
                runtime = workbench.runtime
                runtime.load_path("0:/Libraries/lib_navigation.ks")
                runtime.load_path("0:/Libraries/Poseidon_SSTO/craft_Poseidon_SSTO.ks")
                runtime.globals["addons"] = {"tr": tr}
                runtime.globals["step"] = "Deorbit"
                runtime.globals["flight_log_event"] = lambda *_args: None
                runtime.globals["create_reentry_gui"] = lambda: None
                runtime.globals["heading_between"] = lambda _start, _end: 90
                runtime.globals["compass_for"] = lambda: 90
                runtime.globals["compass_for_prograde"] = lambda: 90
                runtime.globals["location_constants"] = {
                    "kerbin": {
                        "KSC_runway_09_start": workbench.host.latlng(0, 10),
                        "KSC_runway_09_end": workbench.host.latlng(0, 11),
                        "Alpha_runway_27_start": workbench.host.latlng(0, 1),
                        "Alpha_runway_27_end": workbench.host.latlng(0, 2),
                    }
                }
                runtime.globals["kerbinrunwayalt"] = {"KSC_runway": 70, "Alpha_runway": 80}
                runtime.globals["calcdistance"] = lambda _start, finish: finish.lng
                updates = []

                def observe_update():
                    updates.append(True)
                    if len(updates) > 1:
                        self.fail("low-altitude setup kept waiting for Trajectories impact")

                runtime.globals["update_reentry_gui"] = observe_update
                self.assertLess(workbench.host.ship.altitude, 72000)
                runtime.globals.get_value("create_reentry_display")()

                self.assertTrue(runtime.globals.get_value("confirm_in"))
                self.assertEqual(runtime.globals.get_value("location"), "Alpha")
                self.assertEqual(runtime.globals.get_value("runway_nr"), "27")
                self.assertEqual(runtime.globals.get_value("reentry_mode").lower(), "auto")

    def test_reachability_function_returns_explicit_inside_field(self):
        runtime = self.aerobrake_runtime()
        runtime.load_path("0:/Libraries/lib_navigation.ks")
        runtime.globals["calcdistance_m"] = lambda a, b: (
            (a["lat"] - b["lat"]) ** 2 + (a["lng"] - b["lng"]) ** 2
        ) ** 0.5
        square = (
            {"lat": 0, "lng": 0},
            {"lat": 0, "lng": 2},
            {"lat": 2, "lng": 2},
            {"lat": 2, "lng": 0},
        )
        reachability = runtime.globals.get_value("check_target_in_square")
        self.assertTrue(reachability({"lat": 1, "lng": 1}, *square)["is_inside"])
        self.assertFalse(reachability({"lat": 3, "lng": 3}, *square)["is_inside"])


class EntryRunwaySelectionTest(unittest.TestCase):
    def setUp(self):
        self.workbench = GuiWorkbench()
        self.runtime = self.workbench.runtime
        self.runtime.load_path("0:/Libraries/lib_navigation.ks")
        self.runtime.load_path("0:/Libraries/Poseidon_SSTO/craft_Poseidon_SSTO.ks")
        self.runtime.load_path("0:/Libraries/Poseidon_SSTO/entry_guid.ks")
        self.runtime.globals["compass_for_prograde"] = lambda: 90
        self.runtime.globals["aves"] = {
            "TEAMAltitude": 10000,
            "simulation": {"timestep": 1, "dist_tolerance": 1},
        }
        self.simstate = {"latlong": self.position(0, 0), "altitude": 20000}
        endpoints = {
            (0, "right"): (0, 2),
            (45, "right"): (1, 1),
            (45, "left"): (-1, 1),
            (90, "left"): (-1, -1),
            (90, "right"): (1, -1),
        }
        self.prediction_calls = []

        def simulate(_state, bank, side, *_args):
            self.prediction_calls.append((bank, side))
            return {"latlong": self.position(*endpoints[(bank, side)]), "altitude": 10000}

        self.runtime.globals["simulate_trajectory"] = simulate

    def position(self, latitude, longitude):
        return self.workbench.host.latlng(latitude, longitude)

    def runways(self, interfaces):
        constants = {}
        altitudes = {}
        by_threshold = {}
        for index, (location, target) in enumerate(interfaces.items()):
            threshold = self.position(0, 10 + index)
            constants[f"{location}_runway_09_start"] = threshold
            constants[f"{location}_runway_09_end"] = self.position(0, 10.01 + index)
            altitudes[f"{location}_runway"] = 70
            by_threshold[threshold.lng] = {
                "target_latlng": self.position(*target),
                "target_altitude": 10070,
                "team_interface_box": {
                    "min_altitude": 9070, "max_altitude": 11070, "dist_tolerance": 1
                },
            }
        self.runtime.globals["location_constants"] = {"kerbin": constants}
        self.runtime.globals["kerbinrunwayalt"] = altitudes
        self.runtime.globals["define_team_interface"] = (
            lambda threshold, _heading, _altitude: by_threshold[threshold.lng]
        )

    def select(self, preferred="", rejected=None):
        return self.runtime.globals.get_value("entry_select_runway")(
            self.simstate, preferred, "09" if preferred else "", rejected or {}
        )

    def test_selection_uses_team_target_and_all_five_latlong_endpoints(self):
        self.runways({"Alpha": (0.9, -0.8), "Beta": (0, 5)})
        result = self.select()
        self.assertTrue(result["selected"])
        self.assertEqual(result["location"], "Alpha")

        self.assertTrue(result["inside_envelope"])
        self.assertLess(result["score"], 0)
        self.assertAlmostEqual(result["team_interface"]["target_latlng"].lng, -0.8)
        self.assertEqual(result["runway_start"].lng, 10)
        self.assertEqual(self.prediction_calls, [
            (0, "right"), (45, "right"), (45, "left"), (90, "left"), (90, "right")
        ])

    def test_no_envelope_candidate_keeps_closest_best_effort_target(self):
        for locations in ({"Alpha": (0, 3), "Beta": (0, 9)},
                          {"Beta": (0, 9), "Alpha": (0, 3)}):
            with self.subTest(order=list(locations)):
                self.runways(locations)
                result = self.select()
                self.assertTrue(result["selected"])
                self.assertEqual(result["location"], "Alpha")
                self.assertFalse(result["inside_envelope"])
                self.assertGreater(result["score"], 0)

    def test_failed_preferred_runway_rotates_to_next_candidate(self):
        self.runways({"Alpha": (0, 0), "Beta": (0, 0.1)})
        result = self.select("Alpha", {"Alpha_09": True})
        self.assertEqual(result["location"], "Beta")

    def test_all_rejected_candidates_reset_cycle_and_keep_a_target(self):
        self.runways({"Alpha": (0, 3), "Beta": (0, 9)})
        result = self.select("Alpha", {"Alpha_09": True, "Beta_09": True})
        self.assertTrue(result["selected"])
        self.assertTrue(result["cycle_reset"])
        self.assertEqual(result["location"], "Alpha")

    def test_failed_probes_still_select_a_closest_live_state_target(self):
        self.runtime.globals["simulate_trajectory"] = lambda *_args: 0
        self.runways({"Alpha": (0, 3), "Beta": (0, 9)})
        result = self.select()
        self.assertTrue(result["selected"])
        self.assertEqual(result["location"], "Alpha")
        self.assertFalse(result["prediction_valid"])
        self.assertFalse(result["inside_envelope"])

    def test_envelope_is_invariant_to_endpoint_order_and_longitude_wrap(self):
        hull = self.runtime.globals.get_value("entry_envelope_miss")
        endpoints = [
            {"latlong": self.position(1, 179)},
            {"latlong": self.position(1, -179)},
            {"latlong": self.position(-1, -179)},
            {"latlong": self.position(-1, 179)},
        ]
        for ordered in (endpoints, list(reversed(endpoints)), endpoints[2:] + endpoints[:2]):
            with self.subTest(order=[endpoint["latlong"].lng for endpoint in ordered]):
                self.assertLess(hull(self.position(0, 180), ordered), 0)
                self.assertGreater(hull(self.position(0, 175), ordered), 0)

    def test_candidates_rank_deepest_inside_before_shallow_inside_then_outside(self):
        self.runways({
            "Outside": (0, 3),
            "Shallow": (0, 1.8),
            "Deep": (0, 0),
        })
        result = self.select()
        self.assertEqual(result["location"], "Deep")
        self.assertTrue(result["inside_envelope"])
        self.assertGreater(result["envelope_depth"], 0)


class EntryPredictionTraceTest(unittest.TestCase):
    def test_one_step_prediction_has_reference_segment_and_local_turn_side(self):
        for flight_heading, target_heading, expected_side in (
                (90, 90, "left"), (359, 1, "left"), (1, 359, "right")):
            with self.subTest(flight_heading=flight_heading, target_heading=target_heading):
                workbench = GuiWorkbench()
                runtime = workbench.runtime
                runtime.load_path("0:/Libraries/lib_math.ks")
                runtime.load_path("0:/Libraries/Poseidon_SSTO/craft_Poseidon_SSTO.ks")
                runtime.load_path("0:/Libraries/Poseidon_SSTO/entry_guid.ks")
                runtime.globals["aves"] = {"EG_rev°": 5, "simulation": {"timestep": 1}}
                runtime.globals["compass_for_simstate"] = lambda _state: flight_heading
                runtime.globals["heading_between"] = lambda *_args: target_heading
                # A stale outer turn side must not affect an exactly aligned solve.
                runtime.globals["bank_side"] = "right"
                initial_position = workbench.host.latlng(0, 0)
                final_position = workbench.host.latlng(0, 0.01)
                start = {"simtime": 42, "altitude": 10071, "latlong": initial_position}
                steps = []

                def integrate(state, bank, side, timestep, *_args):
                    steps.append((bank, side, timestep))
                    return {"simtime": state["simtime"] + timestep,
                            "altitude": 10069, "latlong": final_position}

                runtime.globals["simulate_trajectory_time"] = integrate
                result = runtime.globals.get_value("sim_with_bank")(
                    start, 20, 10070, final_position, 1, 1, 600000, 0, 1,
                    None, None, None, False)
                self.assertEqual(steps, [(20, expected_side, 1)])
                self.assertEqual(list(result["control"]), [42, 43])
                self.assertEqual(result["control"][43]["simstate"], result["final_state"])
                segment = runtime.globals.get_value("find_entry_reference_segment")(
                    result["control"], initial_position)
                self.assertTrue(segment["valid"])
                self.assertEqual((segment["start_time"], segment["end_time"]), (42, 43))
                self.assertEqual(runtime.globals.get_value("bank_side"), "right")


class BasicEntryBankMathTest(unittest.TestCase):
    def test_real_pure_bank_function_at_standard_ipu(self):
        root = Path(__file__).resolve().parents[1]
        source = (root / "Script/Libraries/Poseidon_SSTO/craft_Poseidon_SSTO.ks").read_text()
        start = source.index("function basic_entry_bank_magnitude {")
        finish = source.index("function goto_target", start)
        runtime = Runtime(source[start:finish])
        for error, expected in ((10, 0), (0, 0), (-2, 0), (-4.5, 35), (-7, 70), (-20, 70)):
            with self.subTest(percentage_error=error):
                result, profile = runtime.call_timed(
                    "basic_entry_bank_magnitude", error, ipu=2000, tick_seconds=0.02
                )
                self.assertAlmostEqual(result, expected)
                self.assertGreater(profile.total_opcodes, 0)


class EntryRecoveryStateTest(unittest.TestCase):
    def setUp(self):
        self.workbench = GuiWorkbench()
        self.runtime = self.workbench.runtime
        self.runtime.load_path("0:/Libraries/Poseidon_SSTO/craft_Poseidon_SSTO.ks")
        self.runtime.load_path("0:/Libraries/Poseidon_SSTO/entry_guid.ks")
        self.runtime.globals.get_value("aves")["TEAMAltitude"] = 10000
        self.clock = {"seconds": 0}
        self.basic_updates = []
        self.solver_calls = []
        self.events = []
        globals_ = self.runtime.globals
        globals_["time"] = self.clock
        globals_["entry_basic_next_update"] = 0
        globals_["entry_solver_next_retry_time"] = 0
        globals_["entry_rejected_runways"] = {}
        globals_["basice_reentry_guidance"] = True
        # Previously this true flag could suppress every later retry.
        globals_["val_tgt"] = True
        globals_["location"] = "Alpha"
        globals_["runway_nr"] = "09"
        globals_["entry_team_closest_distance"] = 123
        globals_["entry_team_gate_since"] = 456
        globals_["entry_reference_time"] = 789
        globals_["entry_predictive_valid"] = True
        globals_["entry_predictive_frozen"] = True
        globals_["goto_target"] = lambda: self.basic_updates.append(
            (self.clock["seconds"], globals_.get_value("location"))
        )
        globals_["dap"]["update"] = lambda: None
        globals_["current_simstate"] = lambda: {"altitude": 20000}
        globals_["calcdistance_m"] = lambda a, b: abs(a.lng - b.lng) * 1000
        globals_["heading_to_target"] = lambda _target: 90
        globals_["compass_for_prograde"] = lambda: 90
        globals_["flight_log_event"] = lambda event, detail: self.events.append((event, detail))
        for name in ("flight_log_entry_recovery", "flight_log_set_runway",
                     "flight_log_set_entry_target", "flight_log_entry_solver_result"):
            globals_[name] = lambda *_args: None
        self.alpha = self.selection("Alpha", 0)
        self.beta = self.selection("Beta", 1)
        best_effort = dict(self.alpha)
        self.alpha["best_effort"] = best_effort
        self.beta["best_effort"] = best_effort
        globals_["team_interface"] = self.alpha["team_interface"]
        globals_["entry_select_runway"] = (
            lambda _state, _location, _runway, rejected:
            self.beta if "Alpha_09" in rejected else self.alpha
        )

        def solve(*args):
            self.solver_calls.append(args)
            return {
                "converged": args[2].lng == self.beta["team_interface"]["target_latlng"].lng,
                "bank": 35, "error": {"str": "unreachable"},
            }

        globals_["calc_entry_traj"] = solve

    def selection(self, location, longitude):
        position = self.workbench.host.latlng(0, longitude)
        return {
            "selected": True, "location": location, "runway": "09",
            "runway_start": position, "runway_end": self.workbench.host.latlng(0, longitude + 0.01),
            "runway_heading": 90, "runway_altitude": 70,
            "team_interface": {
                "target_latlng": position, "target_altitude": 10070,
                "team_interface_box": {"min_altitude": 9070, "max_altitude": 11070,
                                       "dist_tolerance": 1000},
            },
            "inside_envelope": False, "prediction_valid": True,
            "cycle_reset": False, "score": 5000,
        }

    def update(self, seconds):
        self.clock["seconds"] = seconds
        self.runtime.globals.get_value("reentry_recovery_update")()

    def test_failed_retry_keeps_basic_updates_then_switches_and_converges(self):
        self.update(0)
        self.assertEqual(len(self.solver_calls), 1)
        self.assertFalse(self.runtime.globals.get_value("val_tgt"))
        self.assertTrue(self.runtime.globals.get_value("basice_reentry_guidance"))
        self.assertTrue(self.runtime.globals.get_value("entry_rejected_runways")["Alpha_09"])
        updates_after_failure = len(self.basic_updates)

        self.update(6)
        self.assertEqual(len(self.solver_calls), 1)
        self.assertGreater(len(self.basic_updates), updates_after_failure)

        self.update(10)
        self.assertEqual(len(self.solver_calls), 2)
        self.assertEqual(self.runtime.globals.get_value("location"), "Beta")
        self.assertTrue(self.runtime.globals.get_value("val_tgt"))
        self.assertFalse(self.runtime.globals.get_value("basice_reentry_guidance"))
        self.assertFalse(self.runtime.globals.get_value("entry_predictive_valid"))
        self.assertFalse(self.runtime.globals.get_value("entry_predictive_frozen"))
        self.assertEqual(self.runtime.globals.get_value("entry_team_gate_since"), -1)
        self.assertGreater(self.runtime.globals.get_value("entry_team_closest_distance"), 1000000)
        self.assertIn((10, "Alpha"), self.basic_updates)
        self.assertAlmostEqual(self.runtime.globals.get_value("reentry_target").lng, 1)
        self.assertEqual(self.runtime.globals.get_value("dap")["aoa"]["target_bank"], -35)
        for call in self.solver_calls:
            self.assertEqual(call[1], 10070)
            self.assertEqual(call[-2:], ("time", 0))
        self.assertTrue(any(event == "entry_target_search" and "reason=best_effort" in detail
                            for event, detail in self.events))
        self.assertTrue(any(event == "entry_candidate_rejected" for event, _ in self.events))

    def test_retry_interval_starts_after_solver_completion(self):
        def slow_failed_solve(*args):
            self.solver_calls.append(args)
            self.clock["seconds"] += 3
            return {"converged": False, "error": {"str": "unreachable"}}

        self.runtime.globals["calc_entry_traj"] = slow_failed_solve
        self.update(0)
        self.assertEqual(self.runtime.globals.get_value("entry_solver_next_retry_time"), 13)
        self.assertIn((3, "Alpha"), self.basic_updates)
        self.update(10)
        self.assertEqual(len(self.solver_calls), 1)

    def test_empty_runway_search_preserves_periodic_basic_control(self):
        self.runtime.globals["entry_select_runway"] = lambda *_args: {"selected": False}
        self.update(0)
        self.update(6)
        self.assertEqual(len(self.basic_updates), 2)
        self.assertEqual(self.solver_calls, [])
        self.assertTrue(self.runtime.globals.get_value("basice_reentry_guidance"))
        self.assertEqual(self.runtime.globals.get_value("location"), "Alpha")

    def test_all_failed_runways_continue_control_and_retry_a_new_cycle(self):
        def select(_state, _location, _runway, rejected):
            if "Alpha_09" not in rejected:
                return self.alpha
            if "Beta_09" not in rejected:
                return self.beta
            return dict(self.alpha, cycle_reset=True)

        def solve(*args):
            self.solver_calls.append(args)
            return {"converged": False, "error": {"str": "unreachable"}}

        self.runtime.globals["entry_select_runway"] = select
        self.runtime.globals["calc_entry_traj"] = solve
        for seconds in (0, 6, 10, 16, 20, 26):
            self.update(seconds)

        self.assertEqual(len(self.solver_calls), 3)
        self.assertTrue(self.runtime.globals.get_value("basice_reentry_guidance"))
        self.assertFalse(self.runtime.globals.get_value("val_tgt"))
        self.assertEqual(self.runtime.globals.get_value("entry_rejected_runways"), {"Alpha_09": True})
        self.assertIn((6, "Alpha"), self.basic_updates)
        self.assertIn((16, "Alpha"), self.basic_updates)
        self.assertIn((26, "Alpha"), self.basic_updates)
        self.assertTrue(any(event == "entry_candidate_cycle_reset" for event, _ in self.events))

    def test_far_failed_solver_candidate_does_not_replace_best_effort_flight_target(self):
        def solve(*args):
            self.solver_calls.append(args)
            return {"converged": False, "error": {"str": "unreachable"}}

        self.runtime.globals["calc_entry_traj"] = solve
        self.update(0)
        self.update(10)
        self.update(16)
        self.assertAlmostEqual(self.solver_calls[1][2].lng, 1)
        self.assertEqual(self.runtime.globals.get_value("location"), "Alpha")
        self.assertAlmostEqual(self.runtime.globals.get_value("team_interface")["target_latlng"].lng, 0)
        self.assertTrue(all(location == "Alpha" for _, location in self.basic_updates))
        self.assertEqual(self.runtime.globals.get_value("entry_team_closest_distance"), 123)
        self.assertEqual(self.runtime.globals.get_value("entry_team_gate_since"), 456)

    def test_below_team_interface_at_high_speed_holds_level_without_prediction(self):
        host = self.workbench.host
        host.state.position = host.state.position.normalized * (host.body.radius + 9000)
        host.state.velocity = host.state.velocity.normalized * 2000
        self.assertGreater(host.ship.airspeed, 1500)
        host.brakes = True
        self.update(0)
        self.update(6)

        self.assertEqual(self.basic_updates, [])
        self.assertEqual(self.runtime.globals.get_value("dap")["aoa"]["target_bank"], 0)
        self.assertEqual(
            self.runtime.globals.get_value("dap")["aoa"]["target_aoa"],
            self.runtime.globals.get_value("aves")["EGAOA"](host.ship.altitude),
        )
        self.assertFalse(host.brakes)
        self.assertEqual(self.solver_calls, [])
        self.assertTrue(self.runtime.globals.get_value("basice_reentry_guidance"))

    def test_candidate_interface_already_above_ship_does_not_spin_due_retry(self):
        self.beta["team_interface"]["target_altitude"] = self.workbench.host.ship.altitude + 1000
        self.runtime.globals["entry_rejected_runways"] = {"Alpha_09": True}
        self.update(0)
        self.assertEqual(self.solver_calls, [])
        self.assertEqual(self.runtime.globals.get_value("location"), "Alpha")
        self.assertTrue(self.runtime.globals.get_value("entry_rejected_runways")["Beta_09"])
        self.assertGreater(self.runtime.globals.get_value("entry_solver_next_retry_time"), 0)

    def test_control_heartbeat_refreshes_during_long_calculation_at_standard_ipu(self):
        del self.runtime.globals["time"]
        self.runtime.globals["running"] = True
        self.runtime.globals["step"] = "reentry_low"
        control_times = []
        self.runtime.globals["dap"]["update"] = lambda: control_times.append(self.workbench.host.state.time)

        def unexpected_predictor_logging(*_args):
            self.fail("control heartbeat invoked recovery telemetry during calculation")

        self.runtime.globals["flight_log_entry_recovery"] = unexpected_predictor_logging
        scheduler = OpcodeScheduler(ipu=2000, tick_seconds=0.02, on_tick=self.runtime._physics_tick)
        self.runtime.scheduler = scheduler
        try:
            self.runtime.load_source("""
                reentry_start_control_heartbeat().
                function long_prediction { wait 2. return 1. }
                long_prediction().
            """, "recovery-heartbeat-test")
            self.assertGreaterEqual(len(control_times), 15)
            self.assertLessEqual(max(b - a for a, b in zip(control_times, control_times[1:])), 0.121)
            self.assertEqual(self.basic_updates, [])
            updates_before_stop = len(control_times)
            self.runtime.globals["running"] = False
            self.runtime.load_source("wait 0.2.", "recovery-heartbeat-stop-test")
            self.assertEqual(len(control_times), updates_before_stop)
        finally:
            self.runtime.scheduler = None


if __name__ == "__main__":
    unittest.main()
