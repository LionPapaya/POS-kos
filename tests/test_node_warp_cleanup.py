"""Flight-control cleanup checks executed from the real vacuum executives."""

from pathlib import Path
from types import SimpleNamespace
import unittest

from tools.pos_sim.kos_script_runtime import ScriptRuntime
from tools.pos_sim.math3d import Vec


ROOT = Path(__file__).resolve().parents[1]


class WarpHost:
    def __init__(self):
        self.events = []
        self.actions = []
        self.ship = SimpleNamespace(
            control=SimpleNamespace(pilotmainthrottle=0.5),
            apoapsis=15_000,
            periapsis=12_000,
            orbit=SimpleNamespace(inclination=5),
            availablethrust=120,
            mass=40,
        )

    def builtins(self):
        return {
            "flight_log_event": lambda name, detail: self.events.append((name, detail)),
            "nervsoff": lambda: None,
            "rapiersoff": lambda: None,
        }

    def resolve_name(self, name):
        if name == "ship":
            return self.ship
        raise NameError(name)

    def action(self, name, enabled):
        self.actions.append((name, enabled))

    def command(self, name, value):
        pass

    def unlock(self, name):
        pass


class NodeWarpCleanupTest(unittest.TestCase):
    def runtime(self, source_name):
        host = WarpHost()
        runtime = ScriptRuntime(ROOT, host)
        source = ROOT / "Script/Libraries/Poseidon_SSTO" / source_name
        runtime.load_source(source.read_text(), str(source))
        runtime.globals["warp"] = 3
        runtime.globals["dapthrottle"] = 0.5
        runtime.globals["dap"] = {"set_off": lambda: None}
        return host, runtime

    def test_pdi_cancel_during_node_coast_ends_warp_and_records_reason(self):
        host, runtime = self.runtime("PDI/pdi_executive.ks")
        runtime.globals["pdi_node_duration"] = lambda maneuver, vehicle: 10
        runtime.globals["vacuum_phase"] = lambda mission, phase, reason: mission.__setitem__("phase", phase)
        runtime.globals["vacuum_command"] = lambda *args: None
        mission = {
            "config": {"node_completion_dv": 0.1},
            "vehicle": {},
            "telemetry": {"node_approved": True},
            "cancel": True,
        }
        maneuver = SimpleNamespace(time=1_000, radialout=0, normal=0, prograde=1,
                                   deltav=Vec(1, 0, 0), eta=100)

        self.assertFalse(runtime.globals.get_value("vacuum_execute_node")(mission, maneuver, "inclination"))
        self.assertEqual(runtime.globals.get_value("warp"), 0)
        self.assertTrue(any(name == "pdi_node_coast_exit" and "reason=pilot_cancelled" in detail
                            and "warp_before=3" in detail for name, detail in host.events))

    def test_ascent_cancel_during_node_coast_ends_warp_and_records_reason(self):
        host, runtime = self.runtime("vacuum_ascent_support.ks")
        runtime.globals["vacuum_ascent_phase"] = lambda mission, phase, reason: mission.__setitem__("phase", phase)
        mission = {"config": {"node_coast_lead_time": 60}, "cancel": True}
        maneuver = SimpleNamespace(deltav=Vec(1, 0, 0), eta=100)

        self.assertFalse(runtime.globals.get_value("vacuum_ascent_execute_node")(mission, maneuver))
        self.assertEqual(runtime.globals.get_value("warp"), 0)
        self.assertTrue(any(name == "vacuum_ascent_node_coast_exit" and "reason=pilot_cancelled" in detail
                            and "warp_before=3" in detail for name, detail in host.events))

    def test_stop_paths_end_warp_before_releasing_control(self):
        for source_name, function_name in (
            ("PDI/pdi_executive.ks", "vacuum_stop"),
            ("vacuum_ascent_support.ks", "vacuum_ascent_stop"),
        ):
            with self.subTest(function_name=function_name):
                host, runtime = self.runtime(source_name)
                hidden = []
                mission = {"phase": "node_coast", "distance": 0,
                           "target_inclination": 5,
                           "gui": SimpleNamespace(hide=lambda: hidden.append(True))}
                runtime.globals.get_value(function_name)(mission, False, "pilot_cancelled")
                self.assertEqual(runtime.globals.get_value("warp"), 0)
                self.assertTrue(hidden)
                self.assertIn("warp_before=3", host.events[-1][1])
                if function_name == "vacuum_ascent_stop":
                    self.assertIn("target_inclination=5", host.events[-1][1])
                    self.assertIn("inclination_error=0", host.events[-1][1])


if __name__ == "__main__":
    unittest.main()
