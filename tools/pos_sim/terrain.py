"""Terrain models used by the offline simulator."""

import math
from pathlib import Path

from .math3d import Vec, clamp


class SphericalTerrain:
    def elevation(self, latitude, longitude):
        return 0.0


class HeightMapTerrain:
    """Equirectangular 8-bit Kittopia/KSP height-map sampler."""

    def __init__(self, width, height, pixels, minimum, maximum):
        self.width = width
        self.height = height
        self.pixels = pixels
        self.minimum = float(minimum)
        self.maximum = float(maximum)

    @classmethod
    def from_png(cls, path, minimum, maximum):
        try:
            from PIL import Image
        except ImportError as exc:
            raise RuntimeError("Pillow is required to read KSP terrain PNGs") from exc
        image = Image.open(Path(path)).convert("L")
        return cls(image.width, image.height, image.tobytes(), minimum, maximum)

    def elevation(self, latitude, longitude):
        longitude = ((float(longitude) + 180) % 360) - 180
        u = (longitude + 180) / 360
        v = clamp((90 - float(latitude)) / 180, 0, 1)
        x = int(round(u * (self.width - 1)))
        y = int(round(v * (self.height - 1)))
        raw = self.pixels[y * self.width + x] / 255
        return self.minimum + (self.maximum - self.minimum) * raw


def latitude_longitude(position, body_angle=0.0):
    """Return body-fixed latitude/longitude for an inertial position."""
    fixed = position.rotate(Vec(0, 0, 1), -body_angle)
    radius = max(1e-30, fixed.mag)
    latitude = math.degrees(math.asin(clamp(fixed.z / radius, -1, 1)))
    longitude = math.degrees(math.atan2(fixed.y, fixed.x))
    return latitude, longitude


def altitude_above_terrain(position, body, terrain, time_seconds=0.0):
    latitude, longitude = latitude_longitude(position, body.angular_speed * time_seconds)
    return position.mag - body.radius - terrain.elevation(latitude, longitude)


def default_terrain(body, repository_root=None):
    """Use the local Kittopia Kerbin map when available, else a round body."""
    root = Path(repository_root) if repository_root else Path(__file__).resolve().parents[2]
    if body.name.lower() == "kerbin":
        path = root / "tools" / "flight-replay" / "assets" / "kerbin-height.png"
        if path.exists():
            try:
                return HeightMapTerrain.from_png(path, body.terrain_min, body.terrain_max)
            except (OSError, RuntimeError):
                pass
    return SphericalTerrain()
