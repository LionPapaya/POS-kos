#!/usr/bin/env python3
"""Build the fixed re-entry nominal profile from flight logs."""

from __future__ import annotations

import argparse
import csv
import math
import statistics
from pathlib import Path



KERBIN_RADIUS_M = 600_000.0
STANDARD_GRAVITY = 9.81
ENERGY_MIN_M = 110_000.0
ENERGY_MAX_M = 285_000.0
RANGE_MAX_M = 1_100_000.0
ENERGY_STEP_M = 5_000.0
MINIMUM_CORRIDOR_HALF_WIDTH_M = 30_000.0
MAXIMUM_CORRIDOR_HALF_WIDTH_M = 120_000.0

TRAJ_1_ENERGY_MIN_M = 260_000.0
TRAJ_1_ENERGY_MAX_M = 290_000.0
TRAJ_1_RANGE_MIN_M = 600_000.0
TRAJ_1_RANGE_MAX_M = 1_100_000.0
TRAJ_2_ENERGY_MIN_M = 210_000.0
TRAJ_2_ENERGY_MAX_M = 260_000.0
TRAJ_2_RANGE_MIN_M = 450_000.0
TRAJ_2_RANGE_MAX_M = 800_000.0
TRAJ_3_ENERGY_MIN_M = 170_000.0
TRAJ_3_ENERGY_MAX_M = 210_000.0
TRAJ_3_RANGE_MIN_M = 150_000.0
TRAJ_3_RANGE_MAX_M = 600_000.0
TRAJ_4_ENERGY_MIN_M = 140_000.0
TRAJ_4_ENERGY_MAX_M = 170_000.0
TRAJ_4_RANGE_MIN_M = 50_000.0
TRAJ_4_RANGE_MAX_M = 300_000.0
TRAJ_5_ENERGY_MIN_M = 100_000.0
TRAJ_5_ENERGY_MAX_M = 140_000.0
TRAJ_5_RANGE_MIN_M = 0.0
TRAJ_5_RANGE_MAX_M = 180_000.0

def parse_number(row: dict[str, str], key: str) -> float:
    try:
        return float(row[key])
    except (KeyError, TypeError, ValueError):
        return math.nan


def surface_distance(row: dict[str, str]) -> float:
    lat1 = math.radians(parse_number(row, "latitude"))
    lon1 = math.radians(parse_number(row, "longitude"))
    lat2 = math.radians(parse_number(row, "target_latitude"))
    lon2 = math.radians(parse_number(row, "target_longitude"))
    cosine = (
        math.sin(lat1) * math.sin(lat2)
        + math.cos(lat1) * math.cos(lat2) * math.cos(lon2 - lon1)
    )
    return KERBIN_RADIUS_M * math.acos(max(-1.0, min(1.0, cosine)))


def load_curve(flight_directory: Path) -> list[tuple[float, float]]:
    flight_csv = flight_directory / "flight.csv"
    with flight_csv.open(newline="") as stream:
        rows = csv.DictReader(stream)
        points = []
        for row in rows:
            if row.get("step") != "reentry_low":
                continue
            altitude = parse_number(row, "altitude")
            speed = parse_number(row, "airspeed")
            remaining_range = surface_distance(row)
            energy_height = altitude + speed * speed / (2 * STANDARD_GRAVITY)
            if all(math.isfinite(value) for value in (energy_height, remaining_range)):
                points.append((energy_height, remaining_range))
    if len(points) < 2:
        raise ValueError(f"{flight_csv} has no usable reentry_low trajectory")
    points.sort()
    return points


def interpolate(points: list[tuple[float, float]], energy_height: float) -> float | None:
    if energy_height < points[0][0] or energy_height > points[-1][0]:
        return None
    for index in range(1, len(points)):
        energy0, range0 = points[index - 1]
        energy1, range1 = points[index]
        if energy0 <= energy_height <= energy1:
            if energy1 == energy0:
                return (range0 + range1) / 2
            fraction = (energy_height - energy0) / (energy1 - energy0)
            return range0 + (range1 - range0) * fraction
    return None


def build_profile(curves: list[list[tuple[float, float]]]) -> list[tuple[float, float, float]]:
    nominal_profile = []
    energy_height = ENERGY_MIN_M
    while energy_height <= ENERGY_MAX_M + 0.1:
        ranges = [interpolate(curve, energy_height) for curve in curves]
        ranges = [value for value in ranges if value is not None]
        if len(ranges) >= math.ceil(len(curves) / 2):
            nominal = statistics.median(ranges)
            nominal_profile.append((energy_height, nominal))
        energy_height += ENERGY_STEP_M
    if len(nominal_profile) < 2:
        raise ValueError("Flights do not overlap the configured energy-height scale")

    minimum_range = min(point[1] for point in nominal_profile)
    maximum_range = max(point[1] for point in nominal_profile)
    profile = []
    for energy_height, nominal in nominal_profile:
        half_width = reference_corridor_half_width(
            nominal, minimum_range, maximum_range
        )
        profile.append((energy_height, nominal, half_width))
    return profile


def reference_corridor_half_width(
    nominal_range: float,
    minimum_range: float,
    maximum_range: float,
) -> float:
    """Return the smooth display-band width from near-range to far-range.

    This is a visual reference corridor, not a claim that every flight is
    reachable inside the band.  Smoothstep avoids a visible width kink at
    either end while keeping the empirical median centreline unchanged.
    """
    span = maximum_range - minimum_range
    if span <= 0:
        return MINIMUM_CORRIDOR_HALF_WIDTH_M
    fraction = max(0.0, min(1.0, (nominal_range - minimum_range) / span))
    smooth_fraction = fraction * fraction * (3.0 - 2.0 * fraction)
    return MINIMUM_CORRIDOR_HALF_WIDTH_M + (
        MAXIMUM_CORRIDOR_HALF_WIDTH_M - MINIMUM_CORRIDOR_HALF_WIDTH_M
    ) * smooth_fraction


def ks_list(values: list[float]) -> str:
    return "list(" + ",".join(str(round(value, 3)) for value in values) + ")"


def write_profile(path: Path, profile: list[tuple[float, float, float]], sources: list[Path]) -> None:
    energies = [point[0] for point in profile]
    ranges = [point[1] for point in profile]
    widths = [point[2] for point in profile]
    source_names = ", ".join(source.name for source in sources)
    text = f"""// Generated by support/build_entry_nominal.py from {source_names}.
// Energy height is altitude + airspeed^2 / (2*g0), expressed in metres.
// Corridor width is a smooth 30-120 km visual reference, tapered by remaining range.
global entry_nominal_energy_min is {ENERGY_MIN_M}.
global entry_nominal_energy_max is {ENERGY_MAX_M}.
global entry_nominal_range_max is {RANGE_MAX_M}.
global entry_nominal_traj1_energy_min is {TRAJ_1_ENERGY_MIN_M}.
global entry_nominal_traj1_energy_max is {TRAJ_1_ENERGY_MAX_M}.
global entry_nominal_traj1_range_min is {TRAJ_1_RANGE_MIN_M}.
global entry_nominal_traj1_range_max is {TRAJ_1_RANGE_MAX_M}.
global entry_nominal_traj2_energy_min is {TRAJ_2_ENERGY_MIN_M}.
global entry_nominal_traj2_energy_max is {TRAJ_2_ENERGY_MAX_M}.
global entry_nominal_traj2_range_min is {TRAJ_2_RANGE_MIN_M}.
global entry_nominal_traj2_range_max is {TRAJ_2_RANGE_MAX_M}.
global entry_nominal_traj3_energy_min is {TRAJ_3_ENERGY_MIN_M}.
global entry_nominal_traj3_energy_max is {TRAJ_3_ENERGY_MAX_M}.
global entry_nominal_traj3_range_min is {TRAJ_3_RANGE_MIN_M}.
global entry_nominal_traj3_range_max is {TRAJ_3_RANGE_MAX_M}.
global entry_nominal_traj4_energy_min is {TRAJ_4_ENERGY_MIN_M}.
global entry_nominal_traj4_energy_max is {TRAJ_4_ENERGY_MAX_M}.
global entry_nominal_traj4_range_min is {TRAJ_4_RANGE_MIN_M}.
global entry_nominal_traj4_range_max is {TRAJ_4_RANGE_MAX_M}.
global entry_nominal_traj5_energy_min is {TRAJ_5_ENERGY_MIN_M}.
global entry_nominal_traj5_energy_max is {TRAJ_5_ENERGY_MAX_M}.
global entry_nominal_traj5_range_min is {TRAJ_5_RANGE_MIN_M}.
global entry_nominal_traj5_range_max is {TRAJ_5_RANGE_MAX_M}.
global entry_nominal_energy_samples is {ks_list(energies)}.
global entry_nominal_range_samples is {ks_list(ranges)}.
global entry_nominal_corridor_samples is {ks_list(widths)}.

function entry_nominal_energy_height {{
    parameter altitude_, airspeed_.
    return altitude_+airspeed_*airspeed_/(2*9.81).
}}

function entry_nominal_range_at_energy {{
    parameter energy_height_.
    if energy_height_ <= entry_nominal_energy_samples[0] {{
        return entry_nominal_range_samples[0].
    }}
    local last_index is entry_nominal_energy_samples:length-1.
    if energy_height_ >= entry_nominal_energy_samples[last_index] {{
        return entry_nominal_range_samples[last_index].
    }}
    for profile_index in range(1, entry_nominal_energy_samples:length) {{
        local upper_energy is entry_nominal_energy_samples[profile_index].
        if energy_height_ <= upper_energy {{
            local lower_energy is entry_nominal_energy_samples[profile_index-1].
            local fraction is (energy_height_-lower_energy)/(upper_energy-lower_energy).
            local lower_range is entry_nominal_range_samples[profile_index-1].
            local upper_range is entry_nominal_range_samples[profile_index].
            return lower_range+(upper_range-lower_range)*fraction.
        }}
    }}
    return entry_nominal_range_samples[last_index].
}}
"""
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text)


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("flight_directories", type=Path, nargs="+")
    parser.add_argument(
        "--profile",
        type=Path,
        default=Path("Script/Libraries/Poseidon_SSTO/entry_nominal_profile.ks"),
    )
    args = parser.parse_args()

    curves = [load_curve(directory) for directory in args.flight_directories]
    profile = build_profile(curves)
    write_profile(args.profile, profile, args.flight_directories)
    print(f"wrote {args.profile} from {len(curves)} flights")


if __name__ == "__main__":
    main()
