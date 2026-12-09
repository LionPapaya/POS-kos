"""Extract the simulation-relevant shape/configuration from a KSP craft file."""

from dataclasses import dataclass
import re
from pathlib import Path

from .math3d import Vec


@dataclass(frozen=True)
class StockEngineSpecification:
    """Stock KSP 1 closed-cycle/vacuum reference data for this craft."""

    vacuum_thrust_kn: float
    vacuum_isp_s: float
    propellants: tuple


# KSP 1.12.5 resource densities, in tonnes per resource unit. These match
# GameData/Squad/Resources/ResourcesGeneric.cfg in the reference install.
STOCK_RESOURCE_DENSITIES_T_PER_UNIT = {
    "LiquidFuel": 0.005,
    "Oxidizer": 0.005,
    "MonoPropellant": 0.004,
}


# Verified against the KSP part reference for the stock 1.12.5 parts. RAPIER
# figures are its closed-cycle mode, not an attempt to approximate its jet
# performance, which depends on speed and available intake air.
STOCK_ENGINE_SPECS = {
    "rapier": StockEngineSpecification(
        vacuum_thrust_kn=180.0, vacuum_isp_s=305.0,
        propellants=("LiquidFuel", "Oxidizer"),
    ),
    "nuclearengine": StockEngineSpecification(
        vacuum_thrust_kn=60.0, vacuum_isp_s=800.0,
        # The LV-N config declares LiquidFuel alone. Oxidizer in the same
        # vessel contributes mass but is never available to a NERV engine.
        propellants=("LiquidFuel",),
    ),
}


@dataclass(frozen=True)
class CraftSummary:
    name: str
    version: str
    size: Vec
    part_names: tuple
    positions: tuple
    module_names: tuple
    resource_amounts: dict

    @property
    def part_count(self):
        return len(self.part_names)

    @property
    def rapier_count(self):
        return sum(name.lower() == "rapier" for name in self.part_names)

    @property
    def nerv_count(self):
        return sum(name.lower() == "nuclearengine" for name in self.part_names)

    @property
    def reaction_wheel_count(self):
        return sum(name == "ModuleReactionWheel" for name in self.module_names)

    def resource_amount(self, resource_name):
        """Return the aggregate saved amount of a KSP resource in units."""
        return float(self.resource_amounts.get(str(resource_name), 0.0))

    def resource_mass_t(self, resource_name):
        """Return saved resource mass using stock KSP resource density."""
        density = STOCK_RESOURCE_DENSITIES_T_PER_UNIT.get(str(resource_name))
        if density is None:
            raise KeyError(f"no stock resource density for {resource_name!r}")
        return self.resource_amount(resource_name) * density

    def vacuum_propulsion(self, part_name):
        """Return count, aggregate thrust, and Isp for one stock part type."""
        key = str(part_name).lower()
        specification = STOCK_ENGINE_SPECS[key]
        count = sum(name.lower() == key for name in self.part_names)
        return count, count * specification.vacuum_thrust_kn, specification.vacuum_isp_s

    def vacuum_propellants(self, part_name):
        """Return the stock resource names consumed by this engine type."""
        return STOCK_ENGINE_SPECS[str(part_name).lower()].propellants

    def box_inertia(self, mass_tonnes):
        """Approximate principal inertia from the saved craft dimensions."""
        width, height, length = self.size.x, self.size.y, self.size.z
        return Vec(
            mass_tonnes * (height * height + length * length) / 12,
            mass_tonnes * (width * width + length * length) / 12,
            mass_tonnes * (width * width + height * height) / 12,
        )


def _vector(value):
    parts = [float(item.strip()) for item in value.split(",")]
    if len(parts) != 3:
        raise ValueError("expected a three-component craft vector")
    return Vec(*parts)


def parse_craft(path):
    text = Path(path).read_text(encoding="utf-8-sig")
    name_match = re.search(r"^ship\s*=\s*(.+)$", text, re.MULTILINE)
    version_match = re.search(r"^version\s*=\s*(.+)$", text, re.MULTILINE)
    size_match = re.search(r"^size\s*=\s*(.+)$", text, re.MULTILINE)
    if not (name_match and version_match and size_match):
        raise ValueError("craft header is incomplete")

    part_names = []
    positions = []
    module_names = []
    resource_amounts = {}
    lines = text.splitlines()
    index = 0
    while index < len(lines):
        if lines[index].strip() != "PART":
            index += 1
            continue
        index += 1
        while index < len(lines) and lines[index].strip() != "{":
            index += 1
        depth = 0
        block = []
        while index < len(lines):
            line = lines[index]
            depth += line.count("{") - line.count("}")
            block.append(line)
            index += 1
            if depth == 0:
                break
        block_text = "\n".join(block)
        part_match = re.search(r"^\s*part\s*=\s*([^_\n]+)", block_text, re.MULTILINE)
        pos_match = re.search(r"^\s*pos\s*=\s*([^\n]+)", block_text, re.MULTILINE)
        if part_match:
            part_names.append(part_match.group(1).strip())
            positions.append(_vector(pos_match.group(1)) if pos_match else Vec(0, 0, 0))
        module_names.extend(re.findall(r"^\s*name\s*=\s*(ModuleReactionWheel)\s*$", block_text, re.MULTILINE))
        for resource_block in re.findall(r"\bRESOURCE\s*\{([^{}]*)\}", block_text, re.DOTALL):
            resource_name = re.search(r"^\s*name\s*=\s*(\S+)\s*$", resource_block, re.MULTILINE)
            amount = re.search(r"^\s*amount\s*=\s*([\d.eE+-]+)", resource_block, re.MULTILINE)
            if resource_name and amount:
                name = resource_name.group(1)
                resource_amounts[name] = resource_amounts.get(name, 0.0) + float(amount.group(1))

    return CraftSummary(
        name=name_match.group(1).strip(),
        version=version_match.group(1).strip(),
        size=_vector(size_match.group(1)),
        part_names=tuple(part_names),
        positions=tuple(positions),
        module_names=tuple(module_names),
        resource_amounts=resource_amounts,
    )
