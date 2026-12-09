"""Framework, physics, calibration-contract, and historical-log regressions."""

import math
from pathlib import Path
import re
import tempfile
import unittest

from tools.pos_sim.aero import FARTable
from tools.pos_sim.bodies import STOCK_BODIES, stock_body
from tools.pos_sim.craft import parse_craft
from tools.pos_sim.engines import EngineTable
from tools.pos_sim.kos_runtime import OpcodeScheduler, Runtime
from tools.pos_sim.logs import FlightTrace, load_fixture_flights, number
from tools.pos_sim.math3d import (
    Vec, angle, components_in_basis, cross, vector_from_basis,
)
from tools.pos_sim.physics import FlightCommand, PhysicsSimulator, VehicleModel, VehicleState
from tools.pos_sim.pos5_host import Pos5Host
from tools.pos_sim.scenarios import nominal_mun_pdi, reproduce_logged_pdi
from tools.pos_sim.source_audit import (
    BUILTIN_BOUND_VARIABLES, BUILTIN_FUNCTIONS, audit_file, audit_tree,
)
from tools.pos_sim.terrain import HeightMapTerrain, SphericalTerrain, default_terrain


ROOT = Path(__file__).resolve().parents[1]
FIXTURES = ROOT / "tests" / "fixtures" / "flights"


def entry_guidance_function_source(name):
    path = ROOT / "Script/Libraries/Poseidon_SSTO/entry_guid.ks"
    source = path.read_text()
    start = re.search(r"^function " + re.escape(name) + r"\s*\{", source, re.M).start()
    next_function = re.search(r"^function ", source[start + 1 :], re.M)
    return source[start : start + 1 + next_function.start()] if next_function else source[start:]


class CoordinateContractTest(unittest.TestCase):
    def test_cross_matches_documented_kos_vcrs_components(self):
        # Official kOS example: VCRS(V(1,2,3),V(2,3,4)) -> V(-1,2,-1).
        self.assertEqual(cross(Vec(1, 2, 3), Vec(2, 3, 4)), Vec(-1, 2, -1))

    def test_raw_local_projection_round_trip_does_not_assume_handedness(self):
        # This is lib_aerosim's exact vessel-local construction. KSP's raw
        # axes are left-handed, but projection and expansion remain a clean
        # component round trip when the basis is explicit.
        top = Vec(0, 1, 0)
        forward = Vec(0, 0, 1)
        right = cross(top, forward).normalized
        raw = Vec(12, -3, 7)
        local = components_in_basis(raw, right, top, forward)
        self.assertEqual(vector_from_basis(local, right, top, forward), raw)


class SchedulerTest(unittest.TestCase):
    def test_budget_spills_and_resumes_across_physics_ticks(self):
        scheduler = OpcodeScheduler(ipu=2000, tick_seconds=0.02)
        scheduler.charge(4501, "work")
        profile = scheduler.profile()
        self.assertEqual(profile.total_opcodes, 4501)
        self.assertEqual(profile.physics_updates, 3)
        self.assertAlmostEqual(profile.elapsed_time, 0.04)
        self.assertEqual(profile.max_opcodes_in_update, 2000)
        self.assertEqual(profile.by_function["work"], 4501)

    def test_wait_zero_always_yields_one_tick(self):
        runtime = Runtime("function yield_once { wait 0. return 7. }")
        value, profile = runtime.call_timed("yield_once", ipu=2000, tick_seconds=0.02)
        self.assertEqual(value, 7)
        self.assertEqual(profile.waits, 1)
        self.assertGreaterEqual(profile.physics_updates, 2)
        self.assertGreaterEqual(profile.elapsed_time, 0.02)


class EntryPredictiveBankTest(unittest.TestCase):
    def setUp(self):
        self.kos = Runtime(entry_guidance_function_source("entry_predictive_bank_command"))

    def command(self, current, low_miss, high_miss, low=32, high=38):
        return self.kos.call(
            "entry_predictive_bank_command",
            current, low, -1000, low_miss, high, 1000, high_miss, 25, 45, 3,
        )

    def test_degenerate_range_sensitivity_uses_smaller_team_box_miss(self):
        high = self.kos.call(
            "entry_predictive_bank_command", 35, 32, 1000, 1000, 38, 1000, 400, 25, 45, 3,
        )
        low = self.kos.call(
            "entry_predictive_bank_command", 35, 32, 1000, 400, 38, 1000, 1000, 25, 45, 3,
        )
        self.assertEqual(high["bank"], 38)
        self.assertEqual(low["bank"], 32)

    def test_holds_when_both_candidates_reach_team_box(self):
        result = self.command(35, 0, 0)
        self.assertTrue(result["valid"])
        self.assertEqual(result["bank"], 35)

    def test_holds_when_candidate_span_collapses_at_envelope(self):
        result = self.command(25, 500, 100, low=25, high=25)
        self.assertFalse(result["valid"])
        self.assertEqual(result["bank"], 25)

    def test_update_and_total_authority_limits_are_enforced(self):
        result = self.kos.call(
            "entry_predictive_bank_command", 44, 41, -1000, 1000, 47, -500, 100, 25, 45, 3,
        )
        self.assertEqual(result["bank"], 45)

    def test_same_side_candidates_extrapolate_toward_range_zero(self):
        result = self.kos.call(
            "entry_predictive_bank_command", 35, 32, 8000, 4000, 38, 2000, 5000, 25, 45, 3,
        )
        self.assertEqual(result["bank"], 38)


class EntryTeamHandoffTest(unittest.TestCase):
    def setUp(self):
        self.config = {
            "distance_tolerance": 5000,
            "minimum_altitude_offset": -1000,
            "maximum_altitude_offset": 1500,
            "maximum_airspeed": 1500,
            "maximum_climb_rate": 10,
            "stable_time": 0.25,
            "passed_distance_growth": 1000,
            "passed_maximum_altitude_offset": 2500,
        }
        self.handoff = Runtime(entry_guidance_function_source("entry_team_handoff_reason"))
        self.rate_limit = Runtime(entry_guidance_function_source("entry_handoff_rate_limit"))

    def reason(self, distance, closest, altitude, speed, vertical_speed, elapsed):
        return self.handoff.call(
            "entry_team_handoff_reason",
            distance, closest, altitude, 25072, speed, vertical_speed, elapsed, self.config,
        )

    def test_flight_252_near_gate_state_hands_off_after_short_dwell(self):
        self.assertEqual(self.reason(894, 894, 26393, 1246, -9.1, 0.3), "gate")
        self.assertEqual(self.reason(894, 894, 26393, 1246, -9.1, 0.1), "")

    def test_climbing_too_fast_does_not_capture_primary_gate(self):
        self.assertEqual(self.reason(1000, 1000, 25500, 1200, 11, 1), "")

    def test_passed_gate_and_below_interface_are_independent_fallbacks(self):
        self.assertEqual(self.reason(6200, 4900, 27000, 1400, 50, 0), "passed_gate")
        self.assertEqual(self.reason(20000, 9000, 24000, 1400, -50, 0), "below_interface")

    def test_post_handoff_commands_are_rate_limited_from_entry_command(self):
        self.assertAlmostEqual(self.rate_limit.call("entry_handoff_rate_limit", 10.8, 20, 4, 0.75), 13.8)
        self.assertAlmostEqual(self.rate_limit.call("entry_handoff_rate_limit", -30, 40, 4, 3), -18)
        self.assertAlmostEqual(self.rate_limit.call("entry_handoff_rate_limit", 10.8, 5, 4, 0.75), 7.8)


class ModelTest(unittest.TestCase):
    def test_all_stock_bodies_and_primary_constants_exist(self):
        self.assertEqual(len(STOCK_BODIES), 17)
        self.assertEqual(stock_body("Kerbin").radius, 600_000)
        self.assertAlmostEqual(stock_body("Minmus").mu, 1.7658e9)
        self.assertEqual(stock_body("the Mun").radius, 200_000)

    def test_poseidon_craft_shape_and_propulsion_counts(self):
        craft = parse_craft(ROOT / "Poseidon SSTO Block 2.craft")
        self.assertEqual(craft.name, "Poseidon SSTO Block 2")
        self.assertEqual(craft.version, "1.12.5")
        self.assertEqual(craft.part_count, 117)
        self.assertEqual(craft.rapier_count, 4)
        self.assertEqual(craft.nerv_count, 2)
        self.assertEqual(craft.vacuum_propulsion("RAPIER"), (4, 720.0, 305.0))
        self.assertEqual(craft.vacuum_propulsion("nuclearEngine"), (2, 120.0, 800.0))
        self.assertEqual(craft.vacuum_propellants("nuclearEngine"), ("LiquidFuel",))
        self.assertEqual(craft.resource_amount("LiquidFuel"), 5560.0)
        self.assertEqual(craft.resource_amount("Oxidizer"), 1320.0)
        self.assertAlmostEqual(craft.resource_mass_t("LiquidFuel"), 27.8)
        self.assertAlmostEqual(craft.resource_mass_t("Oxidizer"), 6.6)
        self.assertEqual(craft.reaction_wheel_count, 4)
        self.assertTrue(craft.box_inertia(60).finite())

    def test_pos5_nerv_hosts_expose_liquid_fuel_only(self):
        host = Pos5Host(
            ROOT,
            mass_t=47.3644599914551,
            dry_mass_t=None,
            liquid_fuel_units=1054.6846321002151,
            oxidizer_units=309.0577057037016,
        )
        self.assertEqual(host.nerv_propellants, ("LiquidFuel",))
        self.assertEqual(host.fuel_resource.amount, 1054.6846321002151)
        self.assertAlmostEqual(host.oxidizer_resource.amount, 309.0577057037016)
        self.assertAlmostEqual(host.vehicle.dry_mass_t, 42.09103683095402)
        for engine in host.nerv_engines:
            self.assertEqual([resource.name for resource in engine.resources], ["LiquidFuel"])
            self.assertFalse(engine.flameout)

    def test_far_table_four_dimensional_interpolation(self):
        rows = []
        for altitude in (0.0, 1000.0):
            for speed in (0.0, 100.0):
                for aoa in (0.0, 10.0):
                    for bank in (0.0, 20.0):
                        rows.append({
                            "configuration": "clean",
                            "altitude_m": altitude,
                            "speed_mps": speed,
                            "aoa_deg": aoa,
                            "bank_deg": bank,
                            "force_right_kn": altitude / 100,
                            "force_top_kn": speed / 10,
                            "force_forward_kn": aoa + bank / 4,
                        })
        force = FARTable(rows).local_force(500, 50, 5, bank=10)
        self.assertEqual(force, Vec(5, 5, 7.5))

    def test_far_table_fills_only_incomplete_landing_slices(self):
        rows = []
        for altitude in (0.0, 1000.0):
            for speed in (100.0, 200.0):
                for aoa in (0.0, 10.0):
                    u, v, w = altitude / 1000, speed / 100, aoa / 10
                    forces = {
                        "clean": Vec(1 + u, 2 + v, 3 + w),
                        "airbrake": Vec(4 + v, 3 + w, 1 + u),
                        "gear": Vec(2 + w, 5 + u, 4 + v),
                    }
                    for configuration, force in forces.items():
                        rows.append({
                            "configuration": configuration,
                            "altitude_m": altitude,
                            "speed_mps": speed,
                            "aoa_deg": aoa,
                            "bank_deg": 0.0,
                            "force_right_kn": force.x,
                            "force_top_kn": force.y,
                            "force_forward_kn": force.z,
                        })
        # Completed sea-level slices establish a non-additive blend.
        for speed in (100.0, 200.0):
            for aoa in (0.0, 10.0):
                u, v, w = 0, speed / 100, aoa / 10
                clean = Vec(1 + u, 2 + v, 3 + w)
                airbrake = Vec(4 + v, 3 + w, 1 + u)
                gear = Vec(2 + w, 5 + u, 4 + v)
                landing = clean * 0.2 + airbrake * 1.1 - gear * 0.3
                rows.append({
                    "configuration": "landing",
                    "altitude_m": 0.0,
                    "speed_mps": speed,
                    "aoa_deg": aoa,
                    "bank_deg": 0.0,
                    "force_right_kn": landing.x,
                    "force_top_kn": landing.y,
                    "force_forward_kn": landing.z,
                })
        # A partial slice must not override the extrapolated value with zero.
        rows.append({
            "configuration": "landing",
            "altitude_m": 1000.0,
            "speed_mps": 100.0,
            "aoa_deg": 0.0,
            "bank_deg": 0.0,
            "force_right_kn": 0.0,
            "force_top_kn": 0.0,
            "force_forward_kn": 0.0,
        })
        table = FARTable(rows)
        self.assertEqual(table.extrapolated_samples, 4)
        for actual, expected in (
            (table.local_force(0, 100, 0, configuration="landing"), Vec(5.1, 2.4, 0.2)),
            (table.local_force(1000, 200, 10, configuration="landing"), Vec(6.1, 3.4, 1.2)),
        ):
            self.assertAlmostEqual(actual.x, expected.x)
            self.assertAlmostEqual(actual.y, expected.y)
            self.assertAlmostEqual(actual.z, expected.z)

    def test_engine_pressure_curves_interpolate_and_aggregate_mass_flow(self):
        rows = []
        for uid in ("1", "2"):
            rows.extend((
                {"uid": uid, "name": "nuclearEngine", "mode": "single", "pressure_atm": 0,
                 "possible_thrust_kn": 60, "isp_s": 800},
                {"uid": uid, "name": "nuclearEngine", "mode": "single", "pressure_atm": 1,
                 "possible_thrust_kn": 30, "isp_s": 400},
            ))
        performance = EngineTable(rows).performance(0.5, engine_names={"nuclearEngine"})
        self.assertEqual(performance.engines, 2)
        self.assertAlmostEqual(performance.thrust_kn, 90)
        self.assertGreater(performance.effective_isp_s, 400)
        self.assertLess(performance.effective_isp_s, 800)
        self.assertGreater(performance.mass_flow_t_s, 0)

    def test_orbit_and_reaction_wheel_attitude_are_dynamic(self):
        body = stock_body("Mun")
        radius = body.radius + 15_000
        speed = math.sqrt(body.mu / radius)
        vehicle = VehicleModel(dry_mass_t=45, thrust_kn=0)
        state = VehicleState(Vec(radius, 0, 0), Vec(0, speed, 0), 60, Vec(0, 1, 0), Vec(0, 0, 1))
        simulator = PhysicsSimulator(body, vehicle=vehicle, dt=0.02)
        for _ in range(30_000):
            simulator.step(state)
        self.assertFalse(state.crashed)
        self.assertLess(abs(state.position.mag - radius), 10)

        state = VehicleState(Vec(radius, 0, 0), Vec(0, speed, 0), 60, Vec(1, 0, 0), Vec(0, 0, 1))
        simulator = PhysicsSimulator(body, dt=0.02)
        for _ in range(3_000):
            simulator._attitude_step(state, FlightCommand(target_direction=Vec(0, 1, 0)))
        self.assertLess(angle(state.forward, Vec(0, 1, 0)), 0.25)
        self.assertLess(state.angular_velocity.mag, math.radians(0.25))

    def test_continuous_safety_invariants_flag_q12_and_bad_throttle(self):
        body = stock_body("Kerbin")
        state = VehicleState(
            Vec(body.radius + 1_000, 0, 0), Vec(0, 500, 0), 60,
            Vec(0, 1, 0), Vec(0, 0, 1),
        )
        simulator = PhysicsSimulator(body, terrain=SphericalTerrain(), dt=0.02)
        simulator.step(state, FlightCommand(throttle=1.2, target_direction=state.forward))
        self.assertIn("dynamic_pressure_limit", state.safety_violations)
        self.assertIn("throttle_command_out_of_bounds", state.safety_violations)

    def test_nerv_burn_uses_liquid_fuel_and_preserves_oxidizer(self):
        body = stock_body("Minmus")
        dry_mass_t = 42.201
        state = VehicleState(
            Vec(body.radius + 10_000, 0, 0), Vec(0, 0, 0),
            dry_mass_t + 0.005, Vec(1, 0, 0), Vec(0, 0, 1),
            liquid_fuel_t=0.005,
            oxidizer_t=0.1,
        )
        vehicle = VehicleModel(dry_mass_t=dry_mass_t, thrust_kn=60, isp_s=1)
        simulator = PhysicsSimulator(body, vehicle=vehicle, terrain=SphericalTerrain(), dt=1.0)
        simulator.step(state, FlightCommand(throttle=1.0, target_direction=state.forward))
        self.assertAlmostEqual(state.liquid_fuel_t, 0.0)
        self.assertAlmostEqual(state.oxidizer_t, 0.1)
        self.assertAlmostEqual(state.mass_t, dry_mass_t)
        self.assertIn("propellant_exhausted", state.safety_violations)

    def test_rotating_surface_contact_uses_surface_relative_velocity(self):
        body = stock_body("Minmus")
        surface_position = Vec(body.radius, 0, 0)
        ground_velocity = cross(body.angular_velocity, surface_position)
        state = VehicleState(
            surface_position - Vec(0.01, 0, 0),
            ground_velocity - Vec(0.1, 0, 0),
            45,
            Vec(1, 0, 0),
            Vec(0, 0, 1),
        )
        simulator = PhysicsSimulator(body, terrain=SphericalTerrain(), dt=0.02)

        simulator.step(state)

        self.assertTrue(state.landed)
        self.assertFalse(state.crashed)
        corrected_ground_velocity = cross(body.angular_velocity, state.position)
        self.assertLess((state.velocity - corrected_ground_velocity).mag, 1e-9)

    def test_height_map_wrap_and_poles(self):
        terrain = HeightMapTerrain(2, 2, (0, 64, 128, 255), -100, 500)
        self.assertAlmostEqual(terrain.elevation(90, -180), -100)
        self.assertAlmostEqual(terrain.elevation(-90, 179), 500)
        self.assertEqual(terrain.elevation(0, 180), terrain.elevation(0, -180))

    def test_kerbin_uses_local_kittopia_heightmap_when_present(self):
        terrain = default_terrain(stock_body("Kerbin"), ROOT)
        expected = ROOT / "tools/flight-replay/assets/kerbin-height.png"
        self.assertEqual(terrain.__class__.__name__, "HeightMapTerrain" if expected.exists() else "SphericalTerrain")


class SourceAndScenarioTest(unittest.TestCase):
    def test_every_flight_entrypoint_pins_2000_ipu_and_logger_records_it(self):
        entrypoints = (
            "Script/POS.ks", "Script/POS1.ks", "Script/POS3.ks",
            "Script/POS4.ks", "Script/POS5.ks", "Script/POS6.ks", "Script/Boot/POS_BOOT.ks",
            "Script/Poseidon_SSTO/Poseidon_SSTO_Orbit_Main.ks",
            "Script/Poseidon_SSTO/Poseidon_SSTO_Reentry.ks",
            "Script/Poseidon_SSTO/Poseidon_SSTO_Vacuum_Landing.ks",
            "Script/Poseidon_SSTO/Poseidon_SSTO_Vacuum_Ascent.ks",
            "Script/Poseidon_SSTO/Poseidon_SSTO_Docking.ks",
            "Script/Poseidon_SSTO/Poseidon_SSTO_OM1.ks",
        )
        for relative in entrypoints:
            with self.subTest(entrypoint=relative):
                source = (ROOT / relative).read_text(encoding="utf-8-sig").lower()
                self.assertIn("set config:ipu to 2000.", source)
        logger = (ROOT / "Script/Libraries/Poseidon_SSTO/flight_log.ks").read_text(encoding="utf-8-sig")
        self.assertIn('"|ipu=" + CONFIG:IPU', logger)

    def test_calibrator_is_aero_only_and_covers_the_bank_axis(self):
        source = (ROOT / "Script/Tests/POS_Calibrate.ks").read_text(encoding="utf-8-sig")
        self.assertIn('hassuffix("AEROFORCEAT")', source)
        self.assertIn("this FAR bridge has no AEROFORCEAT suffix", source)
        self.assertIn("bank_deg", source)
        self.assertIn("calibration_relative_velocity", source)
        self.assertNotIn("engine", source.lower())

    def test_pdi_fallback_gate_uses_vertical_stopping_distance_and_is_logged(self):
        source = (ROOT / "Script/Libraries/Poseidon_SSTO/PDI/pdi_executive.ks").read_text(encoding="utf-8-sig")
        self.assertIn('local brake_distance is mission["stopping_distance"]', source)
        self.assertIn('flight_log_event("pdi_guidance_brake_gate"', source)
        self.assertNotIn('local brake_distance is surface_velocity:mag^2', source)

    def test_pdi_terminal_handoff_has_logged_powered_alignment_phase(self):
        executive = (ROOT / "Script/Libraries/Poseidon_SSTO/PDI/pdi_executive.ks").read_text(encoding="utf-8-sig")
        logger = (ROOT / "Script/Libraries/Poseidon_SSTO/flight_log.ks").read_text(encoding="utf-8-sig")
        self.assertIn('vacuum_phase(mission,"vacuum_terminal_align"', executive)
        self.assertIn('pdi_config["handover_altitude"]+pdi_config["handover_altitude_margin"]', executive)
        self.assertIn('horizontal_speed < pdi_config["handover_horizontal_speed"]', executive)
        self.assertNotIn('pdi_config["handover_altitude"]*1.6', executive)
        self.assertIn('flight_log_event("pdi_terminal_capture"', executive)
        self.assertIn('flight_log_event("pdi_terminal_alignment_ready"', executive)
        self.assertIn('vacuum_command(mission,surface_up,terminal_throttle)', executive)
        self.assertEqual(executive.count('if steering_command:mag < 0.01 { set steering_command to surface_up. }'), 1)
        self.assertIn('"guidance_failures","alignment_error",', logger)
        self.assertIn('"terminal_hold_height","terminal_descent_committed"', logger)
        self.assertIn('flight_log_event("pdi_terminal_descent_commit"', logger)
        self.assertIn("global POS_LOG_SCHEMA_VERSION is 39.", logger)
        self.assertIn("terminal_preflare_pitch_floor_fraction", logger)
        self.assertIn("vacuum_ascent_phase", logger)
        self.assertIn('function flight_log_capture_vacuum_ascent', logger)

    def test_pdi_display_counts_down_the_active_command_and_labels_terminal_guidance(self):
        executive = (ROOT / "Script/Libraries/Poseidon_SSTO/PDI/pdi_executive.ks").read_text(encoding="utf-8-sig")
        self.assertIn('mission["command"]:haskey("tgo")', executive)
        self.assertIn('mission["command"]["tgo"]-command_elapsed', executive)
        self.assertIn('set tgo_status to " | Tgo terminal guidance".', executive)

    def test_kerboscript_tree_has_no_structural_errors(self):
        paths, findings = audit_tree(ROOT)
        self.assertGreater(len(paths), 20)
        errors = [finding for finding in findings if finding.severity == "error"]
        self.assertEqual(errors, [])

    def test_source_audit_rejects_writes_to_read_only_kos_builtins(self):
        source = """// set altitude to 3. must stay ignored
print ship:altitude.
print ALTITUDE + alt:radar.
local flight_altitude is ship:altitude.
set altitude to 3.
local ALT is 4.
set ship:altitude to 5.
"""
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "bad.ks"
            path.write_text(source)
            findings = audit_file(path, Path(directory))

        builtin_errors = [finding for finding in findings if "read-only kOS" in finding.message]
        self.assertEqual([(finding.line, finding.message) for finding in builtin_errors], [
            (5, "variable name 'altitude' clobbers read-only kOS built-in 'ALTITUDE'"),
            (6, "variable name 'ALT' clobbers read-only kOS built-in 'ALT'"),
            (7, "cannot write read-only kOS suffix 'SHIP:ALTITUDE'"),
        ])

    def test_source_audit_checks_builtin_functions_and_all_binding_positions(self):
        self.assertIn("PATH", BUILTIN_FUNCTIONS)
        self.assertIn("WAYPOINT", BUILTIN_FUNCTIONS)
        self.assertIn("TARGET", BUILTIN_BOUND_VARIABLES)
        source = """function collision_example {
    parameter first_value, path, last_value.
    local target is 1.
    for waypoint in list("PATH", 1) { print waypoint. }
}
function transfer { }
set keep_value to 1, path to 2.
lock steering to heading(90,0).
lock char to 1.
"""
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "bindings.ks"
            path.write_text(source)
            findings = audit_file(path, Path(directory))

        collisions = [finding for finding in findings if "clobbers" in finding.message]
        self.assertEqual(
            [(finding.line, finding.message) for finding in collisions],
            [
                (2, "variable name 'path' clobbers kOS built-in function 'PATH'"),
                (3, "variable name 'target' clobbers kOS built-in variable 'TARGET'"),
                (4, "variable name 'waypoint' clobbers kOS built-in function 'WAYPOINT'"),
                (6, "variable name 'transfer' clobbers kOS built-in function 'TRANSFER'"),
                (7, "variable name 'path' clobbers kOS built-in function 'PATH'"),
                (9, "variable name 'char' clobbers kOS built-in function 'CHAR'"),
            ],
        )

    def test_source_audit_ignores_builtin_uses_strings_comments_and_suffixes(self):
        source = '''
// local path is should not be treated as a binding.
function safe_names {
    local path_result is path("0:/flight.log").
    local waypoint_label is "WAYPOINT".
    print waypoint("Kerbin", 1, 2).
    set ship:control:fore to 0.
}
'''
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "safe.ks"
            path.write_text(source)
            findings = audit_file(path, Path(directory))
        self.assertFalse([finding for finding in findings if "clobbers" in finding.message])

    def test_terrain_path_advance_uses_non_builtin_state_name(self):
        terrain_path = ROOT / "Script/Libraries/Poseidon_SSTO/terrain_navigation.ks"
        terrain_source = terrain_path.read_text(encoding="utf-8-sig")
        self.assertRegex(
            terrain_source,
            r"function terrain_path_advance\s*\{\s*parameter terrain_path_state, navigation_config\.",
        )
        for path in (terrain_path, ROOT / "Script/Libraries/Poseidon_SSTO/flight_log.ks"):
            findings = audit_file(path, ROOT / "Script")
            collisions = [finding for finding in findings if "clobbers" in finding.message]
            self.assertEqual(collisions, [], path.name)

    def test_source_audit_rejects_function_existence_checks_across_libraries(self):
        with tempfile.TemporaryDirectory() as directory:
            script = Path(directory) / "Script"
            script.mkdir()
            (script / "logger.ks").write_text(
                "function flight_log_event { parameter event_name, detail. }\n")
            caller = script / "craft.ks"
            caller.write_text(
                'if true and defined FLIGHT_LOG_EVENT { flight_log_event("failure", "engine"). }\n')
            _, findings = audit_tree(directory)
        errors = [finding for finding in findings if finding.severity == "error"]
        self.assertEqual(len(errors), 1)
        self.assertEqual(errors[0].path, caller)
        self.assertEqual(errors[0].line, 1)
        self.assertIn("DEFINED targets function 'FLIGHT_LOG_EVENT'", errors[0].message)

    def test_source_audit_checks_parenthesized_defined_function(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "craft.ks"
            path.write_text(
                "function recovery_apply_limits { }\n"
                "if defined(recovery_apply_limits) { recovery_apply_limits(). }\n")
            findings = audit_file(path, Path(directory))
        errors = [finding for finding in findings if finding.severity == "error"]
        self.assertEqual(len(errors), 1)
        self.assertEqual(errors[0].line, 2)

    def test_source_audit_accepts_variable_guards_and_explicit_logger_calls(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "craft.ks"
            path.write_text(
                "function flight_log_event { parameter event_name, detail. }\n"
                "// if defined flight_log_event { }\n"
                'print "defined flight_log_event".\n'
                'if defined recovery_engines { flight_log_event("failure", "engine"). }\n')
            findings = audit_file(path, Path(directory))
        self.assertFalse([finding for finding in findings if finding.severity == "error"])

    def test_source_audit_accepts_reads_and_writable_suffixes(self):
        source = """print ship:altitude.
print altitude.
set ship:control:fore to 0.
set target to vessel("Target").
local landing_altitude is ship:altitude.
"""
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "valid.ks"
            path.write_text(source)
            findings = audit_file(path, Path(directory))

        self.assertFalse([finding for finding in findings if "read-only kOS" in finding.message])

    def test_nominal_mun_pdi_passes_with_2000_ipu_profile(self):
        result = nominal_mun_pdi(ipu=2000, dt=0.02)
        self.assertTrue(result.passed, result)
        self.assertGreater(result.guidance_opcodes, 2000)
        self.assertGreater(result.guidance_physics_ticks, 1)
        self.assertGreater(result.guidance_elapsed_s, 0)
        self.assertEqual(result.aero_model, "AnalyticAero")


class FlightFixtureTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.flights = load_fixture_flights(FIXTURES)

    def test_manifest_and_all_csvs_are_structurally_valid(self):
        self.assertEqual(len(self.flights), 10)
        for item, trace in self.flights:
            with self.subTest(flight=item["directory"]):
                self.assertEqual(trace.validate(), [])
                matching = trace.events_named(item["required_event"])
                self.assertTrue(matching)
                self.assertTrue(any(item["required_detail"] in event.get("detail", "") for event in matching))

    def test_full_entry_reaches_stable_runway_stop(self):
        trace = next(trace for item, trace in self.flights if item["directory"] == "entry_full")
        steps = [row.get("step") for row in trace.rows]
        phases = [row.get("terminal_phase") for row in trace.rows]
        self.assertIn("reentry_low", steps)
        self.assertIn("TEAM", steps)
        self.assertIn("landing", steps)
        self.assertIn("reposition", phases)
        self.assertIn("base", phases)
        self.assertIn("final", phases)
        self.assertEqual(trace.rows[-1]["vessel_status"], "LANDED")
        self.assertTrue(trace.rows[-1]["terminal_landing_stable"].lower() == "true")
        self.assertLess(number(trace.rows[-1], "airspeed"), 3)

    def test_minmus_failures_remain_classified_as_known_evidence(self):
        for item, trace in self.flights:
            if item["mission"] != "vacuum_landing":
                continue
            with self.subTest(flight=item["directory"]):
                event, reason = trace.last_failure()
                self.assertEqual(event, "pdi_fallback")
                self.assertIn(reason, {"stale_or_diverged_guidance", "post_deorbit_solution_unavailable"})

    def test_flight_59_seed_reproduces_bounded_iteration_limit(self):
        trace = next(trace for item, trace in self.flights if item.get("primary_reproduction_seed"))
        result = reproduce_logged_pdi(trace, ipu=2000)
        self.assertTrue(result["valid"])
        self.assertFalse(result["converged"])
        self.assertEqual(result["reason"], "iteration_limit")
        self.assertEqual(result["iterations"], 80)
        self.assertGreater(result["physics_ticks"], 1)


if __name__ == "__main__":
    unittest.main()
