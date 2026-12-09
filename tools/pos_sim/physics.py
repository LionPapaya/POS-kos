"""Deterministic 0.02-second translational and rotational truth model."""

from dataclasses import dataclass, field
import math
from typing import Optional

from .aero import AeroResult, default_aero
from .math3d import ZERO, Vec, angle, clamp, cross, dot, orthonormalize
from .terrain import altitude_above_terrain, default_terrain


G0 = 9.80665


@dataclass(frozen=True)
class VehicleModel:
    name: str = "Poseidon SSTO Block 2"
    dry_mass_t: float = 40.0
    thrust_kn: float = 120.0
    isp_s: float = 800.0
    reaction_wheel_torque_knm: float = 45.0
    inertia_t_m2: Vec = Vec(3_200.0, 4_000.0, 1_100.0)
    throttle_time_constant_s: float = 0.25
    maximum_turn_rate_deg_s: float = 12.0
    maximum_dynamic_pressure_kpa: float = 12.0
    crash_vertical_speed_m_s: float = 8.0


@dataclass
class VehicleState:
    position: Vec
    velocity: Vec
    mass_t: float
    forward: Vec
    top: Vec
    angular_velocity: Vec = ZERO
    throttle: float = 0.0
    time: float = 0.0
    crashed: bool = False
    landed: bool = False
    maximum_q_kpa: float = 0.0
    minimum_clearance_m: float = math.inf
    safety_violations: set = field(default_factory=set)
    # When present, this is the NERV-burnable LiquidFuel inventory, separate
    # from total mass. Oxidizer is tracked for mass/accounting but is not a
    # NERV propellant.
    liquid_fuel_t: Optional[float] = None
    oxidizer_t: float = 0.0

    def __post_init__(self):
        self.forward, self.top, _ = orthonormalize(self.forward, self.top)


@dataclass(frozen=True)
class FlightCommand:
    throttle: float = 0.0
    target_direction: Vec = None
    reaction_wheels: bool = True
    aero_configuration: str = "clean"


@dataclass(frozen=True)
class StepResult:
    acceleration: Vec
    thrust_force: Vec
    aero: AeroResult
    clearance_m: float
    attitude_error_deg: float


class PhysicsSimulator:
    """Independent physics model; it never calls the production flight logger."""

    def __init__(self, body, vehicle=None, aero=None, terrain=None, dt=0.02):
        self.body = body
        self.vehicle = vehicle or VehicleModel()
        self.aero = aero or default_aero(body)
        self.terrain = terrain or default_terrain(body)
        self.dt = float(dt)
        self.last_contact = None
        if self.dt <= 0:
            raise ValueError("physics dt must be positive")

    def _attitude_step(self, state, command):
        target = command.target_direction.normalized if command.target_direction is not None else state.forward
        error_deg = angle(state.forward, target)
        mean_inertia = (self.vehicle.inertia_t_m2.x + self.vehicle.inertia_t_m2.y + self.vehicle.inertia_t_m2.z) / 3
        if not command.reaction_wheels:
            torque = ZERO
        else:
            axis = cross(state.forward, target)
            if axis.mag < 1e-8:
                # With no pointing error, the controller still has to remove
                # residual angular rate instead of coasting through the
                # target.  For the exact anti-parallel case any top axis is a
                # valid deterministic turn direction.
                axis = state.top if error_deg > 90 else ZERO
            else:
                axis = axis.normalized
            maximum_acceleration = self.vehicle.reaction_wheel_torque_knm / max(1e-9, mean_inertia)
            stopping_rate = math.sqrt(max(0.0, 2 * maximum_acceleration * math.radians(error_deg)))
            desired_rate = min(
                math.radians(self.vehicle.maximum_turn_rate_deg_s),
                math.radians(error_deg * 1.5),
                stopping_rate,
            )
            target_rate = axis * desired_rate
            requested_torque = (target_rate - state.angular_velocity) * (mean_inertia / 0.20)
            if requested_torque.mag > self.vehicle.reaction_wheel_torque_knm:
                requested_torque = requested_torque.normalized * self.vehicle.reaction_wheel_torque_knm
            torque = requested_torque
        angular_acceleration = torque / max(1e-9, mean_inertia)
        state.angular_velocity = state.angular_velocity + angular_acceleration * self.dt
        turn = state.angular_velocity.mag * self.dt
        if turn:
            state.forward = state.forward.rotate(state.angular_velocity, turn)
            state.top = state.top.rotate(state.angular_velocity, turn)
            state.forward, state.top, _ = orthonormalize(state.forward, state.top)
        return error_deg

    def step(self, state, command=FlightCommand()):
        if state.crashed:
            return StepResult(ZERO, ZERO, AeroResult(ZERO, 0, 0, 0), state.minimum_clearance_m, 0)
        attitude_error = self._attitude_step(state, command)
        if not math.isfinite(command.throttle):
            state.safety_violations.add("non_finite_throttle_command")
            target_throttle = 0.0
        else:
            if command.throttle < 0 or command.throttle > 1:
                state.safety_violations.add("throttle_command_out_of_bounds")
            target_throttle = clamp(command.throttle, 0.0, 1.0)
        response = 1.0 if self.vehicle.throttle_time_constant_s <= 0 else min(1.0, self.dt / self.vehicle.throttle_time_constant_s)
        state.throttle += (target_throttle - state.throttle) * response
        available_propellant_t = (
            max(0.0, state.liquid_fuel_t)
            if state.liquid_fuel_t is not None
            else max(0.0, state.mass_t - self.vehicle.dry_mass_t)
        )
        if available_propellant_t <= 0 or state.mass_t <= self.vehicle.dry_mass_t:
            state.throttle = 0.0

        radius = state.position.mag
        altitude = radius - self.body.radius
        gravity = -self.body.mu * state.position / max(1.0, radius ** 3)
        atmospheric_velocity = cross(self.body.angular_velocity, state.position)
        air_velocity = state.velocity - atmospheric_velocity
        aero = self.aero.evaluate(
            self.body, altitude, air_velocity, state.forward, state.top,
            configuration=command.aero_configuration,
        )
        state.maximum_q_kpa = max(state.maximum_q_kpa, aero.dynamic_pressure_kpa)
        if aero.dynamic_pressure_kpa > self.vehicle.maximum_dynamic_pressure_kpa:
            state.safety_violations.add("dynamic_pressure_limit")

        thrust_magnitude = self.vehicle.thrust_kn * state.throttle
        if thrust_magnitude and available_propellant_t > 0:
            # Limit the final physics tick to the fuel actually in the tank.
            # NERV flow is LiquidFuel mass flow only; Oxidizer is untouched.
            requested_flow_t_s = thrust_magnitude / (self.vehicle.isp_s * G0)
            max_flow_t_s = available_propellant_t / self.dt
            if requested_flow_t_s > max_flow_t_s:
                thrust_magnitude *= max_flow_t_s / requested_flow_t_s
        thrust_force = state.forward * thrust_magnitude
        acceleration = gravity + (thrust_force + aero.force) / max(1e-9, state.mass_t)
        if not acceleration.finite():
            state.safety_violations.add("non_finite_dynamics")
            state.crashed = True
            return StepResult(acceleration, thrust_force, aero, state.minimum_clearance_m, attitude_error)
        state.velocity += acceleration * self.dt
        state.position += state.velocity * self.dt
        if thrust_magnitude:
            flow_t_s = thrust_magnitude / (self.vehicle.isp_s * G0)
            consumed_t = min(available_propellant_t, flow_t_s * self.dt)
            state.mass_t = max(self.vehicle.dry_mass_t, state.mass_t - consumed_t)
            if state.liquid_fuel_t is not None:
                state.liquid_fuel_t = max(0.0, state.liquid_fuel_t - consumed_t)
                if state.liquid_fuel_t <= 1e-12:
                    state.liquid_fuel_t = 0.0
            if state.mass_t <= self.vehicle.dry_mass_t or (
                state.liquid_fuel_t is not None and state.liquid_fuel_t <= 1e-12
            ):
                state.safety_violations.add("propellant_exhausted")
        state.time += self.dt

        clearance = altitude_above_terrain(state.position, self.body, self.terrain, state.time)
        state.minimum_clearance_m = min(state.minimum_clearance_m, clearance)
        if self.body.solid and clearance < 0:
            state.safety_violations.add("terrain_contact")
            # The height sample is already represented by the negative
            # clearance, so move the vehicle radially back to the surface.
            up = state.position.normalized
            state.position -= up * clearance
            # Contact limits are expressed in the body's rotating surface
            # frame.  Using inertial velocity here made a motionless vehicle
            # on Minmus appear to slide at roughly 9 m/s and prevented the
            # simulator from ever reporting LANDED.
            ground_velocity = cross(self.body.angular_velocity, state.position)
            contact_velocity = state.velocity - ground_velocity
            vertical_speed = dot(contact_velocity, up)
            self.last_contact = {
                "ut": state.time,
                "vertical_speed_m_s": vertical_speed,
                "surface_speed_m_s": contact_velocity.mag,
                "horizontal_speed_m_s": math.sqrt(max(0.0, contact_velocity.mag ** 2 - vertical_speed ** 2)),
            }
            if vertical_speed < -self.vehicle.crash_vertical_speed_m_s:
                state.crashed = True
            if vertical_speed < 0:
                contact_velocity -= up * vertical_speed
            if contact_velocity.mag < 0.5 and not state.crashed:
                state.landed = True
                contact_velocity = ZERO
            state.velocity = ground_velocity + contact_velocity
            clearance = 0.0
        return StepResult(acceleration, thrust_force, aero, clearance, attitude_error)

    def coast_tick(self, state):
        """Callback suitable for OpcodeScheduler while the CPU is busy."""
        self.step(state, FlightCommand())

    def run(self, state, command_provider, duration, sample_every=0.5):
        samples = []
        next_sample = state.time
        final_time = state.time + duration
        while state.time + self.dt / 2 < final_time and not state.crashed:
            result = self.step(state, command_provider(state))
            if state.time >= next_sample:
                samples.append((state.time, state.position, state.velocity, state.mass_t, result))
                next_sample += sample_every
        return samples
