"""Virtual KSP/kOS host used to execute POS5 against desktop physics."""

from __future__ import annotations

from dataclasses import dataclass
import csv
import math
from pathlib import Path

from .bodies import default_body
from .craft import STOCK_RESOURCE_DENSITIES_T_PER_UNIT, parse_craft
from .math3d import ZERO, Vec, angle, clamp, cross, dot
from .physics import FlightCommand, PhysicsSimulator, VehicleModel, VehicleState
from .pos5_conditions import ConstantElevationTerrain, ModelBoundaryReached, Pos5Conditions
from .terrain import altitude_above_terrain, latitude_longitude


# Repeatable POS5 Minmus start calibration: logged vehicle mass plus saved
# in-flight resource levels. See tools/pos_sim/README.md for provenance.
POS5_MINMUS_START_MASS_T = 47.3644599914551
POS5_MINMUS_START_LIQUID_FUEL_UNITS = 1054.6846321002151
POS5_MINMUS_START_OXIDIZER_UNITS = 309.0577057037016
POS5_MINMUS_START_MONOPROPELLANT_UNITS = 23.849009655951562


def _stumpff_c(z):
    if z > 1e-8:
        root = math.sqrt(z)
        return (1 - math.cos(root)) / z
    if z < -1e-8:
        root = math.sqrt(-z)
        return (math.cosh(root) - 1) / (-z)
    return 0.5 - z / 24 + z * z / 720


def _stumpff_s(z):
    if z > 1e-8:
        root = math.sqrt(z)
        return (root - math.sin(root)) / (root**3)
    if z < -1e-8:
        root = math.sqrt(-z)
        return (math.sinh(root) - root) / (root**3)
    return 1 / 6 - z / 120 + z * z / 5040


def propagate_kepler(position, velocity, duration, mu):
    """Universal-variable two-body propagation for host POSITIONAT calls."""
    duration = float(duration)
    if abs(duration) < 1e-12:
        return position, velocity
    radius_0 = position.mag
    speed_0_sq = dot(velocity, velocity)
    sqrt_mu = math.sqrt(mu)
    radial_term = dot(position, velocity) / sqrt_mu
    alpha = 2 / radius_0 - speed_0_sq / mu
    if alpha > 1e-10:
        period = 2 * math.pi / math.sqrt(mu * alpha**3)
        # Keep the universal-variable solve well conditioned across the two-
        # orbit searches performed by pdi_next_site_pass.
        revolutions = math.trunc(duration / period)
        reduced_duration = duration - revolutions * period
    else:
        reduced_duration = duration
    chi = (
        sqrt_mu * abs(alpha) * reduced_duration
        if abs(alpha) > 1e-8
        else sqrt_mu * reduced_duration / radius_0
    )
    if abs(chi) < 1e-9:
        chi = math.copysign(1e-9, reduced_duration)
    for _ in range(80):
        z = alpha * chi * chi
        c = _stumpff_c(z)
        s = _stumpff_s(z)
        residual = (
            radial_term * chi * chi * c
            + (1 - alpha * radius_0) * chi**3 * s
            + radius_0 * chi
            - sqrt_mu * reduced_duration
        )
        derivative = (
            radial_term * chi * (1 - z * s)
            + (1 - alpha * radius_0) * chi * chi * c
            + radius_0
        )
        update = residual / max(1e-12, abs(derivative))
        if derivative < 0:
            update = -update
        chi -= update
        if abs(update) < 1e-10:
            break
    else:
        raise RuntimeError("Kepler propagation did not converge")
    z = alpha * chi * chi
    c = _stumpff_c(z)
    s = _stumpff_s(z)
    f = 1 - chi * chi * c / radius_0
    g = reduced_duration - chi**3 * s / sqrt_mu
    propagated_position = position * f + velocity * g
    radius = propagated_position.mag
    fdot = sqrt_mu / (radius * radius_0) * (alpha * chi**3 * s - chi)
    gdot = 1 - chi * chi * c / radius
    propagated_velocity = position * fdot + velocity * gdot
    return propagated_position, propagated_velocity


@dataclass(frozen=True)
class OrbitalElements:
    eccentricity: float
    periapsis_altitude: float
    apoapsis_altitude: float
    period: float
    inclination: float
    seconds_to_periapsis: float


def orbital_elements(position, velocity, body):
    radius = position.mag
    momentum = cross(position, velocity)
    eccentricity_vector = cross(velocity, momentum) / body.mu - position / radius
    eccentricity = eccentricity_vector.mag
    energy = dot(velocity, velocity) / 2 - body.mu / radius
    semimajor = -body.mu / (2 * energy) if abs(energy) > 1e-12 else math.inf
    parameter = momentum.sqrmag / body.mu
    periapsis_radius = parameter / max(1e-12, 1 + eccentricity)
    if eccentricity < 1 and semimajor > 0:
        apoapsis_radius = semimajor * (1 + eccentricity)
        period = 2 * math.pi * math.sqrt(semimajor**3 / body.mu)
        if eccentricity < 1e-9:
            seconds_to_periapsis = period
        else:
            cos_e = clamp((1 - radius / semimajor) / eccentricity, -1, 1)
            sin_e = dot(position, velocity) / (
                eccentricity * math.sqrt(body.mu * semimajor)
            )
            eccentric_anomaly = math.atan2(sin_e, cos_e)
            mean_anomaly = (eccentric_anomaly - eccentricity * sin_e) % (2 * math.pi)
            seconds_to_periapsis = ((2 * math.pi - mean_anomaly) % (2 * math.pi)) / math.sqrt(
                body.mu / semimajor**3
            )
            if seconds_to_periapsis < 1e-8:
                seconds_to_periapsis = period
    else:
        apoapsis_radius = math.inf
        period = 0.0
        seconds_to_periapsis = 0.0
    inclination = angle(momentum, Vec(0, 0, 1)) if momentum.mag else 0.0
    return OrbitalElements(
        eccentricity,
        periapsis_radius - body.radius,
        apoapsis_radius - body.radius,
        period,
        inclination,
        seconds_to_periapsis,
    )


class KOSObject:
    def get_suffix(self, name):
        if hasattr(self, name):
            return getattr(self, name)
        raise AttributeError(f"{type(self).__name__}:{name}")

    def set_suffix(self, name, value):
        if not hasattr(self, name):
            raise AttributeError(f"{type(self).__name__}:{name}")
        setattr(self, name, value)


class DirectionHost(KOSObject):
    def __init__(self, vector, topvector=None):
        self.vector = vector
        self.topvector = topvector or ZERO

    @property
    def forevector(self):
        return self.vector

    def istype(self, name):
        return str(name).lower() == "direction"


class VelocityHost(KOSObject):
    def __init__(self, orbit, surface=None):
        self.orbit = orbit
        self.surface = orbit if surface is None else surface


class EtaHost(KOSObject):
    def __init__(self, periapsis):
        self.periapsis = periapsis


class OrbitHost(KOSObject):
    def __init__(self, host, position, velocity, epoch, include_lead=0.0):
        self.host = host
        self.position = position
        self.velocity = velocity
        self.epoch = epoch
        self.include_lead = include_lead

    @property
    def _elements(self):
        return orbital_elements(self.position, self.velocity, self.host.body)

    @property
    def eccentricity(self):
        return self._elements.eccentricity

    @property
    def periapsis(self):
        return self._elements.periapsis_altitude

    @property
    def apoapsis(self):
        return self._elements.apoapsis_altitude

    @property
    def period(self):
        return self._elements.period

    @property
    def inclination(self):
        return self._elements.inclination

    @property
    def eta(self):
        elapsed = max(0.0, self.host.state.time - self.epoch)
        return EtaHost(max(0.0, self.include_lead + self._elements.seconds_to_periapsis - elapsed))


class AtmosphereHost(KOSObject):
    def __init__(self, host):
        self.host = host

    @property
    def exists(self):
        return self.host.body.atmosphere_height > 0

    @property
    def height(self):
        return self.host.body.atmosphere_height


class BodyHost(KOSObject):
    def __init__(self, host):
        self.host = host
        self.atm = AtmosphereHost(host)

    @property
    def name(self):
        return self.host.body.name

    @property
    def mu(self):
        return self.host.body.mu

    @property
    def radius(self):
        return self.host.body.radius

    @property
    def angularvel(self):
        return self.host.body.angular_velocity

    @property
    def position(self):
        # kOS SHIP-RAW is vessel-relative; the body is opposite the vessel's
        # body-centred position.
        return -self.host.state.position

    @property
    def hassolidsurface(self):
        return self.host.body.solid

    @property
    def hasocean(self):
        return False

    def geopositionof(self, raw_position):
        body_centred = raw_position + self.host.state.position
        latitude, longitude = latitude_longitude(
            body_centred, self.host.body.angular_speed * self.host.state.time
        )
        return GeoCoordinatesHost(self.host, latitude, longitude)


class GeoCoordinatesHost(KOSObject):
    def __init__(self, host, latitude, longitude):
        self.host = host
        self.lat = float(latitude)
        self.lng = ((float(longitude) + 180) % 360) - 180

    @property
    def terrainheight(self):
        return self.host.simulator.terrain.elevation(self.lat, self.lng)

    def _body_centred(self, altitude):
        latitude = math.radians(self.lat)
        longitude = math.radians(self.lng) + self.host.body.angular_speed * self.host.state.time
        radius = self.host.body.radius + float(altitude)
        return Vec(
            radius * math.cos(latitude) * math.cos(longitude),
            radius * math.cos(latitude) * math.sin(longitude),
            radius * math.sin(latitude),
        )

    def altitudeposition(self, altitude):
        return self._body_centred(altitude) - self.host.state.position

    @property
    def position(self):
        return self.altitudeposition(self.terrainheight)

    @property
    def velocity(self):
        absolute = self._body_centred(self.terrainheight)
        return VelocityHost(cross(self.host.body.angular_velocity, absolute))


class BoundsHost(KOSObject):
    def __init__(self, host):
        self.host = host

    @property
    def bottomalt(self):
        return self.host.state.position.mag - self.host.body.radius


class ControlHost(KOSObject):
    def __init__(self):
        self.pilotmainthrottle = 0.0
        self.pilotpitch = 0.0
        self.pilotyaw = 0.0
        self.pilotroll = 0.0


class ResourceHost(KOSObject):
    def __init__(self, host, name="LiquidFuel", density=0.005):
        self.host = host
        self.name = name
        self.density = density
        self.enabled = True

    @property
    def amount(self):
        if self.name == "LiquidFuel" and self.host.state.liquid_fuel_t is not None:
            return max(0.0, self.host.state.liquid_fuel_t) / self.density
        if self.name == "Oxidizer":
            return max(0.0, self.host.state.oxidizer_t) / self.density
        return 0.0


class PartHost(KOSObject):
    def __init__(self, resources=()):
        self.resources = list(resources)


class EngineHost(PartHost):
    def __init__(self, host, uid, resources=()):
        super().__init__(resources)
        self.host = host
        self.uid = uid
        self.vacuumisp = host.vehicle.isp_s
        self._thrustlimit = 100.0
        self.enabled = True

    @property
    def thrustlimit(self):
        return self._thrustlimit

    @thrustlimit.setter
    def thrustlimit(self, percent):
        self._thrustlimit = max(0.0, min(100.0, float(percent)))

    @property
    def ignition(self):
        return self.host.nerv_enabled and self.enabled

    @property
    def flameout(self):
        return not self.resources or any(resource.amount <= 0 for resource in self.resources)

    @property
    def availablethrust(self):
        return self.possiblethrust if self.ignition else 0.0

    @property
    def possiblethrust(self):
        return self.host.vehicle.thrust_kn / len(self.host.nerv_engines) * self.thrustlimit / 100.0

    def possiblethrustat(self, pressure):
        # Airless POS5 host: its fixed vacuum engine model has no atmosphere.
        return self.possiblethrust

    def get_suffix(self, name):
        # KSP exposes ACTIVATE and SHUTDOWN as action suffixes rather than
        # ordinary functions, so evaluating the suffix performs the action.
        if name == "activate":
            self.enabled = True
            self.host.nerv_enabled = True
            return None
        if name == "shutdown":
            self.enabled = False
            if not any(engine.enabled for engine in self.host.nerv_engines):
                self.host.nerv_enabled = False
            return None
        return super().get_suffix(name)


class ShipHost(KOSObject):
    def __init__(self, host):
        self.host = host
        self.body = BodyHost(host)
        self.bounds = BoundsHost(host)
        self.control = ControlHost()

    @property
    def liquidfuel(self):
        return self.host.fuel_resource.amount

    @property
    def oxidizer(self):
        return self.host.oxidizer_resource.amount

    @property
    def position(self):
        return ZERO

    @property
    def velocity(self):
        atmosphere = cross(self.host.body.angular_velocity, self.host.state.position)
        return VelocityHost(self.host.state.velocity, self.host.state.velocity - atmosphere)

    @property
    def facing(self):
        return DirectionHost(self.host.state.forward, self.host.state.top)

    @property
    def up(self):
        return DirectionHost(self.host.state.position.normalized)

    @property
    def north(self):
        up = self.host.state.position.normalized
        north = Vec(0, 0, 1) - up * up.z
        if north.mag < 1e-8:
            north = Vec(-1, 0, 0)
        return DirectionHost(north.normalized)

    @property
    def angularvel(self):
        return self.host.state.angular_velocity

    @property
    def orbit(self):
        return OrbitHost(
            self.host,
            self.host.state.position,
            self.host.state.velocity,
            self.host.state.time,
        )

    @property
    def altitude(self):
        return self.host.state.position.mag - self.host.body.radius

    @property
    def periapsis(self):
        return self.orbit.periapsis

    @property
    def apoapsis(self):
        return self.orbit.apoapsis

    @property
    def mass(self):
        return self.host.state.mass_t

    @property
    def status(self):
        if self.host.state.crashed:
            return "CRASHED"
        if self.host.state.landed:
            return "LANDED"
        if self.orbit.eccentricity >= 1 or self.orbit.periapsis < 500:
            return "SUB_ORBITAL"
        return "ORBITING"

    @property
    def geoposition(self):
        latitude, longitude = latitude_longitude(
            self.host.state.position, self.host.body.angular_speed * self.host.state.time
        )
        return GeoCoordinatesHost(self.host, latitude, longitude)

    @property
    def verticalspeed(self):
        return dot(self.velocity.surface, self.up.vector)

    @property
    def groundspeed(self):
        return math.sqrt(max(0.0, self.velocity.surface.mag ** 2 - self.verticalspeed ** 2))

    @property
    def airspeed(self):
        return self.velocity.surface.mag

    @property
    def availablethrust(self):
        return sum(engine.availablethrust for engine in self.host.nerv_engines)

    @property
    def parts(self):
        return [self.host.fuel_part, *self.host.nerv_engines]

    def partstitledpattern(self, pattern):
        if "lv-n" in str(pattern).lower():
            return self.host.nerv_engines
        return []


class ManeuverNodeHost(KOSObject):
    def __init__(self, host, time, radialout=0, normal=0, prograde=0):
        self.host = host
        self.time = float(time)
        self.radialout = float(radialout)
        self.normal = float(normal)
        self.prograde = float(prograde)
        self.reference_position = host.state.position
        self.reference_velocity = host.state.velocity
        self.reference_time = host.state.time
        self.delivered_delta_v = ZERO
        self.sequence = host.next_node_sequence
        host.next_node_sequence += 1

    def _unburned_state(self):
        return propagate_kepler(
            self.reference_position,
            self.reference_velocity,
            self.time - self.reference_time,
            self.host.body.mu,
        )

    def _axes(self):
        position, velocity = self._unburned_state()
        radial = position.normalized
        prograde = (velocity - radial * dot(velocity, radial)).normalized
        normal = cross(radial, prograde).normalized
        return radial, normal, prograde

    @property
    def planned_delta_v(self):
        radial, normal, prograde = self._axes()
        return radial * self.radialout + normal * self.normal + prograde * self.prograde

    @property
    def deltav(self):
        return self.planned_delta_v - self.delivered_delta_v

    @property
    def eta(self):
        return self.time - self.host.state.time

    @property
    def orbit(self):
        position, velocity = self._unburned_state()
        return OrbitHost(
            self.host,
            position,
            velocity + self.planned_delta_v,
            self.time,
            include_lead=max(0.0, self.time - self.host.state.time),
        )


class NodeCollection(KOSObject):
    def __init__(self, host):
        self.host = host

    @property
    def length(self):
        return len(self.host.nodes)

    def __iter__(self):
        return iter(self.host.nodes)


class SteeringManagerHost(KOSObject):
    def __init__(self):
        self.pitchtorquefactor = 1.0
        self.yawtorquefactor = 1.0
        self.rollcontrolanglerange = 100.0

    def resetpids(self):
        return None


class Pos5Host:
    """KSP-shaped adapter whose state is advanced only by PhysicsSimulator."""

    # The logger remains outside trajectory simulations by repository policy.
    # Every other POS5 dependency is parsed and executed from its real source.
    VIRTUAL_MODULES = {"libraries/poseidon_ssto/flight_log.ks"}
    PDI_FIELDS = (
        "valid",
        "converged",
        "tgo",
        "position_error",
        "velocity_error",
        "ignition_ut",
        "predicted_clearance",
        "predicted_final_mass",
        "iterations",
        "solution_age",
        "vertical_margin",
        "horizontal_speed",
        "saturated",
        "flip_ready",
        "flip_committed",
        "plane_error",
        "node_dv",
        "node_approved",
        "steer_x",
        "steer_y",
        "steer_z",
        "command_valid",
        "command_age",
        "guidance_failures",
        "alignment_error",
    )

    def __init__(
        self,
        repository_root,
        orbit_altitude_m=16_750.0,
        mass_t=POS5_MINMUS_START_MASS_T,
        dry_mass_t=None,
        liquid_fuel_units=POS5_MINMUS_START_LIQUID_FUEL_UNITS,
        oxidizer_units=POS5_MINMUS_START_OXIDIZER_UNITS,
        dt=0.02,
        conditions=None,
    ):
        self.repository_root = Path(repository_root)
        self.conditions = conditions if conditions is not None else Pos5Conditions()
        if not isinstance(self.conditions, Pos5Conditions):
            raise TypeError("conditions must be Pos5Conditions")
        self.body = default_body("Minmus", self.repository_root)
        craft = parse_craft(self.repository_root / "Poseidon SSTO Block 2.craft")
        self.craft = craft
        nerv_count, nerv_thrust_kn, nerv_isp_s = craft.vacuum_propulsion("nuclearEngine")
        if not nerv_count:
            raise ValueError("POS5 requires at least one LV-N nuclearEngine in the craft file")
        self.nerv_propellants = craft.vacuum_propellants("nuclearEngine")
        if self.nerv_propellants != ("LiquidFuel",):
            raise ValueError(f"unsupported POS5 NERV propellants: {self.nerv_propellants!r}")
        if liquid_fuel_units is None and dry_mass_t is None:
            raise ValueError("provide LiquidFuel units or a residual vehicle mass")
        if liquid_fuel_units is None:
            liquid_fuel_t = max(0.0, float(mass_t) - float(dry_mass_t))
        else:
            liquid_fuel_t = max(0.0, float(liquid_fuel_units)) * STOCK_RESOURCE_DENSITIES_T_PER_UNIT["LiquidFuel"]
        if dry_mass_t is None:
            dry_mass_t = float(mass_t) - liquid_fuel_t
        elif abs(float(dry_mass_t) - (float(mass_t) - liquid_fuel_t)) > 1e-6:
            raise ValueError("non-LiquidFuel mass must reconcile with the initial vehicle mass")
        if float(mass_t) + 1e-9 < liquid_fuel_t:
            raise ValueError("initial LiquidFuel mass cannot exceed the vehicle mass")
        if liquid_fuel_units is not None and float(liquid_fuel_units) > craft.resource_amount("LiquidFuel") + 1e-6:
            raise ValueError("initial LiquidFuel inventory exceeds the Poseidon craft-file capacity")
        if float(oxidizer_units) > craft.resource_amount("Oxidizer") + 1e-6:
            raise ValueError("initial Oxidizer inventory exceeds the Poseidon craft-file capacity")
        oxidizer_t = max(0.0, float(oxidizer_units)) * STOCK_RESOURCE_DENSITIES_T_PER_UNIT["Oxidizer"]
        radius = self.body.radius + float(orbit_altitude_m)
        circular_speed = math.sqrt(self.body.mu / radius)
        self.vehicle = VehicleModel(
            dry_mass_t=dry_mass_t,
            thrust_kn=nerv_thrust_kn * self.conditions.thrust_scale,
            isp_s=nerv_isp_s,
            reaction_wheel_torque_knm=45.0 * self.conditions.wheel_torque_scale,
            inertia_t_m2=craft.box_inertia(mass_t),
            throttle_time_constant_s=0.0,
            maximum_turn_rate_deg_s=12.0,
            crash_vertical_speed_m_s=8.0,
        )
        self.state = VehicleState(
            position=Vec(radius, 0, 0),
            velocity=Vec(self.conditions.radial_velocity_m_s, circular_speed * self.conditions.orbital_speed_scale, 0),
            mass_t=mass_t,
            forward=Vec(0, 1, 0).rotate(Vec(0, 0, 1), math.radians(self.conditions.initial_attitude_offset_deg)),
            top=Vec(0, 0, 1),
            liquid_fuel_t=liquid_fuel_t,
            oxidizer_t=oxidizer_t,
        )
        self.simulator = PhysicsSimulator(self.body, self.vehicle, dt=dt)
        if self.conditions.terrain_height_m != 0:
            self.simulator.terrain = ConstantElevationTerrain(self.conditions.terrain_height_m)
        self.ship = ShipHost(self)
        self.nerv_enabled = False
        self.gear = False
        self.brakes = False
        self.rcs = False
        self.sas = False
        self.lights = False
        self.nodes = []
        self.allnodes = NodeCollection(self)
        self.next_node_sequence = 1
        self.autoapproved_nodes = 0
        self.guis = []
        self.runtime = None
        self.events = []
        self.observed_safety_violations = set()
        self.observed_contact = False
        self.first_contact_ut = None
        self.samples = []
        self.console = []
        self.last_pdi_telemetry = {}
        self.last_vacuum_telemetry = {}
        self.next_sample_time = self.state.time
        self.maximum_loop_iterations = 500_000
        self.maximum_simulation_time = self.conditions.maximum_simulation_time_s
        self.start_time = self.state.time
        self.fuel_resource = ResourceHost(
            self, "LiquidFuel", STOCK_RESOURCE_DENSITIES_T_PER_UNIT["LiquidFuel"]
        )
        self.oxidizer_resource = ResourceHost(
            self, "Oxidizer", STOCK_RESOURCE_DENSITIES_T_PER_UNIT["Oxidizer"]
        )
        # KSP's LV-N ModuleEngines resource list contains LiquidFuel alone.
        # Keep Oxidizer visible on the vessel for mass accounting, but do not
        # attach it to either simulated NERV engine.
        self.engine_hosts = [
            EngineHost(self, 1, [self.fuel_resource]),
            EngineHost(self, 2, [self.fuel_resource]),
        ]
        self.nerv_engines = self.engine_hosts
        self.fuel_part = PartHost([self.fuel_resource, self.oxidizer_resource])
        self.dap = {
            "setup": self._dap_setup,
            "update": self._dap_update,
            "set_vector_auto": self._dap_set_vector_auto,
            "set_off": self._dap_set_off,
            "vector": {"targetVector": self.state.forward},
            "envelope": {"min_throttle": 0.0},
            "dt": dt,
            "dap_mode": "off",
            "str_mode": "vector",
        }
        self.steeringmanager = SteeringManagerHost()
        self.config = {"ipu": 2000}

    def attach_runtime(self, runtime):
        self.runtime = runtime

    def resolve_name(self, name):
        dynamic = {
            "ship": self.ship,
            "time": type("TimeHost", (KOSObject,), {"seconds": property(lambda _: self.state.time)})(),
            "missiontime": self.state.time - self.start_time,
            "allnodes": self.allnodes,
            "hasnode": bool(self.nodes),
            "config": self.config,
            "steeringmanager": self.steeringmanager,
            "sas": self.sas,
            # WARPTO is an instantaneous analytic coast in this host. Before
            # any SET WARP, kOS exposes a readable zero warp rate, including
            # early capability-abort paths that never create a maneuver node.
            "warp": 0,
        }
        if name == "nextnode":
            if not self.nodes:
                raise NameError(name)
            return self.nodes[0]
        if name in dynamic:
            return dynamic[name]
        raise NameError(name)

    def builtins(self):
        return {
            "node": self.node,
            "latlng": self.latlng,
            "positionat": self.positionat,
            "velocityat": self.velocityat,
            "gui": self.gui,
            "clearguis": self.clear_guis,
            "warpto": self.warp_to,
            "heading": self.heading,
            "lookdirup": lambda vector, top: DirectionHost(vector, top),
            "changerate": self.change_rate,
        }

    def gui(self, width=0, height=0):
        # Import here to avoid the widget model's KOSObject dependency forming
        # an import cycle while this host module is initialized.
        from .kos_gui import GuiHost

        gui = GuiHost(self, width, height)
        self.guis.append(gui)
        return gui

    def clear_guis(self):
        for gui in self.guis:
            gui.dispose()

    def install_virtual_module(self, relative, runtime):
        key = relative.lower()
        if key not in self.VIRTUAL_MODULES:
            return False
        if key.endswith("flight_log.ks"):
            runtime.globals["pos_log_pdi_fields"] = list(self.PDI_FIELDS)
            runtime.globals["flight_log_begin"] = self.flight_log_begin
            runtime.globals["flight_log_event"] = self.flight_log_event
            runtime.globals["flight_log_set_vacuum_target"] = self.flight_log_set_vacuum_target
            runtime.globals["flight_log_capture_pdi"] = self.flight_log_capture_pdi
            runtime.globals["flight_log_capture_vacuum_guidance"] = self.flight_log_capture_vacuum_guidance
            runtime.globals["flight_log_tick"] = self.flight_log_tick
        return True

    def _dap_setup(self):
        self.dap["dap_mode"] = "auto"

    def _dap_update(self):
        self.dap["dt"] = self.simulator.dt

    def _dap_set_vector_auto(self):
        self.dap["dap_mode"] = "auto"
        self.dap["str_mode"] = "vector"

    def _dap_set_off(self):
        self.dap["dap_mode"] = "off"

    def nervs_on(self):
        for engine in self.nerv_engines:
            engine.enabled = True
        self.nerv_enabled = True

    def nervs_off(self):
        self.nerv_enabled = False

    def latlng(self, latitude, longitude):
        return GeoCoordinatesHost(self, latitude, longitude)

    def node(self, time, radialout, normal, prograde):
        return ManeuverNodeHost(self, time, radialout, normal, prograde)

    def positionat(self, vessel, ut):
        position, _ = propagate_kepler(
            self.state.position,
            self.state.velocity,
            float(ut) - self.state.time,
            self.body.mu,
        )
        return position - self.state.position

    def velocityat(self, vessel, ut):
        _, velocity = propagate_kepler(
            self.state.position,
            self.state.velocity,
            float(ut) - self.state.time,
            self.body.mu,
        )
        return VelocityHost(velocity)

    def warp_to(self, ut):
        target = float(ut)
        if target <= self.state.time:
            return
        position, velocity = propagate_kepler(
            self.state.position, self.state.velocity, target - self.state.time, self.body.mu
        )
        self.state.position = position
        self.state.velocity = velocity
        self.state.time = target
        self.state.throttle = 0.0
        self.record_sample(force=True)

    def _local_axes(self):
        up = self.state.position.normalized
        north = Vec(0, 0, 1) - up * up.z
        if north.mag < 1e-8:
            north = Vec(-1, 0, 0)
        north = north.normalized
        east = cross(north, up).normalized
        return north, east, up

    def heading(self, heading, pitch, roll=0):
        north, east, up = self._local_axes()
        heading_radians = math.radians(float(heading))
        pitch_radians = math.radians(float(pitch))
        horizontal = north * math.cos(heading_radians) + east * math.sin(heading_radians)
        vector = horizontal * math.cos(pitch_radians) + up * math.sin(pitch_radians)
        return DirectionHost(vector.normalized)

    def pitch_for(self):
        return math.degrees(
            math.asin(clamp(dot(self.state.forward, self.state.position.normalized), -1, 1))
        )

    @staticmethod
    def change_rate(current, target, dt, rate):
        maximum = abs(float(rate) * float(dt))
        difference = float(target) - float(current)
        return float(current) + clamp(difference, -maximum, maximum)

    def command(self, command, value):
        if command == "print":
            self.console.append(str(value))
        elif command == "add":
            if not isinstance(value, ManeuverNodeHost):
                raise TypeError("ADD only supports maneuver nodes in the POS5 host")
            if value not in self.nodes:
                self.nodes.append(value)
                self.events.append(
                    {"ut": self.state.time, "event": "sim_node_created", "detail": f"sequence={value.sequence}"}
                )
        elif command == "remove":
            if value in self.nodes:
                self.nodes.remove(value)
                self.events.append(
                    {"ut": self.state.time, "event": "sim_node_removed", "detail": f"sequence={value.sequence}"}
                )
        else:
            raise NotImplementedError(command)

    def action(self, name, enabled):
        setattr(self, name, bool(enabled))

    def log(self, value, destination):
        # The production logger is intentionally virtualized.  Mission
        # simulation records structured observer data instead of performing
        # trajectory-affecting file I/O from KerboScript.
        return None

    def lock(self, target, value):
        return None

    def unlock(self, target):
        return None

    def _target_direction(self):
        dap = self.dap
        if self.runtime is not None:
            try:
                runtime_dap = self.runtime.globals.get_value("dap")
                if isinstance(runtime_dap, dict):
                    dap = runtime_dap
            except NameError:
                pass
        target = dap.get("vector", {}).get("targetVector", self.state.forward)
        if isinstance(target, DirectionHost):
            target = target.vector
        return target if isinstance(target, Vec) and target.mag else self.state.forward

    def physics_tick(self, duration):
        if self.state.time - self.start_time > self.maximum_simulation_time:
            raise RuntimeError("POS5 simulation exceeded maximum simulated duration")
        throttle = 0.0
        if self.nerv_enabled and self.runtime is not None:
            try:
                throttle = float(self.runtime.globals.get_value("dapthrottle"))
            except (NameError, TypeError, ValueError):
                throttle = 0.0
        # Scale the independent dynamics by installed survivor capacity. With
        # the default 100% limit this is exactly the existing trajectory.
        capacity_fraction = self.ship.availablethrust / max(1e-9, self.vehicle.thrust_kn)
        throttle *= capacity_fraction
        active_node = self.nodes[0] if self.nodes else None
        mass_before = self.state.mass_t
        result = self.simulator.step(
            self.state,
            FlightCommand(throttle, self._target_direction(), True),
        )
        for violation in sorted(self.state.safety_violations - self.observed_safety_violations):
            self.flight_log_event("sim_safety_violation", f"violation={violation}")
        self.observed_safety_violations.update(self.state.safety_violations)
        if self.simulator.last_contact is not None and not self.observed_contact:
            self.flight_log_event("sim_first_contact", "|".join(
                f"{key}={value}" for key, value in self.simulator.last_contact.items()
            ))
            self.observed_contact = True
            self.first_contact_ut = self.state.time
        if active_node is not None and result.thrust_force.mag:
            average_mass = max(1e-9, (mass_before + self.state.mass_t) / 2)
            active_node.delivered_delta_v += result.thrust_force / average_mass * self.simulator.dt
        self.record_sample()
        if self.state.crashed:
            surface_velocity = self.ship.velocity.surface
            raise RuntimeError(
                "POS5 terrain impact: "
                f"ut={self.state.time:.3f}, "
                f"vertical_speed={self.ship.verticalspeed:.3f} m/s, "
                f"surface_speed={surface_velocity.mag:.3f} m/s"
            )
        observation_limit = self.conditions.post_contact_observation_s
        if (observation_limit and self.first_contact_ut is not None
                and self.state.time - self.first_contact_ut >= observation_limit
                and self._phase() == "vacuum_pitch_over" and not self.state.landed
                and self.state.throttle == 0 and abs(self.ship.verticalspeed) < 0.01
                and result.clearance_m < 0.01 and self.ship.groundspeed >= 0.5):
            detail = (f"post_contact_observation_s={observation_limit}|"
                      f"horizontal_speed_m_s={self.ship.groundspeed}|"
                      "boundary=unresolved_ground_motion_without_wheel_friction")
            self.flight_log_event("sim_model_boundary", detail)
            raise ModelBoundaryReached(detail)

    def _phase(self):
        if self.runtime is None:
            return "initial"
        try:
            return str(self.runtime.globals.get_value("step"))
        except NameError:
            return "initial"

    def _reason(self):
        if self.runtime is None:
            return ""
        try:
            return str(self.runtime.globals.get_value("substep"))
        except NameError:
            return ""

    def record_sample(self, force=False):
        if not force and self.state.time + 1e-9 < self.next_sample_time:
            return
        clearance = altitude_above_terrain(
            self.state.position, self.body, self.simulator.terrain, self.state.time
        )
        surface_velocity = self.ship.velocity.surface
        up = self.state.position.normalized
        self.samples.append(
            {
                "ut": self.state.time,
                "phase": self._phase(),
                "reason": self._reason(),
                "status": self.ship.status,
                "altitude_m": self.ship.altitude,
                "clearance_m": clearance,
                "surface_speed_m_s": surface_velocity.mag,
                "vertical_speed_m_s": dot(surface_velocity, up),
                "mass_t": self.state.mass_t,
                "liquid_fuel_units": self.fuel_resource.amount,
                "oxidizer_units": self.oxidizer_resource.amount,
                "throttle": self.state.throttle,
                "pitch_deg": self.pitch_for(),
                "node_residual_m_s": self.nodes[0].deltav.mag if self.nodes else 0.0,
                "pdi_valid": self.last_pdi_telemetry.get("valid", ""),
                "pdi_converged": self.last_pdi_telemetry.get("converged", ""),
                "pdi_position_error_m": self.last_pdi_telemetry.get("position_error", ""),
                "pdi_velocity_error_m_s": self.last_pdi_telemetry.get("velocity_error", ""),
                "pdi_horizontal_speed_m_s": self.last_pdi_telemetry.get("horizontal_speed", ""),
                "pdi_alignment_error_deg": self.last_pdi_telemetry.get("alignment_error", ""),
                "pdi_command_valid": self.last_pdi_telemetry.get("command_valid", ""),
                "pdi_command_age_s": self.last_pdi_telemetry.get("command_age", ""),
                "pdi_guidance_failures": self.last_pdi_telemetry.get("guidance_failures", ""),
                "target_distance_m": self.last_vacuum_telemetry.get("target_distance", ""),
            }
        )
        self.next_sample_time = self.state.time + 0.5

    def flight_log_begin(self, program):
        self.events.append(
            {
                "ut": self.state.time,
                "event": "flight_start",
                "detail": f"program={program}|body={self.body.name}|ipu={self.runtime.scheduler.ipu if self.runtime and self.runtime.scheduler else self.config['ipu']}",
            }
        )

    def flight_log_event(self, event_name, detail=""):
        self.events.append(
            {"ut": self.state.time, "event": str(event_name), "detail": str(detail)}
        )

    def flight_log_set_vacuum_target(self, site, altitude, heading):
        self.flight_log_event(
            "vacuum_target",
            f"latitude={site.lat}|longitude={site.lng}|altitude={altitude}|heading={heading}",
        )

    def flight_log_capture_pdi(self, telemetry, reason):
        self.last_pdi_telemetry = dict(telemetry)

    def flight_log_capture_vacuum_guidance(self, *values):
        names = (
            "phase",
            "target_distance",
            "clearance",
            "surface_speed",
            "desired_vertical_speed",
            "throttle_command",
            "stopping_distance",
            "available_acceleration",
            "tail_contact",
            "pitch_target",
        )
        self.last_vacuum_telemetry = dict(zip(names, values))

    def flight_log_tick(self, program, phase, reason):
        self.record_sample()

    def write_trace(self, path):
        path = Path(path)
        path.parent.mkdir(parents=True, exist_ok=True)
        if not self.samples:
            self.record_sample(force=True)
        with path.open("w", newline="", encoding="utf-8") as stream:
            writer = csv.DictWriter(stream, fieldnames=list(self.samples[0]))
            writer.writeheader()
            writer.writerows(self.samples)

    def write_events(self, path):
        path = Path(path)
        path.parent.mkdir(parents=True, exist_ok=True)
        with path.open("w", newline="", encoding="utf-8") as stream:
            writer = csv.DictWriter(stream, fieldnames=("ut", "event", "detail"))
            writer.writeheader()
            writer.writerows(self.events)
