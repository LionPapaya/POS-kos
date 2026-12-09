"""Load historical POS CSVs as regression evidence and scenario seeds."""

from dataclasses import dataclass
import csv
import json
import math
from pathlib import Path

from .bodies import stock_body
from .math3d import Vec, cross


def number(row, key, default=0.0):
    try:
        value = float(row.get(key, ""))
    except (TypeError, ValueError):
        return default
    return value if math.isfinite(value) else default


def boolean(value):
    return str(value).strip().lower() in {"1", "true", "yes"}


def parse_detail(detail):
    output = {}
    for item in str(detail or "").split("|"):
        if "=" in item:
            key, value = item.split("=", 1)
            output[key] = value
    return output


@dataclass(frozen=True)
class FlightTrace:
    directory: Path
    rows: tuple
    events: tuple
    body_hint: str = ""

    @classmethod
    def load(cls, directory, body_hint=""):
        directory = Path(directory)
        with (directory / "flight.csv").open(newline="", encoding="utf-8-sig") as stream:
            rows = tuple(csv.DictReader(stream))
        with (directory / "events.csv").open(newline="", encoding="utf-8-sig") as stream:
            events = tuple(csv.DictReader(stream))
        return cls(directory, rows, events, body_hint)

    @property
    def session(self):
        collection = self.rows or self.events
        return collection[0].get("session", self.directory.name) if collection else self.directory.name

    @property
    def schema(self):
        collection = self.rows or self.events
        return int(number(collection[0], "schema", 0)) if collection else 0

    @property
    def body_name(self):
        for row in self.rows:
            if row.get("body"):
                return row["body"]
        for event in self.events:
            detail = parse_detail(event.get("detail"))
            if detail.get("body"):
                return detail["body"]
        return self.body_hint or "Kerbin"

    def events_named(self, name):
        return tuple(event for event in self.events if event.get("event") == name)

    def last_failure(self):
        priorities = (
            "pdi_fallback", "pdi_reconvergence_failed", "pdi_post_node_rejected",
            "pdi_phase", "abort_detected",
        )
        for name in priorities:
            matches = self.events_named(name)
            for event in reversed(matches):
                detail = parse_detail(event.get("detail"))
                reason = detail.get("reason")
                phase = detail.get("phase", "")
                if reason or "emergency" in phase or name in {"abort_detected", "pdi_reconvergence_failed", "pdi_post_node_rejected"}:
                    return name, reason or phase or event.get("detail", "")
        if self.events:
            return "incomplete", self.events[-1].get("event", "unknown")
        return "empty", "no_events"

    def validate(self):
        errors = []
        if not self.rows:
            errors.append("flight.csv contains no samples")
        if not self.events:
            errors.append("events.csv contains no events")
        for label, collection in (("flight", self.rows), ("events", self.events)):
            previous = -math.inf
            for index, row in enumerate(collection):
                value = number(row, "ut", math.nan)
                if not math.isfinite(value):
                    errors.append(f"{label} row {index + 2}: invalid ut")
                elif value < previous:
                    errors.append(f"{label} row {index + 2}: ut moved backwards")
                previous = value
                if row.get("session") and row["session"] != self.session:
                    errors.append(f"{label} row {index + 2}: session changed")
        return errors

    def row_near_event(self, event_name, before=True):
        matches = self.events_named(event_name)
        if not matches or not self.rows:
            raise ValueError(f"{self.session} has no {event_name} sample")
        event_ut = number(matches[-1], "ut")
        candidates = [row for row in self.rows if not before or number(row, "ut") <= event_ut]
        candidates = candidates or list(self.rows)
        return min(candidates, key=lambda row: abs(number(row, "ut") - event_ut))

    def vacuum_pdi_seed(self, event_name="pdi_ignition"):
        """Reconstruct a body-centred seed from a vacuum-flight sample.

        Older schemas did not record the inertial position vector.  Latitude,
        longitude, altitude, vertical speed and surface speed still determine
        a useful planar regression seed.  The synthetic eastward axis is
        explicit so this reconstruction is never mistaken for an exact replay.
        """
        row = self.row_near_event(event_name)
        body = stock_body(self.body_name)
        latitude = math.radians(number(row, "latitude"))
        longitude = math.radians(number(row, "longitude"))
        up = Vec(
            math.cos(latitude) * math.cos(longitude),
            math.cos(latitude) * math.sin(longitude),
            math.sin(latitude),
        )
        east = cross(Vec(0, 0, 1), up).normalized
        radius = body.radius + number(row, "altitude")
        position = up * radius
        surface_speed = number(row, "surface_speed")
        vertical_speed = number(row, "vertical_speed")
        horizontal_speed = math.sqrt(max(0.0, surface_speed ** 2 - vertical_speed ** 2))
        velocity = up * vertical_speed + east * horizontal_speed + cross(body.angular_velocity, position)

        target_latitude = math.radians(number(row, "vacuum_target_latitude", number(row, "target_latitude")))
        target_longitude = math.radians(number(row, "vacuum_target_longitude", number(row, "target_longitude")))
        target_radius = body.radius + number(row, "vacuum_target_altitude", number(row, "target_altitude"))
        target_position = Vec(
            math.cos(target_latitude) * math.cos(target_longitude),
            math.cos(target_latitude) * math.sin(target_longitude),
            math.sin(target_latitude),
        ) * target_radius
        state = {"r": position, "v": velocity, "mass": number(row, "mass"), "ut": 0.0}
        target = {"r": target_position, "omega": body.angular_speed, "ut": 0.0, "vs": -3.0}
        maximum_thrust = max((number(sample, "thrust") for sample in self.rows), default=120.0)
        vehicle = {
            "thrust": maximum_thrust or 120.0,
            "ve": 800.0 * 9.80665,
            "mu": body.mu,
            "radius": body.radius,
            "reserve_mass": min(number(row, "mass") - 1.0, 40.0),
        }
        return state, target, vehicle


def load_manifest(path):
    return json.loads(Path(path).read_text(encoding="utf-8"))


def load_fixture_flights(root, manifest_name="manifest.json"):
    root = Path(root)
    manifest = load_manifest(root / manifest_name)
    traces = []
    for item in manifest["flights"]:
        traces.append((item, FlightTrace.load(root / item["directory"], item.get("body", ""))))
    return traces
