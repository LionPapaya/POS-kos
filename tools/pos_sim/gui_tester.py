"""Experimental, incomplete source-driven GUI workbench for POS windows.

Run ``tools/test-pos gui`` and open the displayed localhost address.  The
workbench uses the same hosted KerboScript runtime as POS5, but renders the
resulting kOS widget tree in a browser.  The panel at left supplies spacecraft
and guidance data; the right-hand panel is *not* a second implementation of
the POS UI--it is the live tree created by the checked-in ``.ks`` functions.

This is a diagnostic aid, not a KSP/Unity renderer or a flight authority.
It necessarily omits game-engine timing, Unity layout details, and live-vessel
effects. Validate GUI and vehicle behavior in KSP before treating it as ready.
"""

from __future__ import annotations

import argparse
from dataclasses import dataclass
from http import HTTPStatus
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import math
from pathlib import Path
import threading
import webbrowser

from .kos_gui import BoxHost, ButtonHost, PopupMenuHost, SliderHost, TextFieldHost
from .kos_script_runtime import ScriptRuntime
from .pos5_host import Pos5Host
from .bodies import default_body


ROOT = Path(__file__).resolve().parents[2]
GUI_LIBRARY = "0:/Libraries/Poseidon_SSTO/gui.ks"


@dataclass(frozen=True)
class Control:
    name: str
    label: str
    kind: str = "number"
    minimum: float | None = None
    maximum: float | None = None
    step: float | None = None
    options: tuple[str, ...] = ()

    def to_dict(self):
        return {
            "name": self.name,
            "label": self.label,
            "kind": self.kind,
            "min": self.minimum,
            "max": self.maximum,
            "step": self.step,
            "options": list(self.options),
        }


class Timestamp:
    @property
    def clock(self):
        return "12:34:56"


class GuiWorkbench:
    """Build POS windows from the real KerboScript source on demand."""

    VIEWS = {
        "main": "POS launcher",
        "reentry": "Re-entry display",
        "lsit": "TEAM / final / rollout display",
        "ascent": "Ascent manager",
        "team": "TEAM DAP telemetry",
        "terminal": "Terminal route telemetry",
        "aerobrake": "Aerobrake assistant",
        "docking": "Docking controls",
        "rsvp": "Orbital maneuver inputs",
    }

    CONTROLS = {
        "main": (),
        "reentry": (
            Control("mode", "Display mode", "select", options=(
                "SETUP", "TRAJ 1 V/SIT", "TRAJ 2 V/SIT", "TRAJ 3 V/SIT",
                "TRAJ 4 V/SIT", "TRAJ 5 V/SIT",
            )),
            Control("preview_path", "Synthetic descent path preview", "checkbox"),
            Control("alt", "Vehicle altitude (m)", minimum=0, maximum=90000, step=100),
            Control("spd", "Vehicle speed (m/s)", minimum=0, maximum=4000, step=10),
            Control("guid_alt", "Predicted altitude (m)", minimum=0, maximum=90000, step=100),
            Control("guid_spd", "Predicted speed (m/s)", minimum=0, maximum=4000, step=10),
            Control("range_remaining", "TEAM range remaining (m)", minimum=0, maximum=1100000, step=1000),
            Control("pitch", "Pitch (deg)", minimum=-180, maximum=180, step=1),
            Control("yaw", "Heading (deg)", minimum=0, maximum=360, step=1),
            Control("roll", "Roll (deg)", minimum=-180, maximum=180, step=1),
            Control("mach", "Mach", minimum=0, maximum=30, step=.1),
            Control("aoa", "AoA (deg)", minimum=-30, maximum=90, step=.5),
            Control("ld", "L/D", minimum=0, maximum=10, step=.1),
        ),
        "ascent": (
            Control("recovery_mode", "Recovery fixture (synthetic)", "select", options=("nominal", "runway_abort", "rtls", "atr", "ato", "aed", "edr", "contingency_abort")),
            Control("phase", "Flight / recovery phase", "select", options=("launch", "rotate", "ascent_alignment", "speed_build", "high_altitude_climb", "nerv_assist", "closed_cycle_climb", "apoapsis_build", "coast_align", "insert", "complete", "initialize", "takeoff_escape", "turnback", "handoff", "runway_selected", "nominal_continue", "nerv_only_escape", "orbital_hold", "select_runway", "energy_transit", "powered_replan", "capture", "TEAM", "passive_return", "align_return", "return_burn", "verify_return", "entry_handoff", "energy_assessment", "orbit_raise", "orbit_coast", "orbit_insert", "entry_coast", "powered_entry", "site_search", "glide", "emergency_glide", "final", "emergency_final", "ocean_approach", "ocean_ditch", "ground_stop")),
            Control("dap_mode", "DAP mode", "select", options=("AUTO", "CSS", "OFF")),
            Control("alt", "Vehicle altitude (m)", minimum=0, maximum=100000, step=100),
            Control("spd", "Vehicle speed (m/s)", minimum=0, maximum=3000, step=10),
            Control("vertical_speed", "Vertical speed (m/s)", minimum=-500, maximum=1000, step=1),
            Control("pitch", "Pitch (deg)", minimum=-90, maximum=90, step=1),
            Control("pitch_command", "Command pitch (deg)", minimum=-90, maximum=90, step=1),
            Control("yaw", "Heading (deg)", minimum=0, maximum=360, step=1),
            Control("heading_command", "Command heading (deg)", minimum=0, maximum=360, step=1),
            Control("apoapsis", "Apoapsis (m)", minimum=0, maximum=200000, step=100),
            Control("periapsis", "Periapsis (m)", minimum=-100000, maximum=150000, step=100),
            Control("eta_apoapsis", "ETA apoapsis (s)", minimum=0, maximum=1000, step=1),
            Control("burn_seconds", "Insertion burn estimate (s)", minimum=0, maximum=300, step=1),
            Control("speed_rate", "Airspeed trend (m/s/s)", minimum=-10, maximum=20, step=.1),
            Control("apo_rate", "Apoapsis trend (m/s)", minimum=-100, maximum=1000, step=1),
            Control("peri_rate", "Periapsis trend (m/s)", minimum=-100, maximum=1000, step=1),
        ),
        "lsit": (
            Control("phase", "Terminal-route phase", "select", options=("intercept", "downwind", "base", "final", "rollout")),
            Control("craft_along", "Craft distance before threshold (m)", minimum=-3000, maximum=150000, step=10),
            Control("craft_cross", "Craft centerline offset left (m)", minimum=-10000, maximum=10000, step=1),
            Control("alt", "Vehicle altitude (m)", minimum=0, maximum=30000, step=100),
            Control("spd", "Vehicle speed (m/s)", minimum=0, maximum=2000, step=10),
            Control("heading", "Ground track (deg)", minimum=0, maximum=360, step=1),
            Control("target_along", "Target along track (m)", minimum=-50000, maximum=350000, step=100),
            Control("target_cross", "Target cross track (m)", minimum=-150000, maximum=150000, step=100),
        ),
        "team": (
            Control("dap_mode", "DAP mode", "select", options=("auto", "css", "off")),
            Control("str_mode", "Steering mode", "select", options=("aoa", "aerostr", "vector")),
            Control("pitch", "Command pitch", minimum=-90, maximum=90, step=.1),
            Control("heading", "Command heading", minimum=0, maximum=360, step=.1),
            Control("roll", "Command roll", minimum=-180, maximum=180, step=.1),
            Control("aoa", "Target AoA", minimum=-30, maximum=90, step=.1),
            Control("bank", "Target bank", minimum=-180, maximum=180, step=.1),
            Control("throttle", "Command throttle", minimum=0, maximum=1, step=.01),
        ),
        "terminal": (
            Control("phase", "Route phase", "select", options=("intercept", "hold", "downwind", "base", "final", "go_around")),
            Control("distance", "Target distance (m)", minimum=0, maximum=500000, step=100),
            Control("remaining", "Remaining distance (m)", minimum=0, maximum=500000, step=100),
            Control("target_alt", "Target altitude (m)", minimum=0, maximum=50000, step=100),
            Control("vertical_speed", "Target vertical speed (m/s)", minimum=-100, maximum=100, step=.1),
            Control("energy_margin", "Energy margin (m)", minimum=-50000, maximum=50000, step=100),
            Control("target_energy", "Target energy (m)", minimum=0, maximum=100000, step=100),
            Control("aoa", "Target AoA", minimum=-30, maximum=90, step=.1),
            Control("bank", "Target bank", minimum=-180, maximum=180, step=.1),
            Control("bias", "Pitch bias", minimum=-45, maximum=45, step=.1),
            Control("throttle", "Throttle", minimum=0, maximum=1, step=.01),
            Control("runway_change_allowed", "Allow runway change", "checkbox"),
        ),
        "aerobrake": (
            Control("phase", "Phase", "select", options=("coast_to_atmosphere", "aerobraking", "complete")),
            Control("alt", "Altitude (m)", minimum=0, maximum=120000, step=100),
            Control("apoapsis", "Apoapsis (m)", minimum=0, maximum=1000000, step=100),
            Control("periapsis", "Periapsis (m)", minimum=-100000, maximum=200000, step=100),
            Control("aoa", "AoA target (deg)", minimum=-30, maximum=90, step=.1),
            Control("bank", "Bank slider value", minimum=-120, maximum=120, step=1),
        ),
        "docking": (),
        "rsvp": (),
    }

    DEFAULTS = {
        "main": {},
        # Start above the first page's maximum energy so its synthetic descent
        # preview is ahead of the shuttle. Explicit flight controls still clip
        # passed/off-page samples through the real GUI display function.
        "reentry": {"mode": "TRAJ 1 V/SIT", "preview_path": True, "alt": 40000, "spd": 2250, "guid_alt": 52000, "guid_spd": 2200, "range_remaining": 480000, "pitch": 12, "yaw": 90, "roll": 0, "mach": 7.5, "aoa": 35, "ld": 2.1},
        "ascent": {"phase": "high_altitude_climb", "dap_mode": "AUTO", "alt": 16400, "spd": 1120, "vertical_speed": 124, "pitch": 10.3, "pitch_command": 9.8, "yaw": 90.4, "heading_command": 90, "apoapsis": 19000, "periapsis": -50000, "eta_apoapsis": 42, "burn_seconds": 30, "speed_rate": 4.2, "apo_rate": 285, "peri_rate": 100},
        "lsit": {"phase": "downwind", "alt": 9000, "spd": 650, "heading": 90, "target_along": 80000, "target_cross": 5000},
        "team": {"dap_mode": "auto", "str_mode": "aoa", "pitch": 13, "heading": 91, "roll": 0, "aoa": 32, "bank": -25, "throttle": .62},
        "terminal": {"phase": "downwind", "distance": 120000, "remaining": 180000, "target_alt": 8500, "vertical_speed": -18, "energy_margin": 1400, "target_energy": 8000, "aoa": 35, "bank": -20, "bias": 2, "throttle": .25, "runway_change_allowed": True},
        "aerobrake": {"phase": "aerobraking", "alt": 48000, "apoapsis": 200000, "periapsis": 35000, "aoa": 35, "bank": 0},
        "docking": {},
        "rsvp": {},
    }

    def __init__(self, repository_root=ROOT):
        self.repository_root = Path(repository_root)
        self.lock = threading.RLock()
        self.view = "reentry"
        self.values = dict(self.DEFAULTS[self.view])
        self.host = None
        self.runtime = None
        self.error = ""
        self.rebuild()

    @staticmethod
    def _number(value):
        if isinstance(value, bool):
            return value
        try:
            return float(value)
        except (TypeError, ValueError):
            return value

    def _set(self, name, value):
        self.runtime.globals[name.lower()] = value

    def _get(self, name):
        return self.runtime.globals.get_value(name)

    def _base_runtime(self):
        self.host = Pos5Host(self.repository_root)
        self.runtime = ScriptRuntime(self.repository_root, self.host)
        self.host.attach_runtime(self.runtime)
        self._set("timestamp", lambda: Timestamp())
        self._set("rgba", lambda red, green, blue, alpha: f"rgba({round(red*255)},{round(green*255)},{round(blue*255)},{alpha})")
        self._set("str_to_num", lambda value: float(value) if str(value).strip() else 0.0)
        self._set("clearscreen", lambda: self.host.console.clear())
        self._set("all_vessels", [])
        self._set("buildlist", lambda _kind: [])
        self._set("pitch_for", lambda: float(self.values.get("pitch", 0)))
        self._set("compass_for", lambda: float(self.values.get("yaw", 90)))
        self._set("roll_for", lambda: float(self.values.get("roll", 0)))
        self._set("calc_aoa", lambda: float(self.values.get("aoa", 0)))
        self._set("addons", {"far": {"mach": float(self.values.get("mach", 0))}})
        self._set("dap", self._dap())
        self._set("dapthrottle", float(self.values.get("throttle", 0)))
        self._set("location", "KSC")
        self._set("runway_nr", "09")
        self._set("runway_heading", 90.0)
        self.runtime.load_path(GUI_LIBRARY)

    def _dap(self):
        pitch = float(self.values.get("pitch", 0))
        heading = float(self.values.get("heading", self.values.get("yaw", 90)))
        roll = float(self.values.get("roll", 0))
        aoa = float(self.values.get("aoa", 0))
        bank = float(self.values.get("bank", 0))
        return {
            "dap_mode": self.values.get("dap_mode", "auto"),
            "str_mode": self.values.get("str_mode", "aoa"),
            "css": {"pitch_out": pitch, "yaw_out": heading, "roll_out": roll},
            "aoa": {"aoa_pitch": pitch, "aoa_yaw": heading, "aoa_roll": roll, "target_aoa": aoa, "smooth_target_aoa": aoa - 1, "target_bank": bank, "smooth_target_bank": bank - 1, "base_pitch": self.values.get("bias", 0)},
            "aerostr": {"targetPitch": pitch, "targetDirection": heading, "targetRoll": roll},
            "envelope": {"state": "nominal", "terrain_state": "clear", "terrain_worst_clearance": 950.0},
        }

    def rebuild(self):
        with self.lock:
            self.error = ""
            try:
                self._base_runtime()
                getattr(self, f"_build_{self.view}")()
            except Exception as error:  # shown in the tool; never hidden behind a blank preview
                self.error = f"{type(error).__name__}: {error}"

    def select(self, view, values=None):
        with self.lock:
            if view not in self.VIEWS:
                raise ValueError(f"unknown GUI view {view!r}")
            self.view = view
            self.values = dict(self.DEFAULTS[view])
            if values:
                self.values.update({key: self._number(value) for key, value in values.items()})
            self.rebuild()

    def configure(self, values):
        with self.lock:
            self.values.update({key: self._number(value) for key, value in values.items()})
            self.rebuild()

    def _build_main(self):
        # Supply the launcher state normally initialized by POS.ks.
        self._set("main_step", "ask_Step")
        self._get("create_main_gui")()

    def _build_reentry(self):
        gui = self.host.gui(800)
        gui.show()
        self._set("reentry_gui", gui)
        self._get("create_reentry_gui")()
        prediction_path = self._synthetic_descent_path(self.values["mode"])
        path_visible = self.values.get("preview_path", True) and bool(prediction_path)
        inputs = {
            "mode": self.values["mode"], "alt": self.values["alt"], "spd": self.values["spd"],
            "guid_alt": self.values["guid_alt"], "guid_spd": self.values["guid_spd"],
            "guid_pos": 0, "guid_pos_valid": False,
            "prediction_path": prediction_path if path_visible else [],
            "prediction_path_valid": path_visible,
            "range_remaining": self.values["range_remaining"], "pitch": self.values["pitch"],
            "yaw": self.values["yaw"], "roll": self.values["roll"], "mach": self.values["mach"],
            "aoa": self.values["aoa"], "l/d": self.values["ld"],
        }
        self._get("update_reentry_gui")(inputs)

    def _synthetic_descent_path(self, mode):
        """Return an explicitly synthetic 16-point trace for layout preview."""
        if not mode.startswith("TRAJ ") or not mode.endswith(" V/SIT"):
            return []
        page = int(mode.split()[1])
        prefix = f"entry_nominal_traj{page}_"
        energy_min = self._get(prefix + "energy_min")
        energy_max = self._get(prefix + "energy_max")
        range_min = self._get(prefix + "range_min")
        range_max = self._get(prefix + "range_max")
        span = range_max - range_min
        points = []
        for index in range(16):
            fraction = index / 15
            # Order the points in descent direction: energy and remaining
            # range both decrease from the upper-right toward the lower-left.
            energy = energy_max - (energy_max - energy_min) * fraction
            range_fraction = 0.90 - 0.80 * fraction + 0.08 * math.sin(math.pi * fraction)
            points.append({
                "energy": energy,
                "range": range_min + span * range_fraction,
            })
        return points

    def _build_lsit(self):
        values = self.values
        from .bodies import default_body
        self.host.body = default_body("Kerbin")
        # Give the real L/SIT helper functions an approach-shaped location and
        # route.  Geometry itself stays in gui.ks; these are simply the live
        # vessel/runway/route inputs that POS normally supplies in flight.
        latitude = -0.05 + math.degrees(float(values.get("craft_cross", 0)) / self.host.body.radius)
        longitude = -74.70 - math.degrees(float(values.get("craft_along", 0)) / self.host.body.radius)
        radius = self.host.body.radius + float(values["alt"])
        lat_r = math.radians(latitude)
        lon_r = math.radians(longitude)
        from .math3d import Vec
        self.host.state.position = Vec(
            radius * math.cos(lat_r) * math.cos(lon_r),
            radius * math.cos(lat_r) * math.sin(lon_r),
            radius * math.sin(lat_r),
        )
        from .math3d import cross
        east = Vec(-math.sin(lon_r), math.cos(lon_r), 0)
        north = Vec(-math.sin(lat_r)*math.cos(lon_r), -math.sin(lat_r)*math.sin(lon_r), math.cos(lat_r))
        heading_r = math.radians(float(values["heading"]))
        surface_velocity = (north*math.cos(heading_r)+east*math.sin(heading_r))*float(values["spd"])
        self.host.state.velocity = surface_velocity + cross(self.host.body.angular_velocity, self.host.state.position)
        runway_start = self.host.latlng(-0.05, -74.70)
        runway_end = self.host.latlng(-0.05, -74.70 + math.degrees(2500/self.host.body.radius))
        target = self.host.latlng(
            -0.05 + math.degrees(float(values["target_cross"]) / self.host.body.radius),
            -74.70 + math.degrees(float(values["target_along"]) / (self.host.body.radius * math.cos(lat_r))),
        )
        self._set("runway_start", runway_start)
        self._set("runway_end", runway_end)
        self._set("runway_heading", 90.0)
        self._set("runway_altitude", 70.0)
        self._set("compass_for_prograde", lambda: float(values["heading"]))
        self._set("calcdistance_m", self._geo_distance)
        self._set("heading_between", self._geo_heading)
        self._set("normalized_heading_error", lambda heading, reference: (heading - reference + 180) % 360 - 180)
        route = {
            "phase": values["phase"], "hold_index": 0,
            "hold_points": [target, target, target, target],
            "downwind_fix": target, "base_fix": target, "final_fix": target,
        }
        if values["phase"] == "rollout":
            route["phase"] = "final"
            self.host.state.landed = True
            # Host fixtures only: no real controller or logger is virtualized.
        self._set("terminal_route", route)
        self._set("calculate_glideslope_alt", lambda distance: distance * .05)
        self._set("brakes", values["phase"] == "rollout")
        self._set("landing_ground_contact_seen", values["phase"] == "rollout")
        self._set("terminal_route_current_target", lambda _route: target)
        gui = self.host.gui(800)
        gui.show()
        self._set("reentry_gui", gui)
        self._set("step", "TEAM")
        self._get("create_reentry_gui")()
        self._get("update_reentry_gui")({
            "mode": "L/SIT 1", "alt": values["alt"], "spd": values["spd"],
            "guid_alt": 0, "guid_spd": 0, "guid_pos": 0, "guid_pos_valid": False,
            "pitch": 0, "yaw": values["heading"], "roll": 0, "mach": 0,
            "aoa": 0, "l/d": 0,
        })

    @staticmethod
    def _geo_distance(first, second):
        lat_1, lon_1 = math.radians(first.lat), math.radians(first.lng)
        lat_2, lon_2 = math.radians(second.lat), math.radians(second.lng)
        angle = math.acos(max(-1, min(1, math.sin(lat_1) * math.sin(lat_2) + math.cos(lat_1) * math.cos(lat_2) * math.cos(lon_2 - lon_1))))
        return 600_000 * angle

    @staticmethod
    def _geo_heading(first, second):
        lat_1, lon_1 = math.radians(first.lat), math.radians(first.lng)
        lat_2, lon_2 = math.radians(second.lat), math.radians(second.lng)
        return (math.degrees(math.atan2(math.sin(lon_2 - lon_1) * math.cos(lat_2), math.cos(lat_1) * math.sin(lat_2) - math.sin(lat_1) * math.cos(lat_2) * math.cos(lon_2 - lon_1))) + 360) % 360

    def _build_ascent(self):
        values = self.values
        # Synthetic inputs to the actual display, not a reimplementation of
        # ascent dynamics. Command collection is exercised separately in tests.
        craft_path = self.repository_root / "Script/Libraries/Poseidon_SSTO/craft_Poseidon_SSTO.ks"
        craft_source = craft_path.read_text(encoding="utf-8-sig")
        takeoff_start = craft_source.index('Poseidon_SSTO:add("Takeoff",lex(')
        takeoff_end = craft_source.index("\n)).", takeoff_start) + len("\n)).")
        self.runtime.load_source(
            "global Poseidon_SSTO is lex().\n" + craft_source[takeoff_start:takeoff_end] +
            "\nglobal AVES is Poseidon_SSTO.",
            "production-takeoff-config",
        )
        takeoff_model = self._get("aves")["Takeoff"]
        self._load_function("Libraries/Poseidon_SSTO/craft_Poseidon_SSTO.ks",
                            "takeoff_roll_calibration")
        self._set("aves", {"Ascent": {"speed_build_target": 440, "closed_cycle_min_altitude": 23000,
                                      "rapier_cutoff_apoapsis": 57000},
                           "Speed": {"Rotate": 110}, "Takeoff": takeoff_model})
        self._set("confirm_in", True)
        self._set("step", "launch")
        self._set("lastest_status", "Synthetic workbench preview")
        self._get("create_assent_gui")()
        phase = values["phase"]
        circ = phase in ("coast_align", "insert", "complete")
        page = self._get("ascent_display_page")("ato" if circ else phase, phase if circ else "", circ)
        pitch_error = abs(float(values["pitch"]) - float(values["pitch_command"]))
        heading_error = abs((float(values["yaw"]) - float(values["heading_command"]) + 180) % 360 - 180)
        inputs = {
            "ut": 158, "elapsed": 158, "phase": phase, "page": page, "finished": phase == "complete",
            "recovery": False, "outcome": "synthetic_preview", "dap_mode": values["dap_mode"], "protection": "normal",
            "altitude": values["alt"], "airspeed": values["spd"], "surface_speed": values["spd"],
            "vertical_speed": values["vertical_speed"], "apoapsis": values["apoapsis"], "periapsis": values["periapsis"],
            "orbit_valid": True, "inclination": .2, "eta_apoapsis": values["eta_apoapsis"], "target_ap": 80000, "target_pe": 80000,
            "target_inc": 0, "climb_alt": 20000, "climb_speed": 1500, "cutoff_ap": 80500,
            "pitch": values["pitch"], "heading": values["yaw"], "pitch_command": values["pitch_command"],
            "heading_command": values["heading_command"], "command_valid": values["dap_mode"] == "AUTO",
            "command_kind": "angles" if values["dap_mode"] == "AUTO" else "none",
            "attitude_error": max(pitch_error, heading_error), "progress_valid": True,
            "speed_rate": values["speed_rate"], "apo_rate": values["apo_rate"], "peri_rate": values["peri_rate"],
            "throttle": 0 if phase == "coast_align" else 1, "rapier_mode": "AIR" if page in ("ASCENT 1 / 2", "TAKEOFF") else "CLOSED",
            "rapiers": not circ and phase != "apoapsis_build", "nervs": phase not in ("launch", "rotate", "speed_build", "high_altitude_climb"),
            "downrange": 68000, "burn_seconds": values["burn_seconds"], "alignment": max(pitch_error, heading_error),
            "insertion_valid": circ and phase != "complete", "remaining_dv": 154,
            "burn_window_seconds": max(0,values["eta_apoapsis"]-values["burn_seconds"]/2-15),
            "insertion_altitude_ready": True,
            "vr_speed": 110, "v1_called": False, "v1_actual_speed": -1,
            "stop_reference_valid": 13 <= values["spd"] <= 113.6,
            "stop_reference_m": .055*values["spd"]**2+30,
        }
        inputs["v1_prediction"] = self._get("ascent_display_v1_prediction")(
            1500, values["spd"], 69.5, 110, self._get("aves")["Takeoff"])
        inputs["v1_estimate"] = inputs["v1_prediction"]["speed"]
        inputs["health"] = self._get("ascent_display_health")(inputs)
        if values.get("recovery_mode", "nominal") != "nominal":
            self._build_recovery_inputs(inputs)
        self._get("update_assent_gui")(inputs)

    def _build_recovery_inputs(self, inputs):
        """Synthetic state into the real passive collector/model/render path."""
        mode = self.values["recovery_mode"]
        phase = self.values["phase"]
        defaults = {"runway_abort": "initialize", "rtls": "turnback", "atr": "runway_selected",
                    "ato": "coast_align", "aed": "energy_transit", "edr": "verify_return",
                    "contingency_abort": "ocean_approach"}
        if phase in ("launch", "rotate", "high_altitude_climb"):
            phase = defaults[mode]
        inputs["phase"] = phase
        self._set("step", mode)
        self._set("t0", 0)
        self._set("alt", {"radar": float(self.values["alt"])})
        self._set("compass_for_prograde", lambda: float(self.values["yaw"]))
        self._set("calcdistance_m", self._geo_distance)
        self._set("heading_between", self._geo_heading)
        self._set("normalized_heading_error", lambda a, b: (a-b+180) % 360-180)
        self._load_function("Libraries/Poseidon_SSTO/recovery_orbit.ks", "recovery_orbit_config")
        self._load_function("Libraries/Poseidon_SSTO/recovery_aed.ks", "recovery_aed_config")
        self._get("aves")["Abort"] = {"RunwayStop": {"stop_speed": 1}, "RTLS": {
            "reciprocal_heading_tolerance": 10, "minimum_turn_speed": 120, "handoff_minimum_altitude": 1000}}
        self._get("ascent_display_init")()
        origin = self.host.latlng(-.05, -74.7)
        finish = self.host.latlng(-.05, -74.5)
        # Sample observed positions, not a guidance prediction or flight model.
        track = [origin, self.host.latlng(-.05, -74.5), self.host.latlng(-.05, -74.3),
                 self.host.latlng(0, -74.22), self.host.latlng(.07, -74.25),
                 self.host.latlng(.09, -74.4), self.host.latlng(.09, -74.5)]
        track = track if phase in ('handoff', 'complete') else track[:5]
        current = track[-1]
        radius = self.host.body.radius + float(self.values['alt'])
        lat_r, lon_r = math.radians(current.lat), math.radians(current.lng)
        from .math3d import Vec
        self.host.state.position = Vec(radius*math.cos(lat_r)*math.cos(lon_r),
                                       radius*math.cos(lat_r)*math.sin(lon_r), radius*math.sin(lat_r))
        self._get('ascent_display_state')['recovery_track'] = track
        self._get('ascent_display_state')['recovery_track_ut'] = 0
        candidates = [dict(location="Site A", runway_num="09", distance_m=42000,
                           heading_error=20, penalty_m=0, score=49000, eligible=True),
                      dict(location="Site B", runway_num="27", distance_m=35000,
                           heading_error=140, penalty_m=50000, score=134000, eligible=True),
                      dict(location="Site C", runway_num="18", distance_m=415000,
                           heading_error=-1, penalty_m=0, score=-1, eligible=False)]
        if mode == "edr":
            for row, distance in zip(candidates, (96000, 148000, 422000)):
                row["score"] = row["distance_m"] = distance
        target = dict(selected=True, location="Site A", runway_num="09", start=origin,
                      end=finish, heading=90, altitude=73, score=49000,
                      candidates=candidates, assessment_ut=0, search_complete=True,
                      selection_rule="footprint_distance" if mode == "edr" else "range_heading_penalty")
        state = dict(active=phase != "complete", mode=mode, phase=phase,
                     scenario=dict(rapiers_out=2, nervs_out=1 if mode == "edr" else 0),
                     departure_runway=dict(start=origin, end=finish, heading=90, altitude=73),
                     target=target, result=dict(success=False, reason="synthetic_fixture"),
                     handoff=dict(started=False, complete=False),
                     runway_stop=dict(required_stop_distance_m=617, runway_remaining_m=1050, model_valid=True),
                     power=dict(usable=True), orbit_budget=dict(possible=True),
                     aed_energy_margin=1200, aed_capture_reason="live_TEAM_intake", aed_desired_vs=-20,
                     aed_bank_limit=70, aed_search=dict(reason="searching"))
        if phase == "handoff":
            state["display_handoff_position"] = current
            state["display_handoff_ut"] = 0
        self._set("abort_state", state)
        self._get("ascent_recovery_collect")(inputs, state)

    def _build_team(self):
        self._set("step", "TEAM")
        self._get("update_team_dap_gui")()

    def _build_terminal(self):
        values = self.values
        self._set("terminal_route", {"phase": values["phase"]})
        self._set("terminal_route_debug", {
            "target_location": "KSC", "target_runway": "09", "phase": values["phase"], "side": "left", "hold_laps": 1,
            "target_distance": values["distance"], "remaining_distance": values["remaining"], "target_altitude": values["target_alt"],
            "desired_vertical_speed": values["vertical_speed"], "energy_margin": values["energy_margin"], "target_energy": values["target_energy"],
            "target_aoa": values["aoa"], "pitch_bias": values["bias"], "throttle": values["throttle"], "airbrake": False, "gear": False, "Pid_log": "preview",
        })
        self._set("runway_nr", "09")
        self._set("terminal_route_available_runways", lambda _location: ["09", "27"])
        self._set("terminal_route_runway_change_allowed", lambda _route: bool(values["runway_change_allowed"]))
        self._get("update_terminal_route_gui")()

    def _build_aerobrake(self):
        # This panel is declared inline in the aerobrake program instead of a
        # reusable function.  Give its real entrypoint an atmospheric orbit,
        # stop after its first setup pass, then fill the same global labels
        # that its control loop owns.  No layout or widget is reconstructed
        # here--both originate in Poseidon_SSTO_Aerobrake.ks.
        self.host.body = default_body("Kerbin", self.repository_root)
        periapsis = self.host.body.radius + 30_000
        apoapsis = self.host.body.radius + 100_000
        semimajor = (periapsis + apoapsis) / 2
        self.host.state.position = self.host.state.position.normalized * apoapsis
        self.host.state.velocity = self.host.state.velocity.normalized * math.sqrt(
            self.host.body.mu * (2 / apoapsis - 1 / semimajor)
        )
        previous_limit = self.host.maximum_loop_iterations
        self.host.maximum_loop_iterations = 0
        try:
            self.runtime.load_path("0:/Poseidon_SSTO/Poseidon_SSTO_Aerobrake.ks")
        except RuntimeError as error:
            # Execute one real control pass, then stop the indefinite flight
            # loop while retaining the widgets it created.
            if str(error) != "unbounded KerboScript UNTIL loop":
                raise
        finally:
            self.host.maximum_loop_iterations = previous_limit
        phase = self.values["phase"]
        self._get("aerobrake_phase_label").text = "Phase: " + phase
        self._get("aerobrake_altitude_label").text = (
            "Altitude / atmosphere: " + str(round(self.values["alt"])) + " / 70000 m"
        )
        self._get("aerobrake_apsis_label").text = (
            "Ap / Pe: " + str(round(self.values["apoapsis"])) + " / "
            + str(round(self.values["periapsis"])) + " m"
        )
        self._get("aerobrake_aoa_label").text = (
            "AoA target / actual: " + str(round(self.values["aoa"], 1)) + " / "
            + str(round(self.values["aoa"], 1)) + " deg"
        )
        self._get("aerobrake_bank_label").text = (
            "Bank: " + str(round(self.values["bank"], 1)) + " deg  (-120 to +120)"
        )
        self._get("aerobrake_bank_slider").value = float(self.values["bank"])

    def _load_function(self, relative, function):
        """Load one real function without starting the entrypoint below it."""
        source = (self.repository_root / "Script" / relative).read_text(encoding="utf-8-sig")
        marker = "function " + function.lower()
        start = source.lower().find(marker)
        if start < 0:
            raise ValueError(f"{function} is not present in {relative}")
        brace = source.find("{", start)
        depth = 0
        in_string = False
        escaped = False
        for index in range(brace, len(source)):
            char = source[index]
            if in_string:
                if escaped:
                    escaped = False
                elif char == "\\\\":
                    escaped = True
                elif char == '"':
                    in_string = False
                continue
            if char == '"':
                in_string = True
            elif char == "{":
                depth += 1
            elif char == "}":
                depth -= 1
                if depth == 0:
                    self.runtime.load_source(source[start:index + 1], f"0:/{relative}:{function}")
                    return
        raise ValueError(f"unclosed function {function} in {relative}")

    def _build_docking(self):
        self._set("docking_control_gui", 0)
        self._set("docking_pause_button", 0)
        self._set("docking_paused", False)
        self._set("docking_running", True)
        self._load_function("Poseidon_SSTO/Poseidon_SSTO_Docking.ks", "docking_create_control_gui")
        self._load_function("Poseidon_SSTO/Poseidon_SSTO_Docking.ks", "docking_toggle_pause")
        self._load_function("Poseidon_SSTO/Poseidon_SSTO_Docking.ks", "docking_abort")
        self._get("docking_create_control_gui")()

    def _build_rsvp(self):
        # The real function waits for an operator.  Supplying confirmation
        # beforehand gets the setup tree without changing its source.
        self._set("confirm_in", True)
        self._set("om_target", "Kerbin")
        self._set("om_target_type", "Body")
        self._set("om_nodes", "both")
        self._set("om_orbit_type", "circular")
        self._set("om_orbit_orientation", "prograde")
        self._load_function("Libraries/Poseidon_SSTO/gui.ks", "get_inputs_rsvp")
        # RSVP intentionally waits for an operator in a local variable.  Run
        # exactly through its setup and stop at that first wait; the widget
        # tree is already complete and remains live for the workbench.
        self.host.maximum_loop_iterations = 0
        try:
            self._get("get_inputs_rsvp")()
        except RuntimeError as error:
            if "unbounded KerboScript UNTIL loop" not in str(error):
                raise

    def interact(self, widget_id, value=None):
        with self.lock:
            if self.error:
                return
            widget = next((gui.find(widget_id) for gui in self.host.guis if gui.find(widget_id)), None)
            if widget is None:
                raise ValueError(f"unknown widget {widget_id!r}")
            if isinstance(widget, ButtonHost) and not isinstance(widget, PopupMenuHost):
                widget.activate()
                if self.view == "ascent" and widget in (
                    self._get("ascent_recovery_view_button"), self._get("ascent_recovery_table_next")
                ):
                    # Flight refreshes this passive view at 2 Hz; the static
                    # workbench needs one explicit source-render tick after a click.
                    self._get("update_assent_gui")(self._get("ascent_display_data"))
            elif isinstance(widget, PopupMenuHost):
                widget.choose(value)
            elif isinstance(widget, SliderHost):
                widget.choose(value)
            elif isinstance(widget, TextFieldHost) and widget.enabled:
                widget.text = str(value)
            else:
                raise ValueError(f"widget {widget_id!r} is not editable")

    def state(self):
        with self.lock:
            return {
                "views": [{"id": key, "label": value} for key, value in self.VIEWS.items()],
                "view": self.view,
                "controls": [control.to_dict() for control in self.CONTROLS[self.view]],
                "values": self.values,
                "guis": [gui.to_dict() for gui in self.host.guis] if self.host else [],
                "error": self.error,
                "source": "Script/Libraries/Poseidon_SSTO/gui.ks" if self.view not in ("aerobrake", "docking") else ("Script/Poseidon_SSTO/Poseidon_SSTO_Aerobrake.ks" if self.view == "aerobrake" else "Script/Poseidon_SSTO/Poseidon_SSTO_Docking.ks"),
            }


PAGE = r"""<!doctype html><html><head><meta charset="utf-8"><title>POS kOS GUI workbench</title><style>
:root{color-scheme:dark;font-family:Arial,sans-serif;background:#12171c;color:#e7edf2}.app{display:grid;grid-template-columns:310px 1fr;height:100vh}.panel{overflow:auto;padding:18px;background:#1b242d;border-right:1px solid #41505d}.panel h1{font-size:18px;margin:0 0 8px}.panel p{font-size:12px;line-height:1.45;color:#afbdc9}.source{font:11px ui-monospace,monospace;word-break:break-all;color:#9fc7e6}label{display:block;margin:13px 0 4px;font-size:12px;color:#c6d5df}input,select,button{box-sizing:border-box;width:100%;background:#27333d;border:1px solid #60717e;border-radius:3px;color:#eef4f8;padding:6px}input[type=range]{padding:0}.check{display:flex;gap:8px;align-items:center}.check input{width:auto}.stage{overflow:auto;padding:28px;background:radial-gradient(circle at 30% 0,#263844,#101519 56%)}.note{font-size:12px;color:#b7c8d3;max-width:780px;margin:0 auto 18px}.windows{display:flex;flex-wrap:wrap;align-items:flex-start;gap:18px;max-width:1100px;margin:auto}.kos-gui{display:flex;flex-direction:column;box-sizing:border-box;min-width:200px;max-width:800px;color:#111;background:transparent;border:0;box-shadow:none;padding:0;font-family:Arial,sans-serif}.widget{box-sizing:border-box;min-width:0}.widget.hidden{display:none}.box-hbox,.box-hlayout{display:flex;flex-direction:row;align-items:flex-start}.box-vbox,.box-vlayout{display:flex;flex-direction:column}.box-hbox,.box-vbox{background:#c3c3c3;border:1px solid #888}.label{white-space:pre-wrap;min-height:19px;padding:2px}.button,.popupmenu{min-height:25px;border:2px solid #eee;border-right-color:#555;border-bottom-color:#555;background:#c3c3c3;color:#111;padding:3px 8px;cursor:pointer;text-align:left}.button:active{border-color:#555;border-right-color:#eee;border-bottom-color:#eee}.button.pressed{background:#8facbc}.textfield{min-height:25px;border:1px solid #555;background:white;color:#111;padding:3px}.slider-row{display:flex;align-items:center;min-height:22px}.slider-row input{accent-color:#2d6b95}.spacing{flex:0 0 auto}.image{object-fit:contain;object-position:left top;max-width:100%}.kos-console{position:relative;width:800px;max-width:800px;height:400px;overflow:hidden;background:#10181d;color:#d8e9e7;background-size:100% 100%;border:0!important}.kos-console .label{color:#d8e9e7}.console-title{position:absolute;z-index:3;top:14px;left:0;width:100%;text-align:center;color:#f6ffff}.console-time{position:absolute;z-index:3;top:42px;right:18px;color:#d8e9e7}.traj-bg{position:absolute;z-index:1;left:28px;right:28px;top:57px;height:326px;background-position:center;background-repeat:no-repeat;background-size:100% 100%}.traj-data{position:absolute;z-index:3;left:10px;top:88px;width:160px;color:#d8e9e7;background:transparent!important;border:0!important}.traj-marker{position:absolute;z-index:4;line-height:0}.traj-marker .image{display:block}.error{color:#ffb4ad;background:#5a2323;padding:12px;border-radius:4px}.dim{opacity:.48}.help{margin-top:20px;border-top:1px solid #52616c;padding-top:12px}
</style></head><body><div class="app"><aside class="panel"><h1>POS kOS GUI workbench</h1><p>The POS source creates the window tree. These controls supply live flight/guidance values; click or edit the rendered widgets to exercise their real callbacks.</p><label for="view">POS GUI</label><select id="view"></select><div id="controls"></div><div class="help"><p>kOS behavior preserved here includes nested box direction, hidden GUI roots, inherited visibility, <code>SHOWONLY</code>, mutable style offsets, image paths, popup selection rules, toggle buttons, and callbacks only on user interaction.</p><div class="source" id="source"></div></div></aside>
<main class="stage"><div class="note" style="border:1px solid #a36c24;background:#382b17;color:#ffe0a8;padding:10px"><strong>EXPERIMENTAL / INCOMPLETE SIMULATOR — not flight-authoritative.</strong> This browser projection is useful for source, state-machine, and callback checks, but it does not fully reproduce KSP or Unity layout/timing. Validate all GUI and vehicle behavior in KSP.</div><div class="note">Rendered from the live kOS widget tree. Asset paths resolve from <code>Script/</code>; unsupported image files fall back to their kOS path label. The V/SIT path preview is synthetic and shows layout only, not a guidance prediction.</div><div id="error"></div><div class="windows" id="windows"></div></main>
</div><script>
let state={}; const $=q=>document.querySelector(q); const esc=s=>String(s??'').replace(/[&<>"']/g,c=>({ '&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'})[c]);
async function api(path,body){let r=await fetch(path,{method:body?'POST':'GET',headers:{'Content-Type':'application/json'},body:body?JSON.stringify(body):undefined});state=await r.json();render()}
function rich(s){return esc(s).replace(/&lt;\/?b&gt;/g,m=>m.includes('/')?'</b>':'<b>').replace(/&lt;size=(\d+)&gt;/g,(_,n)=>`<span style="font-size:${n}px">`).replace(/&lt;\/size&gt;/g,'</span>')}
function css(s){let o={};if(s.width)o.width=s.width+'px';if(s.height)o.height=s.height+'px';if(s.hstretch)o.flex='1 1 auto';if(s.vstretch)o.alignSelf='stretch';let m=s.margin,p=s.padding;if(m)o.margin=`${m.top}px ${m.right}px ${m.bottom}px ${m.left}px`;if(p)o.padding=`${p.top}px ${p.right}px ${p.bottom}px ${p.left}px`;if(s.align)o.textAlign=s.align;if(s.bg)o.backgroundImage=`url('/asset/${encodeURIComponent(s.bg)}')`;if(s.fontsize)o.fontSize=s.fontsize+'px';if(s.textcolor)o.color=s.textcolor;return o}
function apply(el,w){el.classList.add('widget');if(!w.actuallyVisible)el.classList.add('hidden');if(!w.enabled)el.classList.add('dim');Object.assign(el.style,css(w.style));}
function contentLabel(w){let e=document.createElement('div');e.className='label';e.innerHTML=rich(w.text);if(w.image){let i=document.createElement('img');i.className='image';i.src='/asset/'+encodeURIComponent(w.image);i.alt=w.image;e.append(i)}apply(e,w);return e}
function recoveryMapWidget(w){
  // Project source rectangle offsets using Unity's MAX collapse, not CSS flex
  // margins (which add paired negative margins and push dots out of the map).
  // Positions, visibility, images and scale still come from the real .ks tree.
  const e=document.createElement('div');e.className='box-vlayout';apply(e,w);
  e.style.position='relative';let previous=null,previousY=0;
  for(const child of w.children||[]){
    if(!child.actuallyVisible)continue;
    const margin=child.style.margin,pad=w.style.padding;
    const y=previous?previousY+previous.style.height+Math.max(previous.style.margin.bottom,margin.top):(pad?.top||0)+margin.top;
    const marker=contentLabel(child);marker.style.position='absolute';marker.style.margin='0';
    marker.style.left=((pad?.left||0)+margin.left)+'px';marker.style.top=y+'px';marker.style.minHeight='0';
    marker.querySelectorAll('img').forEach(image=>image.style.display='block');
    e.append(marker);previous=child;previousY=y;
  }
  return e;
}
function widget(w){let e;if(['gui','hbox','vbox','hlayout','vlayout'].includes(w.kind)){if(w.kind==='vlayout'&&(String(w.style.bg||'').includes('return_')||(w.children||[]).some(c=>String(c.image||'').includes('ascent_runway.png'))))return recoveryMapWidget(w);e=document.createElement('div');e.className=w.kind==='gui'?'kos-gui':`box-${w.kind}`;apply(e,w);(w.children||[]).forEach(c=>e.append(widget(c)));return e}if(w.kind==='label')return contentLabel(w);if(w.kind==='button'){e=document.createElement('button');e.className='button'+(w.pressed?' pressed':'');e.innerHTML=rich(w.text);e.disabled=!w.enabled;e.onclick=()=>api('/api/interact',{id:w.id});apply(e,w);return e}if(w.kind==='popupmenu'){e=document.createElement('select');e.className='popupmenu';e.disabled=!w.enabled;let empty=new Option('', '',w.value==='');e.append(empty);(w.options||[]).forEach(x=>e.append(new Option(x,x,String(w.value)===x)));e.onchange=()=>api('/api/interact',{id:w.id,value:e.value});apply(e,w);return e}if(w.kind==='textfield'){e=document.createElement('input');e.className='textfield';e.value=w.text;e.disabled=!w.enabled;e.onchange=()=>api('/api/interact',{id:w.id,value:e.value});apply(e,w);return e}if(w.kind==='hslider'||w.kind==='vslider'){e=document.createElement('div');e.className='slider-row';let i=document.createElement('input');i.type='range';i.min=w.min;i.max=w.max;i.step='.01';i.value=w.value;i.disabled=!w.enabled;i.oninput=()=>api('/api/interact',{id:w.id,value:i.value});e.append(i);let v=document.createElement('span');v.textContent=' '+Number(w.value).toFixed(2);e.append(v);apply(e,w);return e}e=document.createElement('div');e.className='spacing';e.style.width=(w.amount||0)+'px';apply(e,w);return e}
function render(){
  let select=$('#view');select.innerHTML=state.views.map(v=>`<option value="${v.id}">${esc(v.label)}</option>`).join('');
  select.value=state.view;select.onchange=()=>api('/api/select',{view:select.value});
  let c=$('#controls');c.innerHTML='';
  for(let x of state.controls){
    let l=document.createElement('label');l.textContent=x.label;let e;
    if(x.kind==='select'){
      e=document.createElement('select');e.innerHTML=x.options.map(o=>`<option ${state.values[x.name]===o?'selected':''}>${esc(o)}</option>`).join('');
      e.onchange=()=>api('/api/config',{values:{[x.name]:e.value}});
    }else if(x.kind==='checkbox'){
      l.className='check';e=document.createElement('input');e.type='checkbox';e.checked=!!state.values[x.name];l.prepend(e);
      e.onchange=()=>api('/api/config',{values:{[x.name]:e.checked}});
    }else{
      e=document.createElement('input');e.type='range';e.min=x.min;e.max=x.max;e.step=x.step||1;e.value=state.values[x.name];
      let value=document.createElement('output');value.textContent=' '+e.value;l.append(value);
      // Do not rebuild the whole tree while a thumb is held: that converted a
      // drag into a one-step click. Commit on release/change instead.
      e.oninput=()=>{value.textContent=' '+e.value};
      e.onchange=()=>api('/api/config',{values:{[x.name]:e.value}});
    }
    l.append(e);c.append(l);
  }
  $('#source').textContent=state.source||'';$('#error').innerHTML=state.error?`<div class="error">${esc(state.error)}</div>`:'';
  let ws=$('#windows');ws.innerHTML='';(state.guis||[]).forEach(g=>ws.append(widget(g)));
}
api('/api/state');
</script></body></html>"""


def handler_for(workbench):
    class Handler(BaseHTTPRequestHandler):
        def _send_json(self, value, status=HTTPStatus.OK):
            payload = json.dumps(value).encode("utf-8")
            self.send_response(status)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Content-Length", str(len(payload)))
            self.end_headers()
            self.wfile.write(payload)

        def _body(self):
            length = int(self.headers.get("Content-Length", "0"))
            return json.loads(self.rfile.read(length) or b"{}")

        def do_GET(self):
            if self.path == "/" or self.path.startswith("/?"):
                payload = PAGE.encode("utf-8")
                self.send_response(HTTPStatus.OK)
                self.send_header("Content-Type", "text/html; charset=utf-8")
                self.send_header("Content-Length", str(len(payload)))
                self.end_headers()
                self.wfile.write(payload)
            elif self.path == "/api/state":
                self._send_json(workbench.state())
            elif self.path.startswith("/asset/"):
                from urllib.parse import unquote
                relative = unquote(self.path[len("/asset/"):]).replace("\\", "/").lstrip("/")
                path = (workbench.repository_root / "Script" / relative).resolve()
                script_root = (workbench.repository_root / "Script").resolve()
                if not str(path).startswith(str(script_root)) or not path.is_file():
                    self.send_error(HTTPStatus.NOT_FOUND)
                    return
                content = path.read_bytes()
                self.send_response(HTTPStatus.OK)
                self.send_header("Content-Type", "image/png")
                self.send_header("Content-Length", str(len(content)))
                self.end_headers()
                self.wfile.write(content)
            else:
                self.send_error(HTTPStatus.NOT_FOUND)

        def do_POST(self):
            try:
                body = self._body()
                if self.path == "/api/select":
                    workbench.select(body["view"])
                elif self.path == "/api/config":
                    workbench.configure(body.get("values", {}))
                elif self.path == "/api/interact":
                    workbench.interact(body["id"], body.get("value"))
                else:
                    self.send_error(HTTPStatus.NOT_FOUND)
                    return
                self._send_json(workbench.state())
            except (KeyError, ValueError, json.JSONDecodeError) as error:
                self._send_json({"error": str(error)}, HTTPStatus.BAD_REQUEST)

        def log_message(self, _format, *_args):
            return

    return Handler


def smoke_test(repository_root=ROOT):
    """Build every selectable POS UI and return any source/runtime failures."""
    workbench = GuiWorkbench(repository_root)
    errors = []
    for view in workbench.VIEWS:
        workbench.select(view)
        state = workbench.state()
        if state["error"]:
            errors.append(f"{view}: {state['error']}")
        elif not state["guis"]:
            errors.append(f"{view}: source created no GUI")
    return errors


def main(argv=None):
    parser = argparse.ArgumentParser(
        description="Experimental, incomplete POS kOS GUI workbench (not flight-authoritative)"
    )
    parser.add_argument("--port", type=int, default=8765, help="loopback port (default: 8765)")
    parser.add_argument("--no-browser", action="store_true", help="do not open the default browser")
    parser.add_argument("--smoke", action="store_true", help="build every POS GUI once and exit")
    args = parser.parse_args(argv)
    if args.smoke:
        errors = smoke_test()
        if errors:
            print("GUI workbench smoke check failed:")
            print("\n".join("  " + error for error in errors))
            return 1
        print("PASS experimental GUI workbench: all POS GUI views built from source")
        return 0
    workbench = GuiWorkbench()
    server = ThreadingHTTPServer(("127.0.0.1", args.port), handler_for(workbench))
    url = f"http://127.0.0.1:{server.server_address[1]}/"
    print(f"EXPERIMENTAL / INCOMPLETE POS kOS GUI workbench: {url}")
    print("Not flight-authoritative; validate GUI and vehicle behavior in KSP.")
    print("Press Ctrl-C to stop.")
    if not args.no_browser:
        webbrowser.open(url)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        return 0
    finally:
        server.server_close()


if __name__ == "__main__":
    raise SystemExit(main())
