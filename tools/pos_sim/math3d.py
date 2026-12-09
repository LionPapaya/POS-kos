"""Small dependency-free vector helpers shared by the kOS runtime and physics.

``Vec`` stores components, not an implied world frame.  ``cross`` deliberately
matches the numeric component formula returned by kOS ``VCRS``.  KSP's raw
axes are physically left-handed, while POS PDI works in the basis constructed
by ``pdi_frame``.  Code crossing that boundary must transform its components;
changing the sign of this shared primitive would break both contracts.
"""

from dataclasses import dataclass
import math


@dataclass(frozen=True)
class Vec:
    x: float
    y: float
    z: float

    def __add__(self, other):
        return Vec(self.x + other.x, self.y + other.y, self.z + other.z)

    def __sub__(self, other):
        return Vec(self.x - other.x, self.y - other.y, self.z - other.z)

    def __neg__(self):
        return self * -1

    def __mul__(self, scalar):
        return Vec(self.x * scalar, self.y * scalar, self.z * scalar)

    __rmul__ = __mul__

    def __truediv__(self, scalar):
        return self * (1 / scalar)

    def __iter__(self):
        yield self.x
        yield self.y
        yield self.z

    @property
    def mag(self):
        return math.sqrt(dot(self, self))

    @property
    def sqrmag(self):
        return dot(self, self)

    @property
    def sqrmagnitude(self):
        return self.sqrmag

    @property
    def normalized(self):
        return self / self.mag if self.mag else Vec(0, 0, 0)

    def rotate(self, axis, angle_radians):
        """Use the same component-space Rodrigues formula as ``pdi_rotate``."""
        unit = axis.normalized
        if not unit.mag or not angle_radians:
            return self
        cosine = math.cos(angle_radians)
        sine = math.sin(angle_radians)
        return self * cosine + cross(unit, self) * sine + unit * dot(unit, self) * (1 - cosine)

    def finite(self):
        return all(math.isfinite(value) for value in self)


ZERO = Vec(0, 0, 0)


def dot(a, b):
    return a.x * b.x + a.y * b.y + a.z * b.z


def cross(a, b):
    """Return kOS/VCRS-compatible component cross-product values.

    In a KSP ``SHIP:RAW`` frame the physical interpretation follows KSP's
    left-handed axes.  In a POS PDI frame it follows that frame's explicitly
    constructed basis.  This function intentionally does not guess or convert
    between those frames.
    """
    return Vec(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)


def clamp(value, lower, upper):
    return max(lower, min(upper, value))


def angle(a, b):
    denominator = a.mag * b.mag
    if denominator <= 1e-30:
        return 0.0
    return math.degrees(math.acos(clamp(dot(a, b) / denominator, -1, 1)))


def reject(vector, axis):
    unit = axis.normalized
    return vector - unit * dot(vector, unit)


def components_in_basis(vector, axis_x, axis_y, axis_z):
    """Project a world/raw vector into an explicitly supplied orthonormal basis."""
    return Vec(dot(vector, axis_x), dot(vector, axis_y), dot(vector, axis_z))


def vector_from_basis(components, axis_x, axis_y, axis_z):
    """Expand components without assuming the physical handedness of the axes."""
    return axis_x * components.x + axis_y * components.y + axis_z * components.z


def orthonormalize(forward, top):
    forward = forward.normalized
    right = cross(top, forward).normalized
    if not right.mag:
        trial = Vec(0, 1, 0) if abs(forward.y) < 0.9 else Vec(1, 0, 0)
        right = cross(trial, forward).normalized
    top = cross(forward, right).normalized
    return forward, top, right
