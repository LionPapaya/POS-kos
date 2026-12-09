"""Real KerboScript display decisions, live command capture, and passive logs."""
from pathlib import Path
import csv
import math
import unittest

from tools.pos_sim.gui_tester import GuiWorkbench
from tools.pos_sim.kos_runtime import Runtime
from tools.pos_sim.math3d import Vec
from tools.pos_sim.takeoff_calibration import ABORT_RUNS
from test_ascent_abort import source_block
from test_takeoff_performance import CRAFT, function_source, takeoff_config


ROOT = Path(__file__).resolve().parents[1]
DISPLAY = ROOT / "Script/Libraries/Poseidon_SSTO/ascent_gui.ks"
TAKEOFF_DATA = ROOT / "tools/pos_sim/results/global-takeoff-data"


def _detail(value):
    return dict(piece.split("=", 1) for piece in value.split("|") if "=" in piece)


def takeoff_log(flight_id):
    """Read the local copied flight evidence without interpreting its text."""
    path = TAKEOFF_DATA / f"flight_{flight_id}" / "events.csv"
    with path.open(newline="", encoding="utf-8-sig") as handle:
        rows = list(csv.DictReader(handle))
    record = {"altitude": None, "site": "", "direction": "", "release_prediction": None,
              "rotation": None, "samples": []}
    for row in rows:
        event = row.get("event", "")
        detail = _detail(row.get("detail", ""))
        if event == "runway_selected":
            record.update(site=detail.get("location", ""), direction=detail.get("runway", ""))
            if record["altitude"] is None and detail.get("altitude"):
                record["altitude"] = float(detail["altitude"])
        elif event == "takeoff_prediction" and detail.get("phase") == "brake_release":
            if "field_altitude_m" in detail:
                record["altitude"] = float(detail["field_altitude_m"])
            record["release_prediction"] = detail
        elif event == "takeoff_rotation":
            record["rotation"] = detail
        elif event == "takeoff_sample" and detail.get("phase") == "launch" and detail.get("status") == "LANDED":
            try:
                sample = {key: float(detail[key]) for key in ("speed_mps", "roll_m", "mass_t")}
            except (KeyError, ValueError):
                continue
            if 20 <= sample["speed_mps"] <= 100:
                record["samples"].append(sample)
    if record["altitude"] is None or record["rotation"] is None:
        raise AssertionError(f"flight_{flight_id} lacks runway altitude or rotation evidence")
    return record


class AscentDisplayMathTest(unittest.TestCase):
    def setUp(self):
        craft_math = function_source(CRAFT, 'takeoff_performance', 'assess_takeoff_runway')
        display_math = DISPLAY.read_text().split("function ascent_display_init", 1)[0]
        self.kos = Runtime(craft_math + "\n" + display_math)
        self.kos.globals["floor"] = math.floor
        self.model = takeoff_config()

    def call(self, name, *args):
        return self.kos.globals.get_value(name)(*args)

    def test_all_normal_phases_fit_two_ascent_pages_and_one_insertion_page(self):
        for phase in ("ascent_alignment", "speed_build", "high_altitude_climb", "nerv_assist"):
            self.assertEqual(self.call("ascent_display_page", phase), "ASCENT 1 / 2")
        for phase in ("launch", "rotate", "rendezvous_window"):
            self.assertEqual(self.call("ascent_display_page", phase), "TAKEOFF")
        for phase in ("closed_cycle_climb", "apoapsis_build"):
            self.assertEqual(self.call("ascent_display_page", phase), "ASCENT 2 / 2")
        self.assertEqual(self.call("ascent_display_page", "circ"), "CIRC")
        for phase in ("coast_align", "insert", "complete"):
            self.assertEqual(self.call("ascent_display_page", "ato", phase, True), "CIRC")
        self.assertEqual(self.call("ascent_display_page", "ato", "nominal_continue"), "ASCENT 2 / 2")

    def test_chart_mapping_hides_out_of_range_instead_of_clamping_to_false_target(self):
        origin = self.call("ascent_display_point", 0, 0)
        corner = self.call("ascent_display_point", 30000, 1800)
        self.assertEqual((origin["x"], origin["y"]), (52, 192))
        self.assertEqual((corner["x"], corner["y"]), (620, 24))
        self.assertTrue(corner["visible"])
        for height, speed in ((-1, 0), (30001, 100), (0, -1), (0, 1801)):
            self.assertFalse(self.call("ascent_display_point", height, speed)["visible"])

    def test_apoapsis_progress_has_safe_bounds(self):
        for apo, cutoff, fraction in ((73200, 80500, 73200/80500), (-1, 80500, 0), (90000, 80500, 1), (1, 0, 0)):
            self.assertAlmostEqual(self.call("ascent_display_fraction", apo, cutoff), fraction)

    def test_takeoff_markers_and_stop_reference_match_supplied_measurements(self):
        config = dict(stop_reference_slope=.055, stop_reference_margin_m=30,
                      minimum_stop_reference_speed_mps=13, maximum_stop_reference_speed_mps=113.6)
        for _, measured_stop, speed in ABORT_RUNS:
            result = self.call("ascent_display_stop_reference", speed, config)
            self.assertTrue(result["valid"])
            self.assertGreaterEqual(result["distance"], measured_stop)
        for speed in (0, 120):
            self.assertFalse(self.call("ascent_display_stop_reference", speed, config)["valid"])
        self.assertEqual(self.call("ascent_display_speed_marker", 113.6, 170.4)["x"], 400)
        self.assertFalse(self.call("ascent_display_speed_marker", 180, 170.4)["visible"])

    def test_v1_solves_accelerate_stop_budget_and_changes_with_runway_and_mass(self):
        model = takeoff_config()
        predict = lambda length, speed=0, mass=69.5: self.call(
            "ascent_display_v1_prediction", length, speed, mass, 200, model)
        short, long = predict(700), predict(1500)
        self.assertTrue(short["valid"])
        self.assertLess(short["speed"], long["speed"])
        self.assertAlmostEqual(long["roll_coefficient"]*long["speed"]**2+.055*long["speed"]**2+30,1500)
        self.assertLess(predict(1500,mass=90)["speed"],long["speed"])
        self.assertEqual(predict(1500,mass=90)["reason"],"mass_extrapolated")
        # Ideal logged acceleration keeps the deadline fixed as the roll proceeds.
        moving = predict(1500-long["roll_coefficient"]*60**2,60)
        self.assertAlmostEqual(moving["speed"],long["speed"])
        self.assertGreater(predict(1500,60)["speed"],long["speed"])
        for length, mass in ((-1,69.5),(1500,0)):
            self.assertFalse(predict(length,mass=mass)["valid"])
        self.assertFalse(predict(20)["valid"])
        self.assertTrue(predict(4000)["limited"])
        self.assertEqual(predict(4000)["speed"],113.6)

    def test_shared_global_curve_is_monotonic_and_uses_only_the_legacy_area_factor(self):
        model = self.model
        altitude_values = (0, 72.68, 824.03, 1500, 2500, 3956, 5000, 8000)
        fits = [self.call('takeoff_roll_calibration', 69.5, altitude, 'KSC/09', 80,
                          'acceleration', model) for altitude in altitude_values]
        self.assertEqual(fits[0]['coefficient'], fits[1]['coefficient'])
        self.assertTrue(all(a['coefficient'] < b['coefficient'] for a, b in zip(fits[1:], fits[2:])))
        self.assertTrue(all(result['model'] == 'global_roll_v4' for result in fits))
        self.assertEqual(fits[2]['evidence'], model['roll_fit_evidence'])

        reference = self.call('takeoff_roll_calibration', 69.5, 1376.85, 'Any-Unknown/09', 80,
                              'acceleration', model)
        for key in ('Harvester/26', 'Unknown/1', 'KSC/09'):
            other = self.call('takeoff_roll_calibration', 69.5, 1376.85, key, 80,
                              'acceleration', model)
            self.assertEqual(other['coefficient'], reference['coefficient'])
            self.assertEqual(other['runway_factor'], 1)
        area = self.call('takeoff_roll_calibration', 69.5, 1376.85, 'Area-15/31', 80,
                         'acceleration', model)
        area_legacy_other_direction = self.call('takeoff_roll_calibration', 69.5, 1376.85,
                                                'Area-15/13', 80, 'acceleration', model)
        factor = model['v1_roll_runway_factors']['Area-15/31']
        self.assertAlmostEqual(area['coefficient'], reference['coefficient'] * factor)
        self.assertEqual(area['model'], 'global_roll_v4')
        self.assertEqual(area_legacy_other_direction['coefficient'], reference['coefficient'])
        self.assertEqual(set(model['v1_roll_runway_factors']), {'Area-15/31'})
        self.assertNotIn('Harvester/26', model['v1_roll_runway_factors'])

        mass_fits = [self.call('takeoff_roll_calibration', mass, 1376.85, 'KSC/09', 80,
                               'acceleration', model) for mass in (30, 38.4, 69.5, 100)]
        scales = [fit['mass_scale'] for fit in mass_fits]
        self.assertTrue(all(a < b for a, b in zip(scales, scales[1:])))
        self.assertTrue(all(a['coefficient']*a['mass_scale'] < b['coefficient']*b['mass_scale']
                            for a, b in zip(mass_fits, mass_fits[1:])))
        self.assertGreaterEqual(self.call('takeoff_roll_calibration', 69.5, 72.68, '', 110,
                                          'rotation', model)['coefficient'], model['roll_coefficient'])

    def test_heldout_light_harvester_20_to_100_samples_improve_over_old_global_v1(self):
        record = takeoff_log('435')
        model = self.model
        old_k0, old_altitude_exponent = .0977610258, .000112892613
        new_errors, old_errors = [], []
        for sample in record['samples']:
            fit = self.call('takeoff_roll_calibration', sample['mass_t'], record['altitude'],
                            f"{record['site']}/{record['direction']}", sample['speed_mps'],
                            'acceleration', model)
            predicted_roll = fit['coefficient'] * fit['mass_scale'] * sample['speed_mps']**2
            old_coefficient = (old_k0 * math.exp(old_altitude_exponent *
                max(0, record['altitude'] - 72.68)) * (1 + model['v1_roll_margin_fraction']) *
                (sample['mass_t'] / model['reference_mass_t']))
            observed_roll = sample['roll_m']
            new_errors.append((predicted_roll / observed_roll - 1) * 100)
            old_errors.append((old_coefficient * sample['speed_mps']**2 / observed_roll - 1) * 100)
        self.assertGreaterEqual(len(new_errors), 8)
        new_rmse = math.sqrt(sum(error**2 for error in new_errors) / len(new_errors))
        old_rmse = math.sqrt(sum(error**2 for error in old_errors) / len(old_errors))
        self.assertLess(new_rmse, old_rmse * .2)

    def test_logged_rotation_errors_improve_at_harvester_and_low_fields_stay_conservative(self):
        def prediction(record, runway_length=10000):
            rotation = record['rotation']
            return self.call('takeoff_performance', float(rotation['mass_t']), runway_length,
                float(rotation['speed_mps']), 20, 1, 1, record['site'], record['direction'],
                0, self.model, record['altitude'])

        heldout = takeoff_log('435')
        observed = float(heldout['rotation']['roll_m'])
        new_distance = prediction(heldout)['rotation_distance_m']
        old_distance = (.0977610258 * math.exp(.000112892613 *
            max(0, heldout['altitude'] - 72.68)) * (1 + self.model['v1_roll_margin_fraction']) *
            (float(heldout['rotation']['mass_t']) / self.model['reference_mass_t']) *
            float(heldout['rotation']['speed_mps'])**2)
        self.assertLess(abs(new_distance / observed - 1), abs(old_distance / observed - 1))

        for flight_id in ('369', '373', '374', '375'):
            with self.subTest(low_field_flight=flight_id):
                low_field = takeoff_log(flight_id)
                result = prediction(low_field)
                self.assertGreaterEqual(result['rotation_distance_m'],
                                        float(low_field['rotation']['roll_m']))

    def test_harvester_bounds_are_ground_roll_only_and_no_failed_departure_is_demonstrated(self):
        for flight_id in ('433', '434', '435'):
            with self.subTest(flight=flight_id):
                record = takeoff_log(flight_id)
                initial_mass = float(record['release_prediction']['mass_t'])
                runway_length = 1529 if flight_id == '435' else 10000
                result = self.call('takeoff_performance', initial_mass, runway_length, 110, 20,
                    1, 1, record['site'], record['direction'], 0, self.model, record['altitude'])
                self.assertTrue(result['roll_within_fit_bounds'])
                self.assertEqual(result['roll_evidence'], self.model['roll_fit_evidence'])
                self.assertFalse(result['model_valid'])
                self.assertFalse(result['sufficient'])
                self.assertNotEqual(result['departure_status'], 'demonstrated_departure')
                self.assertEqual(result['departure_evidence'], 'none')
                if flight_id == '435':
                    self.assertFalse(result['screen_fits'])
                    self.assertGreater(result['required_departure_m'], runway_length)

    def test_v1_budget_covers_each_measured_accelerate_stop_run(self):
        model=takeoff_config()
        for roll, stop, speed in ABORT_RUNS:
            prediction=self.call("ascent_display_v1_prediction",roll+stop,0,69.5,200,model)
            self.assertLessEqual(prediction["speed"],speed)



class AscentDisplayIntegrationTest(unittest.TestCase):
    def setUp(self):
        self.workbench = GuiWorkbench()
        self.workbench.select("ascent")
        self.assertEqual(self.workbench.error, "")
        self.runtime = self.workbench.runtime
        self.g = self.runtime.globals

    def call(self, name, *args):
        return self.g.get_value(name)(*args)

    def sample(self, **changes):
        result = dict(self.g.get_value("ascent_display_data"))
        result.update(changes)
        return result

    def test_phase_pages_and_marker_visibility_use_real_render_function(self):
        for phase, expected in (("high_altitude_climb", "ASCENT 1 / 2"),
                                ("nerv_assist", "ASCENT 1 / 2"),
                                ("closed_cycle_climb", "ASCENT 2 / 2"),
                                ("coast_align", "CIRC"), ("insert", "CIRC")):
            self.workbench.configure({"phase": phase})
            self.assertEqual(self.workbench.error, "")
            g = self.workbench.runtime.globals
            self.assertIn(expected, g.get_value("ascent_display_heading").text)
            self.assertEqual(g.get_value("ascent_display_chart").visible, expected == "ASCENT 1 / 2")
            self.assertEqual(g.get_value("ascent_display_goal").visible, phase == "high_altitude_climb")
        self.workbench.configure({"phase": "high_altitude_climb", "alt": 40000})
        self.assertFalse(self.workbench.runtime.globals.get_value("ascent_display_vehicle").visible)
        self.assertIn("outside chart", self.workbench.runtime.globals.get_value("ascent_display_summary").text)

    def test_health_cannot_report_tracking_for_manual_protection_bad_tracking_or_stall(self):
        baseline = self.sample()
        self.assertTrue(self.call("ascent_display_health", baseline).startswith("TRACKING"))
        for changes, expected in (
            ({"dap_mode": "OFF"}, "MANUAL"),
            ({"protection": "terrain_pullup"}, "PROTECTION"),
            ({"attitude_error": 6}, "CHECK - steering"),
            ({"progress_valid": False}, "MONITORING"),
            ({"speed_rate": -1}, "CHECK - climb"),
            ({"vertical_speed": -1}, "CHECK - vehicle"),
            ({"recovery": True}, "RECOVERY"),
            ({"phase": "rendezvous_window", "attitude_error": 20}, "WAITING"),
            ({"page": "ASCENT 2 / 2", "apo_rate": 0}, "CHECK - apoapsis"),
            ({"page": "CIRC", "phase": "insert", "throttle": 1, "peri_rate": -1}, "CHECK - periapsis"),
        ):
            with self.subTest(changes=changes):
                self.assertTrue(self.call("ascent_display_health", {**baseline, **changes}).startswith(expected))
        coast = {**baseline, "page": "CIRC", "phase": "coast_align", "apo_rate": 0, "peri_rate": 0}
        self.assertTrue(self.call("ascent_display_health", coast).startswith("COAST / ALIGN"))

    def test_minimize_restore_keeps_chart_hidden_on_circularization(self):
        self.workbench.configure({"phase": "coast_align"})
        g = self.workbench.runtime.globals
        button = g.get_value("assent_minb")
        self.workbench.interact(button.id)
        self.assertFalse(g.get_value("ascent_display_body").visible)
        self.workbench.interact(button.id)
        self.assertTrue(g.get_value("ascent_display_body").visible)
        self.assertFalse(g.get_value("ascent_display_chart").visible)

    def test_requested_panels_show_active_cutoff_and_burn_window_states(self):
        for seconds, text in ((-1, "00:00"), (42, "00:42"), (70, "01:10"), (600, "10:00")):
            self.assertEqual(self.call("ascent_display_clock", seconds), text)
        self.workbench.configure({"phase": "apoapsis_build", "apoapsis": 73200})
        g = self.workbench.runtime.globals
        self.assertEqual(g.get_value("ascent_display_hero_value").text, "73.2 / 80.5 km")
        self.assertEqual(g.get_value("ascent_display_hero_detail").text, "7.3 km TO CUTOFF")
        self.assertEqual(g.get_value("ascent_display_bar_fill").style.width, round(600*73200/80500))
        self.workbench.configure({"phase": "closed_cycle_climb", "apoapsis": 40000})
        g = self.workbench.runtime.globals
        self.assertEqual(g.get_value("ascent_display_hero_value").text, "40 / 57 km")
        self.workbench.configure({"phase": "coast_align", "eta_apoapsis": 100, "burn_seconds": 30})
        g = self.workbench.runtime.globals
        self.assertEqual(g.get_value("ascent_display_hero_value").text, "01:10")
        self.assertIn("154 m/s", g.get_value("ascent_display_hero_detail").text)
        self.assertFalse(g.get_value("ascent_display_bar").visible)
        self.assertFalse(g.get_value("ascent_display_rows")["Pitch"]["box"].visible)
        self.assertTrue(g.get_value("ascent_display_rows")["Apoapsis"]["box"].visible)
        sample = dict(g.get_value("ascent_display_data"))
        update = g.get_value("update_assent_gui")
        for changes, expected in (
            ({"burn_window_seconds": 0, "insertion_altitude_ready": False}, "ALTITUDE HOLD"),
            ({"phase": "insert", "throttle": 0}, "ALIGN / HOLD"),
            ({"phase": "insert", "throttle": 1}, "BURN COMMANDED"),
            ({"finished": True, "outcome": "ato_orbit_complete"}, "FINISHED"),
            ({"insertion_valid": False}, "--:--"),
            ({"orbit_valid": False}, "OPEN TRAJECTORY"),
        ):
            update({**sample, **changes})
            self.assertEqual(g.get_value("ascent_display_hero_value").text, expected)

    def test_dap_callback_and_close_preserve_existing_control_actions(self):
        popup = self.g.get_value("assent_dap_mode_menu")
        self.workbench.interact(popup.id, "OFF")
        self.assertEqual(self.g.get_value("dap")["dap_mode"], "OFF")
        self.workbench.interact(self.g.get_value("assent_quitb").id)
        self.assertEqual(self.g.get_value("step"), "end")
        self.assertFalse(self.g.get_value("assent_gui").visible)

    def test_takeoff_bar_keeps_rotate_and_moves_marker_only_on_real_v1_call(self):
        self.live_inputs()
        ship = self.g.get_value("ship")
        ship["velocity"]["surface"] = Vec(80, 0, 0)
        ship["airspeed"] = 82.5
        self.g["step"] = "rotate"
        initial = self.call("ascent_display_collect")
        self.call("update_assent_gui", initial)
        self.assertTrue(self.g.get_value("ascent_display_hero").visible)
        self.assertFalse(self.g.get_value("ascent_display_chart").visible)
        self.assertIn("V1 EST", self.g.get_value("ascent_display_v1_label").text)
        initial_x = self.g.get_value("ascent_display_v1_tick").style.margin.left
        self.g.update({"v1_announced": False, "takeoff_start_position": "start", "active_runway": {"end": "end"},
                       "runway_abort_feasibility": lambda *args: dict(permitted=False, roll_distance_m=1200,
                           required_stop_distance_m=698, runway_remaining_m=690, model_valid=True),
                       "flight_log_event": lambda *args: None})
        source = (ROOT / "Script/Poseidon_SSTO/Poseidon_SSTO_Orbit_Main.ks").read_text()
        self.runtime.load_source(source_block(source, "if not v1_announced {"), "actual-v1-callout")
        self.assertTrue(self.g.get_value("v1_announced"))
        ship["velocity"]["surface"] = Vec(90, 0, 0)
        self.runtime.load_source(source_block(source, "if not v1_announced {"), "repeat-v1-callout")
        self.g["calcdistance_m"] = lambda *args: 0
        called = self.call("ascent_display_collect")
        self.assertEqual(called["v1_actual_speed"], 80)
        self.call("update_assent_gui", called)
        self.assertIn("V1 CALLED 80", self.g.get_value("ascent_display_v1_label").text)
        self.assertLess(self.g.get_value("ascent_display_v1_tick").style.margin.left, initial_x)
        self.g["step"] = "speed_build"
        self.call("update_assent_gui", self.call("ascent_display_collect"))
        self.assertFalse(self.g.get_value("ascent_display_hero").visible)
        self.assertTrue(self.g.get_value("ascent_display_chart").visible)

    def test_collector_uses_runway_snapshot_and_brake_release_origin(self):
        self.live_inputs()
        self.g["step"]="launch"
        self.g["ship"]["airspeed"]=0
        self.g["ship"]["velocity"]["surface"]=Vec(0,0,0)
        state=self.g.get_value("ascent_display_state")
        state["takeoff_estimate"]["remaining_runway_m"]=700
        short=self.call("ascent_display_collect")
        state["takeoff_estimate"]["remaining_runway_m"]=1500
        long=self.call("ascent_display_collect")
        self.assertLess(short["v1_estimate"],long["v1_estimate"])
        self.g["calcdistance_m"]=lambda *args: 300
        rolled=self.call("ascent_display_collect")
        self.assertEqual(rolled["v1_prediction"]["remaining_m"],1200)
        self.assertLess(rolled["v1_estimate"],long["v1_estimate"])
        state["takeoff_estimate"]["reason"]="not_aligned_on_runway"
        unavailable=self.call("ascent_display_collect")
        self.call("update_assent_gui",unavailable)
        self.assertFalse(unavailable["v1_prediction"]["valid"])
        self.assertIn("unavailable",self.g.get_value("ascent_display_v1_label").text)
        self.assertFalse(self.g.get_value("ascent_display_v1_tick").visible)

    def test_desert_373_shows_extrapolated_estimate_before_real_callout(self):
        self.live_inputs()
        self.g['step'] = 'launch'
        ship = self.g.get_value('ship')
        ship.update(altitude=824.03, mass=68.776817, airspeed=0)
        ship['velocity']['surface'] = Vec(0, 0, 0)
        state = self.g.get_value('ascent_display_state')
        state['takeoff_estimate'] = dict(reason='unvalidated_atmosphere', geometry_valid=True,
                                         remaining_runway_m=1589.876026, model_valid=False, field_altitude_m=824.03)
        initial = self.call('ascent_display_collect')
        self.assertTrue(initial['v1_prediction']['valid'])
        self.assertEqual(initial['v1_prediction']['reason'], 'atmosphere_extrapolated')
        self.assertAlmostEqual(initial['v1_estimate'], 98.0, delta=.1)
        self.call('update_assent_gui', initial)
        self.assertTrue(self.g.get_value('ascent_display_v1_tick').visible)
        self.assertIn('V1 EST', self.g.get_value('ascent_display_v1_label').text)
        self.assertIn('atmosphere extrapolated', self.g.get_value('ascent_display_hero_detail').text)
        self.assertFalse(state['v1_called'])
        self.assertFalse(state['takeoff_estimate']['model_valid'])
        ship['altitude'] = 2500
        self.assertEqual(self.call('ascent_display_collect')['v1_estimate'], initial['v1_estimate'])
        ship['altitude'] = 824.03
        # The existing observer must expose extrapolation at low level.
        self.runtime.load_source((ROOT/'Script/Libraries/Poseidon_SSTO/flight_log.ks').read_text(), 'logger')
        events = []
        self.g['flight_log_event'] = lambda *args: events.append(args)
        self.g['pos_log_level'] = 1
        self.call('flight_log_ascent_display_observe', initial, self.g.get_value('ascent_display_log'))
        self.assertIn('v1_prediction_reason=atmosphere_extrapolated', events[0][1])
        self.assertIn('v1_roll_model=global_roll_v4', events[0][1])
        self.assertIn('v1_roll_coefficient=', events[0][1])
        # A high airfield must still fail closed if its geometry is invalid.
        state['takeoff_estimate']['geometry_valid'] = False
        self.assertFalse(self.call('ascent_display_collect')['v1_prediction']['valid'])
        state['takeoff_estimate']['geometry_valid'] = True
        state['v1_called'], state['v1_actual_speed'] = True, 98.2703053574
        ship['airspeed'] = 100
        ship['velocity']['surface'] = Vec(100, 0, 0)
        self.call('update_assent_gui', self.call('ascent_display_collect'))
        self.assertIn('V1 CALLED 98.3', self.g.get_value('ascent_display_v1_label').text)

    def test_area_runway_key_reaches_collector_and_passive_logger(self):
        self.live_inputs()
        self.g['step'] = 'launch'
        ship = self.g.get_value('ship')
        ship.update(altitude=1376.85, mass=68.951, airspeed=0)
        ship['velocity']['surface'] = Vec(0, 0, 0)
        state = self.g.get_value('ascent_display_state')
        state['takeoff_estimate'].update(reason='unvalidated_atmosphere', runway_key='Area-15/31',
                                        remaining_runway_m=2311.47, field_altitude_m=1376.85)
        sample = self.call('ascent_display_collect')
        self.assertEqual(sample['v1_prediction']['roll_model'], 'global_roll_v4')
        self.assertAlmostEqual(sample['v1_prediction']['runway_factor'],
                               self.g['aves']['Takeoff']['v1_roll_runway_factors']['Area-15/31'])
        self.call('update_assent_gui', sample)
        self.assertEqual(self.g.get_value('ascent_display_data')['v1_marker_speed'], 110)
        self.runtime.load_source((ROOT/'Script/Libraries/Poseidon_SSTO/flight_log.ks').read_text(), 'logger')
        events = []
        self.g['flight_log_event'] = lambda *args: events.append(args)
        self.g['pos_log_level'] = 1
        self.call('flight_log_ascent_display_observe', sample, self.g.get_value('ascent_display_log'))
        self.assertIn('v1_runway_key=Area-15/31', events[0][1])
        self.assertIn('v1_roll_model=global_roll_v4', events[0][1])
        state['takeoff_estimate']['geometry_valid'] = False
        self.assertFalse(self.call('ascent_display_collect')['v1_prediction']['valid'])

    def test_v1_tick_never_exceeds_vr_and_preserves_real_callout_speed(self):
        sample = self.sample(page="TAKEOFF", phase="launch", airspeed=100, surface_speed=90)
        for called, measured in ((False, -1), (True, 120), (True, 80)):
            self.call("update_assent_gui", {**sample, "v1_called": called, "v1_actual_speed": measured})
            data = self.g.get_value("ascent_display_data")
            self.assertLessEqual(data["v1_marker_speed"], 100)  # VR 110 air equals 100 surface.
            self.assertLessEqual(self.g.get_value("ascent_display_v1_tick").style.margin.left,
                                 self.g.get_value("ascent_display_vr_tick").style.margin.left)
            if called:
                self.assertEqual(data["v1_actual_speed"], measured)
                self.assertIn(str(measured), self.g.get_value("ascent_display_v1_label").text)

    def live_inputs(self):
        self.g.update({
            "time": {"seconds": 10}, "step": "high_altitude_climb", "t0": 0,
            "targetapoapsis": 80000, "targetperiapsis": 80000, "targetinclination": 0,
            "rapier_mode": "AIR", "rapiers": True, "nervs": False, "dapthrottle": 1,
            "abort_state": {"active": False}, "calcdistance_m": lambda *args: 68000,
            "normalized_heading_error": lambda a, b: (a - b + 180) % 360 - 180,
            "pitch_for": lambda: 10.3, "compass_for": lambda: .4,
            "ship": {"mass": 69.5, "geoposition": "launch", "altitude": 16400, "airspeed": 1120,
                     "verticalspeed": 124, "apoapsis": 19000, "periapsis": -50000,
                     "orbit": {"inclination": .2, "eccentricity": .5, "eta": {"apoapsis": 42}},
                     "velocity": {"surface": Vec(1120, 0, 0), "orbit": Vec(1120, 0, 0)},
                     "facing": {"vector": Vec(1, 0, 0)}},
        })
        self.g.get_value("aves")["Ascent"].update({"climb_altitude": 20000, "climb_target_speed": 1500,
                                                     "space_altitude": 70000, "apoapsis_margin": 500})
        self.g.get_value("dap").update({"dap_mode": "auto", "str_mode": "aerostr", "envelope": {"state": "normal"},
            "aerostr": {"targetPitch": 9.8, "targetDirection": 359.8, "turn_pitch": 30}})
        self.call("ascent_display_init")
        self.g.get_value("ascent_display_state")["takeoff_estimate"] = {
            "reason": "estimated_runway_sufficient", "remaining_runway_m": 1000, "geometry_valid": True, "field_altitude_m": 72.68}
        self.g["calcdistance_m"] = lambda *args: 0

    def test_collector_uses_final_command_wraps_heading_and_measures_elapsed_progress(self):
        self.live_inputs()
        first = self.call("ascent_display_collect")
        self.assertAlmostEqual(first["pitch_command"], 9.8)
        self.assertAlmostEqual(first["attitude_error"], .6)
        self.assertFalse(first["progress_valid"])
        self.g["time"] = {"seconds": 12}
        self.g.get_value("ship")["airspeed"] = 1128
        second = self.call("ascent_display_collect")
        self.assertEqual(second["speed_rate"], 4)
        self.assertTrue(second["progress_valid"])
        self.g["step"] = "nerv_assist"
        self.assertFalse(self.call("ascent_display_collect")["progress_valid"])
        self.g["time"] = {"seconds": 20}
        self.assertFalse(self.call("ascent_display_collect")["progress_valid"])

    def test_collector_handles_vector_prograde_manual_and_nominal_insertion(self):
        self.live_inputs()
        dap = self.g.get_value("dap")
        dap.update({"str_mode": "vector", "vector": {"targetVector": Vec(1, 0, 0)}})
        self.assertEqual(self.call("ascent_display_collect")["command_kind"], "vector")
        self.g["step"] = "apoapsis_build"
        self.g.get_value("ship")["altitude"] = 71000
        self.assertEqual(self.call("ascent_display_collect")["command_kind"], "prograde")
        dap["dap_mode"] = "off"
        self.assertFalse(self.call("ascent_display_collect")["command_valid"])
        self.g.update({"step": "ato", "abort_state": {"active": True, "mode": "ato", "phase": "coast_align",
                       "nominal_insertion": True, "burn_seconds": 20, "alignment": .8}})
        sample = self.call("ascent_display_collect")
        self.assertEqual(sample["page"], "CIRC")
        self.assertFalse(sample["recovery"])
        self.assertEqual(sample["burn_seconds"], 20)

    def test_open_orbit_never_reads_infinite_apsis_suffixes(self):
        self.live_inputs()
        ship = self.g.get_value("ship")
        ship["orbit"]["eccentricity"] = 1.1
        del ship["apoapsis"], ship["periapsis"], ship["orbit"]["eta"]
        sample = self.call("ascent_display_collect")
        self.assertFalse(sample["orbit_valid"])
        self.assertIn("open trajectory", sample["health"])
        self.call("update_assent_gui", sample)
        self.assertEqual(self.g.get_value("ascent_display_rows")["Apoapsis"]["now"].text, "OPEN")

    def test_insertion_panel_reads_live_controller_evidence_and_rejects_stale_cache(self):
        self.live_inputs()
        self.g.update({"step": "ato", "abort_state": {"active": True, "mode": "ato", "phase": "coast_align",
                       "nominal_insertion": True, "burn_seconds": 30, "alignment": .8,
                       "display_insertion_ut": 10, "display_remaining_dv": 154,
                       "display_window_ut": 52, "display_altitude_ready": True}})
        sample = self.call("ascent_display_collect")
        self.assertTrue(sample["insertion_valid"])
        self.assertEqual(sample["remaining_dv"], 154)
        self.assertEqual(sample["burn_window_seconds"], 42)
        self.g["time"] = {"seconds": 14}
        stale = self.call("ascent_display_collect")
        self.assertFalse(stale["insertion_valid"])
        self.assertEqual(stale["remaining_dv"], -1)

    def test_logger_modes_sample_cadence_and_final_transition_at_same_ut(self):
        self.runtime.load_source((ROOT / "Script/Libraries/Poseidon_SSTO/flight_log.ks").read_text(), "logger.ks")
        events = []
        self.g["flight_log_event"] = lambda *args: events.append(args)
        observe = self.g.get_value("flight_log_ascent_display_observe")
        sample = self.sample()
        original_sample = dict(sample)
        for level, sample_count in ((1, 0), (2, 2), (3, 3)):
            events.clear()
            evidence = dict(page="", phase="", health="", next_sample=0, last_ut=-1)
            self.g["pos_log_level"] = level
            for instant in (0, .5, 1):
                self.g["time"] = {"seconds": instant}
                observe({**sample, "ut": instant}, evidence)
                observe({**sample, "ut": instant}, evidence)
            self.assertEqual(sum(e[0] == "ascent_display_state" for e in events), 1)
            self.assertEqual(sum(e[0] == "ascent_display_sample" for e in events), sample_count)
            logged = [event for event in events if event[0] in
                      ("ascent_display_state", "ascent_display_sample")]
            self.assertTrue(logged)
            for _name, detail in logged:
                self.assertIn("v1_roll_model=global_roll_v4", detail)
                self.assertIn("v1_roll_coefficient=", detail)
                self.assertIn("v1_runway_factor=", detail)
                self.assertIn("v1_runway_key=", detail)
                self.assertIn("v1_prediction_reason=", detail)
            observe({**sample, "ut": 1, "health": "FINISHED", "outcome": "complete"}, evidence)
            self.assertEqual(sum(e[0] == "ascent_display_state" for e in events), 2)
        self.assertEqual(sample, original_sample)
        self.g["pos_log_level"] = 0
        observe({}, {})  # Disabled logging must not even inspect snapshots.


if __name__ == "__main__":
    unittest.main()
