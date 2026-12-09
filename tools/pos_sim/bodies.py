"""Stock-body defaults and atmosphere helpers for the offline truth model.

The calibration script can export the values from the user's KSP install.  The
defaults here make the simulator useful before that export exists; Kerbin,
Mun, and Minmus are the primary validated bodies for the first framework
milestone.
"""

from dataclasses import dataclass, replace
import csv
import math
from pathlib import Path

from .math3d import Vec


@dataclass(frozen=True)
class Body:
    name: str
    radius: float
    mu: float
    rotation_period: float
    atmosphere_height: float = 0.0
    surface_density: float = 0.0
    terrain_min: float = 0.0
    terrain_max: float = 0.0
    solid: bool = True

    @property
    def angular_speed(self):
        return 0.0 if self.rotation_period <= 0 else 2 * math.pi / self.rotation_period

    @property
    def angular_velocity(self):
        return Vec(0, 0, self.angular_speed)

    def density(self, altitude):
        """Smooth stock-like atmosphere fallback, in kg/m^3.

        FAR calibration is preferred for atmospheric regression.  This curve
        deliberately reaches exactly zero at the stock atmosphere boundary.
        """
        if self.atmosphere_height <= 0 or altitude >= self.atmosphere_height:
            return 0.0
        altitude = max(0.0, altitude)
        scale_height = self.atmosphere_height / 7.0
        fade = max(0.0, 1.0 - (altitude / self.atmosphere_height) ** 6)
        return self.surface_density * math.exp(-altitude / scale_height) * fade


def _body(name, radius, mu, rotation, atmosphere=0, density=0, terrain=(0, 0), solid=True):
    return Body(name, radius, mu, rotation, atmosphere, density, terrain[0], terrain[1], solid)


# KSP 1 stock-system values. Atmosphere density is only an analytic fallback;
# forces exported by POS_Calibrate.ks take precedence when available.
STOCK_BODIES = {
    "sun": _body("Sun", 261_600_000, 1.1723328e18, 432_000, solid=False),
    "moho": _body("Moho", 250_000, 1.6860938e11, 1_210_000, terrain=(0, 6_800)),
    "eve": _body("Eve", 700_000, 8.1717302e12, 80_500, 90_000, 5.0, (0, 7_540)),
    "gilly": _body("Gilly", 13_000, 8.2894498e6, 28_255, terrain=(-250, 6_400)),
    "kerbin": _body("Kerbin", 600_000, 3.5316e12, 21_549.425, 70_000, 1.225, (-1_500, 5_000)),
    "mun": _body("Mun", 200_000, 6.5138398e10, 138_984.38, terrain=(0, 7_200)),
    "minmus": _body("Minmus", 60_000, 1.7658e9, 40_400, terrain=(0, 5_750)),
    "duna": _body("Duna", 320_000, 3.0136321e11, 65_517.859, 50_000, 0.060, (-800, 8_264)),
    "ike": _body("Ike", 130_000, 1.8568369e10, 65_517.862, terrain=(0, 12_750)),
    "dres": _body("Dres", 138_000, 2.1484489e10, 34_800, terrain=(0, 5_700)),
    "jool": _body("Jool", 6_000_000, 2.82528e14, 36_000, 200_000, 15.0, solid=False),
    "laythe": _body("Laythe", 500_000, 1.962e12, 52_980.879, 50_000, 0.8, (-1_000, 3_700)),
    "vall": _body("Vall", 300_000, 2.074815e11, 105_962.09, terrain=(0, 7_975)),
    "tylo": _body("Tylo", 600_000, 2.82528e12, 211_926.36, terrain=(0, 10_000)),
    "bop": _body("Bop", 65_000, 2.4868349e9, 544_507.4, terrain=(-250, 22_000)),
    "pol": _body("Pol", 44_000, 7.2170208e8, 901_902.6, terrain=(-250, 6_000)),
    "eeloo": _body("Eeloo", 210_000, 7.4410815e10, 19_460, terrain=(0, 3_900)),
}


def stock_body(name):
    key = str(name).strip().lower().removeprefix("the ")
    if key not in STOCK_BODIES:
        raise KeyError("unknown stock body: " + str(name))
    return STOCK_BODIES[key]


def load_body_calibration(path):
    """Overlay body constants exported by POS_Calibrate.ks."""
    calibrated = dict(STOCK_BODIES)
    path = Path(path)
    if not path.exists():
        return calibrated
    with path.open(newline="", encoding="utf-8-sig") as stream:
        for row in csv.DictReader(stream):
            key = row["name"].strip().lower().removeprefix("the ")
            base = calibrated.get(key, _body(row["name"], 1, 1, 0))
            calibrated[key] = replace(
                base,
                name=row["name"],
                radius=float(row["radius_m"]),
                mu=float(row["mu_m3_s2"]),
                rotation_period=float(row["rotation_period_s"]),
                atmosphere_height=float(row.get("atmosphere_height_m") or 0),
            )
    return calibrated


def default_body(name, repository_root=None):
    """Prefer a local POS_Calibrate export and fall back to stock constants."""
    root = Path(repository_root) if repository_root else Path(__file__).resolve().parents[2]
    bodies = load_body_calibration(root / "Script" / "POS_calibration" / "bodies.csv")
    key = str(name).strip().lower().removeprefix("the ")
    if key not in bodies:
        raise KeyError("unknown calibrated or stock body: " + str(name))
    return bodies[key]
