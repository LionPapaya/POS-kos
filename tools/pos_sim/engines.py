"""Pressure-curve loader for engine data exported by POS_Calibrate.ks."""

from dataclasses import dataclass
import bisect
import csv
from pathlib import Path


G0 = 9.80665


@dataclass(frozen=True)
class EnginePerformance:
    thrust_kn: float
    effective_isp_s: float
    mass_flow_t_s: float
    engines: int


class EngineTable:
    REQUIRED = {"uid", "name", "mode", "pressure_atm", "possible_thrust_kn", "isp_s"}

    def __init__(self, rows):
        self.curves = {}
        self.names = {}
        for row in rows:
            key = (str(row["uid"]), str(row["mode"]))
            self.names[key] = str(row["name"])
            self.curves.setdefault(key, []).append((
                float(row["pressure_atm"]),
                float(row["possible_thrust_kn"]),
                float(row["isp_s"]),
            ))
        if not self.curves:
            raise ValueError("engine table has no rows")
        for key in self.curves:
            self.curves[key].sort()

    @classmethod
    def from_csv(cls, path):
        with Path(path).open(newline="", encoding="utf-8-sig") as stream:
            reader = csv.DictReader(stream)
            missing = cls.REQUIRED - set(reader.fieldnames or ())
            if missing:
                raise ValueError("engine table missing columns: " + ", ".join(sorted(missing)))
            return cls(list(reader))

    @staticmethod
    def _sample(curve, pressure):
        axis = [point[0] for point in curve]
        if pressure <= axis[0]:
            return curve[0][1:]
        if pressure >= axis[-1]:
            return curve[-1][1:]
        upper = bisect.bisect_right(axis, pressure)
        low, high = curve[upper - 1], curve[upper]
        fraction = (pressure - low[0]) / (high[0] - low[0])
        return tuple(low[index] + (high[index] - low[index]) * fraction for index in (1, 2))

    def performance(self, pressure_atm, engine_names=None, modes_by_uid=None):
        """Aggregate one selected mode per engine at an atmospheric pressure.

        ``engine_names`` may restrict the result to, for example, the NERVs.
        ``modes_by_uid`` selects a multimode engine's curve; otherwise its
        first exported mode is used deterministically.
        """
        names = {name.lower() for name in engine_names} if engine_names else None
        modes_by_uid = {str(key): value for key, value in (modes_by_uid or {}).items()}
        selected = []
        for uid in sorted({key[0] for key in self.curves}):
            candidates = sorted(key for key in self.curves if key[0] == uid)
            requested = modes_by_uid.get(uid)
            if requested is not None:
                candidates = [key for key in candidates if key[1] == requested]
            if not candidates:
                continue
            key = candidates[0]
            if names is not None and self.names[key].lower() not in names:
                continue
            thrust, isp = self._sample(self.curves[key], float(pressure_atm))
            selected.append((thrust, isp))
        total_thrust = sum(item[0] for item in selected)
        mass_flow = sum(thrust / max(1e-9, isp * G0) for thrust, isp in selected)
        effective_isp = total_thrust / (mass_flow * G0) if mass_flow else 0.0
        return EnginePerformance(total_thrust, effective_isp, mass_flow, len(selected))
