"""Analytic fallback and FAR force-table interpolation."""

from dataclasses import dataclass
import bisect
import csv
import math
from pathlib import Path

from .math3d import ZERO, Vec, angle, clamp, cross, dot, reject, vector_from_basis


@dataclass(frozen=True)
class AeroResult:
    force: Vec
    dynamic_pressure_kpa: float
    aoa_deg: float
    mach: float


def speed_of_sound(altitude):
    """Kerbin-oriented fallback used only before a KSP/FAR export exists."""
    return max(275.0, 340.0 - max(0.0, altitude) * 0.0009)


class AnalyticAero:
    """Conservative Poseidon-shaped force model for framework smoke tests.

    It is intentionally not represented as FAR-equivalent.  Scenario reports
    identify this fallback so calibrated tests cannot accidentally be confused
    with a real Poseidon aerodynamic regression.
    """

    def __init__(self, reference_area=70.0):
        self.reference_area = float(reference_area)

    def evaluate(self, body, altitude, air_velocity, forward, top, configuration="clean"):
        speed = air_velocity.mag
        density = body.density(altitude)
        if speed < 1e-6 or density <= 0:
            return AeroResult(ZERO, 0.0, 0.0, 0.0)
        velocity_direction = air_velocity.normalized
        aoa = angle(forward, velocity_direction)
        lift_direction = reject(forward, velocity_direction).normalized
        if not lift_direction.mag:
            lift_direction = reject(top, velocity_direction).normalized
        # Preserve a signed pitch-plane AoA for reporting and coefficient use.
        if dot(lift_direction, top) < 0:
            aoa = -aoa
        q_kpa = 0.5 * density * speed * speed / 1000
        mach = speed / speed_of_sound(altitude)
        cl_linear = 0.20 + math.radians(aoa) * 4.8
        stall_scale = 1 / (1 + (abs(aoa) / 34) ** 4)
        cl = cl_linear * stall_scale
        transonic = 0.055 * math.exp(-((mach - 1.0) / 0.28) ** 2)
        cd = 0.030 + 0.075 * cl * cl + transonic
        lift = lift_direction * (q_kpa * self.reference_area * cl)
        drag = -velocity_direction * (q_kpa * self.reference_area * cd)
        return AeroResult(lift + drag, q_kpa, aoa, mach)


class FARTable:
    """Four-dimensional interpolation of ``POS_Calibrate.ks`` FAR output."""

    REQUIRED = {
        "altitude_m", "speed_mps", "aoa_deg", "force_right_kn",
        "force_top_kn", "force_forward_kn",
    }

    def __init__(self, rows):
        if not rows:
            raise ValueError("FAR table has no rows")
        self.rows = rows
        self.axes = {}
        self.samples = {}
        self.extrapolated_samples = 0
        for row in rows:
            config = row.get("configuration", "clean") or "clean"
            key = (config, row["altitude_m"], row["speed_mps"], row["aoa_deg"], row["bank_deg"])
            self.samples[key] = Vec(row["force_right_kn"], row["force_top_kn"], row["force_forward_kn"])
        self._complete_landing_grid()
        for config in {key[0] for key in self.samples}:
            entries = [key for key in self.samples if key[0] == config]
            self.axes[config] = tuple(tuple(sorted({key[index] for key in entries})) for index in (1, 2, 3, 4))

    @classmethod
    def from_csv(cls, path):
        with Path(path).open(newline="", encoding="utf-8-sig") as stream:
            reader = csv.DictReader(stream)
            missing = cls.REQUIRED - set(reader.fieldnames or ())
            if missing:
                raise ValueError("FAR table missing columns: " + ", ".join(sorted(missing)))
            rows = []
            for raw in reader:
                row = dict(raw)
                for field in cls.REQUIRED:
                    row[field] = float(row[field])
                # Pre-bank calibration files remain valid as their original
                # pitch-plane slice instead of being rejected outright.
                row["bank_deg"] = float(row.get("bank_deg") or 0.0)
                rows.append(row)
        return cls(rows)

    @staticmethod
    def _solve_3x3(matrix, vector):
        """Solve a small normal-equation system without adding a dependency."""
        augmented = [list(row) + [value] for row, value in zip(matrix, vector)]
        for column in range(3):
            pivot = max(range(column, 3), key=lambda row: abs(augmented[row][column]))
            if abs(augmented[pivot][column]) < 1e-12:
                return None
            augmented[column], augmented[pivot] = augmented[pivot], augmented[column]
            divisor = augmented[column][column]
            augmented[column] = [value / divisor for value in augmented[column]]
            for row in range(3):
                if row == column:
                    continue
                factor = augmented[row][column]
                augmented[row] = [value - factor * pivot_value for value, pivot_value in zip(augmented[row], augmented[column])]
        return tuple(augmented[row][3] for row in range(3))

    def _complete_landing_grid(self):
        """Extrapolate only missing landing cells from completed FAR grids.

        A cancelled export often has complete clean, airbrake, and gear grids
        followed by only a prefix of landing. The landing effects are not
        additive, so fit their measured relationship before filling unmeasured
        cells. An incomplete altitude/speed slice is deliberately discarded:
        its trailing zeroes are an interrupted write, not force measurements.
        """
        required = {"clean", "airbrake", "gear", "landing"}
        available = {key[0] for key in self.samples}
        if not required <= available:
            return
        canonical = {key[1:] for key in self.samples if key[0] == "clean"}
        if not canonical or any(
            (config,) + point not in self.samples
            for config in ("airbrake", "gear") for point in canonical
        ):
            return

        slices = {}
        for point in canonical:
            slices.setdefault(point[:2], set()).add(point[2:])
        measured = {key[1:] for key in self.samples if key[0] == "landing"}
        complete_slices = {
            slice_key for slice_key, suffixes in slices.items()
            if all(slice_key + suffix in measured for suffix in suffixes)
        }
        training_points = [
            point for point in canonical
            if point[:2] in complete_slices and ("landing",) + point in self.samples
        ]
        if not training_points:
            return

        normal = [[0.0] * 3 for _ in range(3)]
        target = [0.0] * 3
        for point in training_points:
            predictors = [self.samples[(config,) + point] for config in ("clean", "airbrake", "gear")]
            observed = self.samples[("landing",) + point]
            for component, expected in enumerate(observed):
                values = tuple(tuple(predictor)[component] for predictor in predictors)
                for row in range(3):
                    target[row] += values[row] * expected
                    for column in range(3):
                        normal[row][column] += values[row] * values[column]
        weights = self._solve_3x3(normal, target)
        if weights is None:
            return

        for point in canonical:
            landing_key = ("landing",) + point
            if point[:2] in complete_slices:
                continue
            predictors = [self.samples[(config,) + point] for config in ("clean", "airbrake", "gear")]
            self.samples[landing_key] = sum(
                (predictor * weight for predictor, weight in zip(predictors, weights)), ZERO
            )
            self.extrapolated_samples += 1

    @staticmethod
    def _bracket(axis, value):
        if value <= axis[0]:
            return axis[0], axis[0], 0.0
        if value >= axis[-1]:
            return axis[-1], axis[-1], 0.0
        upper_index = bisect.bisect_right(axis, value)
        lower, upper = axis[upper_index - 1], axis[upper_index]
        return lower, upper, (value - lower) / (upper - lower)

    def local_force(self, altitude, speed, aoa, bank=0.0, configuration="clean"):
        if configuration not in self.axes:
            configuration = "clean" if "clean" in self.axes else next(iter(self.axes))
        brackets = [self._bracket(axis, value) for axis, value in zip(self.axes[configuration], (altitude, speed, aoa, bank))]
        result = ZERO
        weight_sum = 0.0
        for altitude_value in {brackets[0][0], brackets[0][1]}:
            for speed_value in {brackets[1][0], brackets[1][1]}:
                for aoa_value in {brackets[2][0], brackets[2][1]}:
                    for bank_value in {brackets[3][0], brackets[3][1]}:
                        values = (altitude_value, speed_value, aoa_value, bank_value)
                        weight = 1.0
                        for value, (lower, upper, fraction) in zip(values, brackets):
                            weight *= 1.0 if lower == upper else (fraction if value == upper else 1 - fraction)
                        sample = self.samples.get((configuration,) + values)
                        if sample is not None and weight:
                            result += sample * weight
                            weight_sum += weight
        if weight_sum:
            return result / weight_sum
        # A partially collected calibration grid remains usable: select the
        # nearest sample instead of inventing a zero-force hole.
        candidates = [(key, sample) for key, sample in self.samples.items() if key[0] == configuration]
        key, sample = min(candidates, key=lambda item: (
            (item[0][1] - altitude) ** 2 / 70_000 ** 2
            + (item[0][2] - speed) ** 2 / 3_500 ** 2
            + (item[0][3] - aoa) ** 2 / 50 ** 2
            + (item[0][4] - bank) ** 2 / 180 ** 2
        ))
        return sample

    def evaluate(self, body, altitude, air_velocity, forward, top, configuration="clean"):
        speed = air_velocity.mag
        if speed < 1e-6:
            return AeroResult(ZERO, 0.0, 0.0, 0.0)
        aoa = angle(forward, air_velocity)
        if dot(reject(forward, air_velocity), top) < 0:
            aoa = -aoa
        right = cross(top, forward).normalized
        # The truth model currently supplies the pitch-plane (zero-bank)
        # condition. The fuller bank dimension remains available to callers
        # that model the complete relative-wind vector.
        local = self.local_force(altitude, speed, aoa, bank=0.0, configuration=configuration)
        # The calibration script projects KSP's left-handed SHIP:RAW force
        # into this vessel-local basis. Expanding that basis here avoids ever
        # treating raw XYZ as the simulator's internal inertial XYZ.
        force = vector_from_basis(local, right, top, forward)
        q_kpa = 0.5 * body.density(altitude) * speed * speed / 1000
        return AeroResult(force, q_kpa, aoa, speed / speed_of_sound(altitude))


def default_aero(body, repository_root=None):
    """Load a matching local FAR export, or identify the analytic fallback."""
    root = Path(repository_root) if repository_root else Path(__file__).resolve().parents[2]
    directory = root / "Script" / "POS_calibration"
    far_path = directory / "far.csv"
    craft_path = directory / "craft.csv"
    if not far_path.exists():
        return AnalyticAero()
    try:
        with far_path.open(newline="", encoding="utf-8-sig") as stream:
            far_row = next(csv.DictReader(stream), None)
    except (OSError, UnicodeError, csv.Error):
        return AnalyticAero()
    # New aero-only exports carry their body in each FAR row. Retain the old
    # craft.csv check so already-collected three-axis exports remain usable.
    calibrated_body = (far_row or {}).get("body", "").strip()
    if not calibrated_body and craft_path.exists():
        try:
            with craft_path.open(newline="", encoding="utf-8-sig") as stream:
                calibrated_body = (next(csv.DictReader(stream), {}) or {}).get("body", "").strip()
        except (OSError, UnicodeError, csv.Error):
            return AnalyticAero()
    if not calibrated_body or calibrated_body.lower() != body.name.lower():
        return AnalyticAero()
    try:
        return FARTable.from_csv(far_path)
    except (OSError, UnicodeError, csv.Error, ValueError):
        # An interrupted KSP export must never silently become a zero-force
        # model. The report still names AnalyticAero so the fallback is clear.
        return AnalyticAero()
