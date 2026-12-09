"""Compare live spherical navigation helpers with independent vector geometry."""

import math
from pathlib import Path
import unittest

from tools.pos_sim.kos_runtime import Runtime


ROOT = Path(__file__).resolve().parents[1]


def source_function(source, name):
    start = source.index("function " + name + " {")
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


def position(latitude, longitude):
    return {"lat": latitude, "lng": longitude}


def unit_vector(point):
    lat = math.radians(point["lat"])
    lon = math.radians(point["lng"])
    return (math.cos(lat) * math.cos(lon), math.cos(lat) * math.sin(lon), math.sin(lat))


def dot(a, b):
    return sum(x * y for x, y in zip(a, b))


def angular_distance(a, b):
    av, bv = unit_vector(a), unit_vector(b)
    cross = (av[1] * bv[2] - av[2] * bv[1],
             av[2] * bv[0] - av[0] * bv[2],
             av[0] * bv[1] - av[1] * bv[0])
    return math.atan2(math.sqrt(dot(cross, cross)), dot(av, bv))


class NavigationMathTest(unittest.TestCase):
    def setUp(self):
        source = (ROOT / "Script/Libraries/lib_navigation.ks").read_text()
        names = ("navigation_longitude_delta", "get_geoposition_along_heading",
                 "calcdistance", "calcdistance_m", "heading_between")
        self.runtime = Runtime("\n".join(source_function(source, name) for name in names))
        self.runtime.globals["body"] = {"radius": 600000}
        self.runtime.globals["ship"] = {"body": self.runtime.globals["body"]}
        self.runtime.globals["arctan2"] = lambda y, x: math.degrees(math.atan2(y, x))
        self.runtime.globals["latlng"] = position

    def call(self, name, *args):
        value, _profile = self.runtime.call_timed(name, *args, ipu=2000, tick_seconds=0.02)
        return value

    def test_distance_matches_independent_3d_vectors_across_wrap_and_latitudes(self):
        pairs = (
            (position(0, 0), position(0, 2)),
            (position(0, 179), position(0, -179)),
            (position(60, 0), position(60, 2)),
            (position(89.9, 178), position(89.8, -169)),
            (position(-56, -10), position(38, -149)),
            (position(0, 0), position(0, 180)),
            (position(60, 35), position(60, 35)),
        )
        for radius in (600000, 200000):
            self.runtime.globals["body"]["radius"] = radius
            for a, b in pairs:
                with self.subTest(radius=radius, a=a, b=b):
                    expected = radius * angular_distance(a, b)
                    self.assertAlmostEqual(self.call("calcdistance_m", a, b), expected, delta=1e-5)
                    self.assertAlmostEqual(self.call("calcdistance", a, b), expected / 1000, delta=1e-8)
                    self.assertAlmostEqual(self.call("calcdistance_m", b, a), expected, delta=1e-5)

    def test_bearing_matches_local_east_north_tangent_projection(self):
        for a, b in (
            (position(0, 0), position(0, 2)),
            (position(0, 179), position(0, -179)),
            (position(60, 0), position(60, 2)),
            (position(89.9, 178), position(89.8, -169)),
            (position(-56, -10), position(38, -149)),
        ):
            with self.subTest(a=a, b=b):
                lat, lon = math.radians(a["lat"]), math.radians(a["lng"])
                east = (-math.sin(lon), math.cos(lon), 0)
                north = (-math.sin(lat) * math.cos(lon), -math.sin(lat) * math.sin(lon), math.cos(lat))
                target = unit_vector(b)
                expected = math.degrees(math.atan2(dot(target, east), dot(target, north))) % 360
                self.assertAlmostEqual(self.call("heading_between", a, b), expected, delta=1e-8)
        self.assertEqual(self.call("heading_between", position(0, 0), position(0, 360)), 0)

    def test_destination_matches_great_circle_rotation_and_keeps_requested_distance(self):
        for radius in (600000, 200000):
            self.runtime.globals["body"]["radius"] = radius
            for start, heading, distance in (
                (position(0, 179.9), 90, 100000),
                (position(75, -175), 25, 70000),
                (position(-60, 10), 240, 150000),
                (position(0, 0), 0, 0),
            ):
                with self.subTest(radius=radius, start=start, heading=heading, distance=distance):
                    lat, lon = math.radians(start["lat"]), math.radians(start["lng"])
                    east = (-math.sin(lon), math.cos(lon), 0)
                    north = (-math.sin(lat) * math.cos(lon), -math.sin(lat) * math.sin(lon), math.cos(lat))
                    azimuth = math.radians(heading)
                    tangent = tuple(n * math.cos(azimuth) + e * math.sin(azimuth)
                                    for n, e in zip(north, east))
                    arc = distance / radius
                    rotated = tuple(origin * math.cos(arc) + direction * math.sin(arc)
                                    for origin, direction in zip(unit_vector(start), tangent))
                    expected_lat = math.degrees(math.asin(rotated[2]))
                    expected_lon = math.degrees(math.atan2(rotated[1], rotated[0]))
                    result = self.call("get_geoposition_along_heading", start, heading, distance)
                    self.assertAlmostEqual(result["lat"], expected_lat, delta=1e-8)
                    self.assertAlmostEqual(result["lng"], expected_lon, delta=1e-8)
                    self.assertAlmostEqual(self.call("calcdistance_m", start, result), distance, delta=1e-5)


if __name__ == "__main__":
    unittest.main()
