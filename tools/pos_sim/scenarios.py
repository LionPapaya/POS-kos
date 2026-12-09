"""End-to-end scenarios coupling real .ks guidance to independent physics."""

from dataclasses import asdict, dataclass
import hashlib
import math
import traceback
from pathlib import Path

from .bodies import default_body
from .kos_runtime import Runtime
from .math3d import Vec
from .physics import FlightCommand, PhysicsSimulator, VehicleModel, VehicleState
from .kos_script_runtime import ScriptRuntime
from .pos5_host import (
    POS5_MINMUS_START_LIQUID_FUEL_UNITS,
    POS5_MINMUS_START_MASS_T,
    POS5_MINMUS_START_MONOPROPELLANT_UNITS,
    POS5_MINMUS_START_OXIDIZER_UNITS,
    Pos5Host,
)


REPOSITORY_ROOT = Path(__file__).resolve().parents[2]
PDI_LIBRARY = REPOSITORY_ROOT / "Script" / "Libraries" / "Poseidon_SSTO" / "PDI"

def load_pdi_runtime():
    source = (PDI_LIBRARY / "pdi_guidance.ks").read_text(encoding="utf-8-sig")
    source += "\n" + (PDI_LIBRARY / "pdi_terminal.ks").read_text(encoding="utf-8-sig")
    return Runtime(source)


@dataclass(frozen=True)
class ScenarioResult:
    name: str
    passed: bool
    reason: str
    position_error_m: float
    velocity_error_m_s: float
    final_mass_t: float
    minimum_clearance_m: float
    maximum_q_kpa: float
    maximum_attitude_error_deg: float
    guidance_opcodes: int
    guidance_physics_ticks: int
    guidance_elapsed_s: float
    aero_model: str
    terrain_model: str
    safety_violations: tuple

    def to_dict(self):
        return asdict(self)


def nominal_mun_pdi(ipu=2000, dt=0.02):
    """Plan during coast, then fly real PDI output through independent physics."""
    kos = load_pdi_runtime()
    config = kos.call("pdi_defaults")
    body = default_body("Mun", REPOSITORY_ROOT)
    initial = {
        "r": Vec(215_000, 0, 0),
        "v": Vec(-25, 530, 0),
        "mass": 60.0,
        "ut": 0.0,
    }
    target = {
        "r": Vec(math.cos(math.radians(20)), math.sin(math.radians(20)), 0) * 200_500,
        "omega": 0.0,
        "ut": 0.0,
        "vs": -3.0,
    }
    ignition_time = 10.0
    projected = kos.call(
        "pdi_coast", initial["r"], initial["v"], ignition_time, body.mu, 96,
    )
    ignition_state = {
        "r": projected["r"],
        "v": projected["v"],
        "mass": initial["mass"],
        "ut": ignition_time,
    }
    pdi_vehicle = {
        "thrust": 240.0,
        "ve": 800.0 * 9.80665,
        "mu": body.mu,
        "radius": body.radius,
        "reserve_mass": 45.0,
    }
    vehicle = VehicleModel(
        dry_mass_t=45.0,
        thrust_kn=240.0,
        isp_s=800.0,
        reaction_wheel_torque_knm=45.0,
        inertia_t_m2=Vec(3_200, 4_000, 1_100),
        throttle_time_constant_s=0.0,
    )
    state = VehicleState(
        position=initial["r"],
        velocity=initial["v"],
        mass_t=initial["mass"],
        forward=initial["v"].normalized,
        top=Vec(0, 0, 1),
    )
    simulator = PhysicsSimulator(body, vehicle=vehicle, dt=dt)
    solution, profile = kos.call_timed(
        "pdi_solve", ignition_state, target, pdi_vehicle, config,
        ipu=ipu, tick_seconds=dt,
        on_tick=lambda _duration: simulator.coast_tick(state),
    )
    if not solution["converged"]:
        return ScenarioResult(
            "nominal_mun_pdi", False, solution["reason"], math.inf, math.inf,
            state.mass_t, state.minimum_clearance_m, state.maximum_q_kpa, 180,
            profile.total_opcodes, profile.physics_updates, profile.elapsed_time,
            simulator.aero.__class__.__name__, simulator.terrain.__class__.__name__,
            tuple(sorted(state.safety_violations)),
        )

    # Planning consumes real physics ticks, but the solved state is projected
    # to a future ignition just as pdi_future_state() is in POS.  Coast out the
    # remainder of that lead time before applying the command.
    while state.time + dt / 2 < ignition_time and not state.crashed:
        simulator.coast_tick(state)

    def desired_direction(elapsed_seconds):
        return (solution["lambda"] + solution["lambda_dot"] * (elapsed_seconds - solution["jol"])).normalized

    # The executive aligns before ignition. Start this burn aligned, then let
    # the reaction-wheel model follow the changing tangent steering law.
    state.forward = desired_direction(0.0)
    state.top = Vec(0, 0, 1)
    maximum_attitude_error = 0.0
    arrival_time = ignition_time + solution["tgo"]
    while state.time + dt / 2 < arrival_time and not state.crashed:
        elapsed = state.time - ignition_time
        direction = desired_direction(elapsed)
        result = simulator.step(state, FlightCommand(solution["command_throttle"], direction, True))
        maximum_attitude_error = max(maximum_attitude_error, result.attitude_error_deg)

    arrival = kos.call("pdi_target_at", target, arrival_time)
    position_error = (state.position - arrival["r"]).mag
    velocity_error = (state.velocity - arrival["v"]).mag
    passed = (
        not state.crashed
        and not state.safety_violations
        and position_error < 500
        and velocity_error < 3.5
        and state.mass_t > pdi_vehicle["reserve_mass"]
    )
    reason = "ok" if passed else "truth_model_endpoint_outside_tolerance"
    return ScenarioResult(
        "nominal_mun_pdi", passed, reason, position_error, velocity_error,
        state.mass_t, state.minimum_clearance_m, state.maximum_q_kpa,
        maximum_attitude_error, profile.total_opcodes, profile.physics_updates,
        profile.elapsed_time, simulator.aero.__class__.__name__,
        simulator.terrain.__class__.__name__, tuple(sorted(state.safety_violations)),
    )


def reproduce_logged_pdi(trace, ipu=2000, dt=0.02):
    """Run the actual solver from an explicitly approximate log seed."""
    kos = load_pdi_runtime()
    config = kos.call("pdi_defaults")
    config["planning_iterations"] = config["post_node_iterations"]
    state, target, vehicle = trace.vacuum_pdi_seed()
    solution, profile = kos.call_timed("pdi_solve", state, target, vehicle, config, ipu=ipu, tick_seconds=dt)
    return {
        "session": trace.session,
        "body": trace.body_name,
        "valid": solution["valid"],
        "converged": solution["converged"],
        "reason": solution["reason"],
        "iterations": solution.get("iterations", 0),
        "position_error_m": solution.get("position_error", math.inf),
        "velocity_error_m_s": solution.get("velocity_error", math.inf),
        "opcodes": profile.total_opcodes,
        "physics_ticks": profile.physics_updates,
        "elapsed_s": profile.elapsed_time,
        "seed_fidelity": "reconstructed_planar_from_flight_csv",
    }


def _event_value(events, name, key):
    matching = [event for event in events if event["event"] == name]
    if not matching:
        return None
    fields = {}
    for item in matching[-1]["detail"].split("|"):
        if "=" in item:
            field, value = item.split("=", 1)
            fields[field] = value
    return fields.get(key)


def minmus_pos5(
    ipu=2000,
    dt=0.02,
    orbit_altitude_m=16_750.0,
    mass_t=POS5_MINMUS_START_MASS_T,
    dry_mass_t=None,
    liquid_fuel_units=POS5_MINMUS_START_LIQUID_FUEL_UNITS,
    oxidizer_units=POS5_MINMUS_START_OXIDIZER_UNITS,
    trace_path=None,
    events_path=None,
    conditions=None,
):
    """Execute the real POS5 entrypoint from a circular Minmus orbit.

    The production logger is replaced by a passive observer, as required by
    the repository simulation contract.  Every other dependency loaded by
    POS5 is parsed and executed from the checked-in KerboScript source.
    """
    host = Pos5Host(
        REPOSITORY_ROOT,
        orbit_altitude_m=orbit_altitude_m,
        mass_t=mass_t,
        dry_mass_t=dry_mass_t,
        liquid_fuel_units=liquid_fuel_units,
        oxidizer_units=oxidizer_units,
        dt=dt,
        conditions=conditions,
    )
    initial_liquid_fuel_units = host.fuel_resource.amount
    initial_oxidizer_units = host.oxidizer_resource.amount
    modeled_non_liquid_fuel_mass_t = host.vehicle.dry_mass_t
    runtime = ScriptRuntime(REPOSITORY_ROOT, host)
    runtime_error = ""
    runtime_traceback = ""
    profile = None
    try:
        _, profile = runtime.run_path_timed("0:/POS5.ks", ipu=ipu, tick_seconds=dt)
    except Exception as exc:  # The report preserves the first actual host/runtime failure.
        runtime_error = f"{type(exc).__name__}: {exc}"
        runtime_traceback = traceback.format_exc()
        host.flight_log_event("sim_execution_error", runtime_error)
        profile = getattr(runtime, "last_profile", None)
    # Include the terminal state even if it falls between regular samples.
    host.record_sample(force=True)
    if trace_path is not None:
        host.write_trace(trace_path)
    if events_path is not None:
        host.write_events(events_path)

    completion_events = [
        event for event in host.events if event["event"] == "vacuum_landing_complete"
    ]
    completion = completion_events[-1] if completion_events else None
    success_text = _event_value(host.events, "vacuum_landing_complete", "success")
    success = str(success_text).lower() == "true"
    reason = _event_value(host.events, "vacuum_landing_complete", "reason")
    if not reason:
        reason = runtime_error or "script_did_not_emit_completion"
    phases = []
    for event in host.events:
        if event["event"] != "pdi_phase":
            continue
        phase = event["detail"].split("|", 1)[0].removeprefix("phase=")
        if not phases or phases[-1] != phase:
            phases.append(phase)
    required_sources = {
        "POS5.ks",
        "Poseidon_SSTO/Poseidon_SSTO_Vacuum_Landing.ks",
        "Libraries/Poseidon_SSTO/control.ks",
        "Libraries/Poseidon_SSTO/PDI/pdi_guidance.ks",
        "Libraries/Poseidon_SSTO/PDI/pdi_navigation.ks",
        "Libraries/Poseidon_SSTO/PDI/pdi_terminal.ks",
        "Libraries/Poseidon_SSTO/PDI/pdi_executive.ks",
    }
    loaded_sources = list(dict.fromkeys(runtime.loaded_paths))
    hashes = {}
    for relative in loaded_sources:
        path = REPOSITORY_ROOT / "Script" / relative
        hashes[relative] = hashlib.sha256(path.read_bytes()).hexdigest()
    execution_complete = (
        not runtime_error
        and completion is not None
        and required_sources.issubset(loaded_sources)
        and runtime.virtualized_paths == ["Libraries/Poseidon_SSTO/flight_log.ks"]
        and host.autoapproved_nodes >= 1
    )
    final_surface_velocity = host.ship.velocity.surface
    return {
        "passed": execution_complete and success,
        "execution_complete": execution_complete,
        "landing_success": success,
        "reason": reason,
        "runtime_error": runtime_error,
        "runtime_traceback": runtime_traceback,
        "conditions": asdict(host.conditions),
        "ipu": ipu,
        "physics_dt_s": dt,
        "aero_model": host.simulator.aero.__class__.__name__,
        "terrain_model": host.simulator.terrain.__class__.__name__,
        "body_parameters": asdict(host.body),
        "entrypoint": "0:/POS5.ks",
        "body": host.body.name,
        "initial_orbit_altitude_m": orbit_altitude_m,
        "initial_orbit_speed_m_s": math.hypot(host.conditions.radial_velocity_m_s,
            math.sqrt(host.body.mu / (host.body.radius + orbit_altitude_m)) * host.conditions.orbital_speed_scale),
        "installed_thrust_kn": host.vehicle.thrust_kn,
        "reaction_wheel_torque_knm": host.vehicle.reaction_wheel_torque_knm,
        "initial_mass_t": mass_t,
        "modeled_dry_mass_t": modeled_non_liquid_fuel_mass_t,
        "modeled_non_liquid_fuel_mass_t": modeled_non_liquid_fuel_mass_t,
        "initial_liquid_fuel_units": initial_liquid_fuel_units,
        "final_liquid_fuel_units": host.fuel_resource.amount,
        "initial_oxidizer_units": initial_oxidizer_units,
        "final_oxidizer_units": host.oxidizer_resource.amount,
        "craft_liquid_fuel_capacity_units": host.craft.resource_amount("LiquidFuel"),
        "craft_oxidizer_capacity_units": host.craft.resource_amount("Oxidizer"),
        "craft_liquid_fuel_capacity_mass_t": host.craft.resource_mass_t("LiquidFuel"),
        "craft_oxidizer_capacity_mass_t": host.craft.resource_mass_t("Oxidizer"),
        "calibrated_monopropellant_units": POS5_MINMUS_START_MONOPROPELLANT_UNITS,
        "nerv_propellants": list(host.nerv_propellants),
        "autoapproved_nodes": host.autoapproved_nodes,
        "phases": phases,
        "final_ut": host.state.time,
        "final_status": host.ship.status,
        "final_altitude_m": host.ship.altitude,
        "final_surface_speed_m_s": final_surface_velocity.mag,
        "final_vertical_speed_m_s": host.ship.verticalspeed,
        "final_mass_t": host.state.mass_t,
        "minimum_clearance_m": host.state.minimum_clearance_m,
        "maximum_q_kpa": host.state.maximum_q_kpa,
        "crashed": host.state.crashed,
        "last_contact": host.simulator.last_contact,
        "landed": host.state.landed,
        "safety_violations": sorted(host.state.safety_violations),
        "events": len(host.events),
        "samples": len(host.samples),
        "loaded_sources": loaded_sources,
        "source_sha256": hashes,
        "virtualized_sources": list(runtime.virtualized_paths),
        "guidance_opcodes": profile.total_opcodes if profile else 0,
        "guidance_physics_ticks": profile.physics_updates if profile else 0,
        "guidance_elapsed_s": profile.elapsed_time if profile else 0,
        "guidance_function_opcodes": profile.by_function if profile else {},
        "trace_path": str(trace_path) if trace_path is not None else "",
        "events_path": str(events_path) if events_path is not None else "",
    }
