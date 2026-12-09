"""Explicit, serializable perturbations for the offline POS5 host only."""

from dataclasses import dataclass, asdict
import math


@dataclass(frozen=True)
class Pos5Conditions:
    thrust_scale: float = 1.0
    wheel_torque_scale: float = 1.0
    initial_attitude_offset_deg: float = 0.0
    orbital_speed_scale: float = 1.0
    radial_velocity_m_s: float = 0.0
    terrain_height_m: float = 0.0
    maximum_simulation_time_s: float = 12_000.0
    post_contact_observation_s: float = 0.0

    def __post_init__(self):
        for name, value in asdict(self).items():
            if isinstance(value, bool) or not isinstance(value, (int, float)) or not math.isfinite(value):
                raise ValueError(f"{name} must be a finite number")
        for name in ("thrust_scale", "wheel_torque_scale", "orbital_speed_scale"):
            if getattr(self, name) < 0:
                raise ValueError(f"{name} must be nonnegative")
        if self.maximum_simulation_time_s <= 0:
            raise ValueError("maximum_simulation_time_s must be positive")
        if self.post_contact_observation_s < 0:
            raise ValueError("post_contact_observation_s must be nonnegative (0 disables)")


class ModelBoundaryReached(Exception):
    """Observation ended where the simplified ground model cannot settle motion."""


@dataclass(frozen=True)
class ConstantElevationTerrain:
    """Synthetic radial surface, shared by navigation and independent physics.

    This studies elevation sensitivity; it does not model slopes or real Minmus
    topography, and it deliberately does not inject hidden sensor error.
    """

    height_m: float

    def elevation(self, latitude, longitude):
        return self.height_m
