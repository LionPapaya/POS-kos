"""Regression coverage for the source-driven POS GUI workbench."""

from __future__ import annotations

import unittest

from tools.pos_sim.gui_tester import GuiWorkbench, smoke_test
from tools.pos_sim.kos_gui import PopupMenuHost


class GuiWorkbenchTest(unittest.TestCase):
    def test_each_pos_gui_builds_without_a_runtime_error(self):
        self.assertEqual(smoke_test(), [])

    def test_entry_page_shows_live_values_without_a_nominal_deviation_number(self):
        workbench = GuiWorkbench()
        workbench.select("reentry", {"mode": "TRAJ 1 V/SIT", "ld": 3.4, "mach": 8.2})
        labels = [widget.text for gui in workbench.host.guis for widget in gui.walk()]
        self.assertIn("Airspeed", labels)
        self.assertIn("ENTRY GUIDANCE", labels)
        self.assertFalse(any("deviation" in label.lower() for label in labels))

    def test_return_entry_uses_all_five_pages_and_fixed_prediction_slots(self):
        workbench = GuiWorkbench()
        for mode, expected in (
            ("TRAJ 1 V/SIT", "Libraries/gui_images/return_entry_1.png"),
            ("TRAJ 2 V/SIT", "Libraries/gui_images/return_entry_2.png"),
            ("TRAJ 3 V/SIT", "Libraries/gui_images/return_entry_3.png"),
            ("TRAJ 4 V/SIT", "Libraries/gui_images/return_entry_4.png"),
            ("TRAJ 5 V/SIT", "Libraries/gui_images/return_entry_5.png"),
        ):
            workbench.select("reentry", {"mode": mode})
            widgets = [widget for gui in workbench.host.guis for widget in gui.walk()]
            backgrounds = [widget.style.bg for widget in widgets if widget.style.bg]
            labels = [widget.text for widget in widgets]
            self.assertIn(expected, backgrounds)
            self.assertTrue(any(mode in label for label in labels))
            self.assertEqual(len(workbench.runtime.globals.get_value("traj_disp_prediction_path")), 16)
            self.assertEqual(len(workbench.runtime.globals.get_value("return_spatial_markers")), 36)
            self.assertEqual(workbench.error, "")

    def test_vsit_reuses_prediction_dots(self):
        workbench = GuiWorkbench()
        workbench.select("reentry", {"mode": "TRAJ 1 V/SIT", "alt": 50000,
                                      "spd": 2200, "range_remaining": 950000})
        inputs = {
            "mode": "TRAJ 1 V/SIT", "alt": 50000, "spd": 2200,
            "guid_spd": 0, "guid_alt": 0, "guid_pos": 0, "guid_pos_valid": False,
            # Three points on the TRAJ 1 display's fixed 2km energy lattice.
            # The shuttle is above their energy, so all three remain ahead.
            "prediction_path": [
                {"energy": 290000, "range": 900000},
                {"energy": 288000, "range": 800000},
                {"energy": 286000, "range": 700000},
            ],
            "prediction_path_valid": True,
            "range_remaining": 950000, "pitch": 0, "yaw": 90, "roll": 0,
            "mach": 7.5, "aoa": 35, "l/d": 2.1,
        }

        workbench.runtime.globals.get_value("update_reentry_gui")(inputs)

        path_dots = workbench.runtime.globals.get_value("traj_disp_prediction_path")
        self.assertEqual(sum(dot.visible for dot in path_dots), 16)
        self.assertTrue(all(dot.image.endswith("entry_path_dot.png") for dot in path_dots))
        self.assertTrue(all(dot.style.width == 2 and dot.style.height == 2 for dot in path_dots))
        self.assertNotEqual(path_dots[0].style.margin.left, 0)
        self.assertEqual(workbench.error, "")

    def test_reentry_workbench_shows_synthetic_descending_path_by_default(self):
        workbench = GuiWorkbench()
        for page in range(1, 6):
            mode = f"TRAJ {page} V/SIT"
            workbench.select("reentry", {"mode": mode})
            points = workbench._synthetic_descent_path(mode)
            path_dots = workbench.runtime.globals.get_value("traj_disp_prediction_path")

            self.assertEqual(len(points), 16)
            self.assertGreater(points[0]["energy"], points[-1]["energy"])
            self.assertGreater(points[0]["range"], points[-1]["range"])
            self.assertEqual(sum(dot.visible for dot in path_dots), 16)

        workbench.configure({"preview_path": False})
        path_dots = workbench.runtime.globals.get_value("traj_disp_prediction_path")
        self.assertEqual(sum(dot.visible for dot in path_dots), 0)

    def test_synthetic_preview_respects_passed_samples_and_display_energy_lattice(self):
        workbench = GuiWorkbench()
        # E = 40km + 1772^2/(2*9.81) = 200.04km. Pages 1/2 are
        # entirely behind this shuttle; page 3 retains only its 12 lower slots.
        for page, expected in ((1, 0), (2, 0), (3, 12), (4, 16), (5, 16)):
            workbench.select("reentry", {"mode": f"TRAJ {page} V/SIT",
                                          "alt": 40000, "spd": 1772})
            path_dots = workbench.runtime.globals.get_value("traj_disp_prediction_path")
            self.assertEqual(sum(dot.visible for dot in path_dots), expected)
            self.assertEqual(workbench.error, "")

    def test_team_downwind_uses_runway_relative_spatial_display(self):
        workbench = GuiWorkbench()
        workbench.select("lsit", {"phase": "downwind"})
        widgets = [widget for gui in workbench.host.guis for widget in gui.walk()]
        backgrounds = [widget.style.bg for widget in widgets if widget.style.bg]
        self.assertIn("Libraries/gui_images/ascent_panel.png", backgrounds)
        self.assertTrue(any(widget.visible and "ascent_vehicle.png" in str(widget.image) for widget in widgets))
        self.assertTrue(any(widget.visible and "ascent_runway.png" in str(widget.image) for widget in widgets))
        self.assertTrue(any(widget.visible and "ascent_target.png" in str(widget.image) for widget in widgets))
        self.assertEqual(workbench.runtime.globals.get_value("reentry_display_active_mode"), "L/SIT 1")
        self.assertEqual(workbench.error, "")

    def test_base_phase_keeps_team_spatial_display(self):
        workbench = GuiWorkbench()
        workbench.select("lsit", {"phase": "base"})
        widgets = [widget for gui in workbench.host.guis for widget in gui.walk()]
        backgrounds = [widget.style.bg for widget in widgets if widget.style.bg]
        self.assertIn("Libraries/gui_images/ascent_panel.png", backgrounds)
        self.assertTrue(any(widget.visible and "ascent_vehicle.png" in str(widget.image) for widget in widgets))
        self.assertEqual(workbench.runtime.globals.get_value("reentry_display_active_mode"), "L/SIT 2")
        self.assertEqual(workbench.error, "")

    def test_main_popup_runs_its_source_callback(self):
        workbench = GuiWorkbench()
        workbench.select("main")
        popup = next(
            widget for gui in workbench.host.guis for widget in gui.walk()
            if isinstance(widget, PopupMenuHost) and "OFF" in widget.options
        )
        workbench.interact(popup.id, "OFF")
        self.assertEqual(workbench.runtime.globals.get_value("dap")["dap_mode"], "OFF")
        self.assertEqual(popup.style.bg, "Libraries/gui_images/abort_btn.png")

    def test_docking_pause_and_abort_are_real_callbacks(self):
        workbench = GuiWorkbench()
        workbench.select("docking")
        controls = [widget for gui in workbench.host.guis for widget in gui.walk() if widget.kind == "button"]
        pause = next(widget for widget in controls if widget.text == "Pause / hold")
        abort = next(widget for widget in controls if widget.text == "ABORT")
        workbench.interact(pause.id)
        self.assertEqual(pause.text, "Resume")
        workbench.interact(abort.id)
        self.assertFalse(workbench.runtime.globals.get_value("docking_running"))
        self.assertEqual(workbench.runtime.globals.get_value("docking_result"), "aborted by operator")


if __name__ == "__main__":
    unittest.main()
