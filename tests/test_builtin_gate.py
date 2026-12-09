"""Integration tests for the portable kOS built-in binding gate."""

import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]
GATE = ROOT / "tools" / "check-kos-bindings"


def git_output(root, *arguments):
    return subprocess.check_output(
        ["git", "-C", str(root), *arguments],
    )


def tracked_and_unignored_paths(root):
    """Return checkout inputs, including nonignored untracked deliverables.

    ``--exclude-standard`` applies the repository's .gitignore rules, so
    machine-local ignored helpers and generated artifacts cannot make the
    isolated checkout pass by accident.
    """
    tracked = git_output(root, "ls-files", "--cached", "-z")
    untracked = git_output(root, "ls-files", "--others", "--exclude-standard", "-z")
    return {
        item.decode("utf-8")
        for item in tracked.split(b"\0") + untracked.split(b"\0")
        if item
    }


def host_index_and_config(root):
    """Capture the host repository's index and local config without writing."""
    snapshots = {}
    for name in ("index", "config"):
        raw_path = git_output(root, "rev-parse", "--git-path", name).decode().strip()
        path = Path(raw_path)
        if not path.is_absolute():
            path = root / path
        snapshots[name] = path.read_bytes() if path.exists() else None
    return snapshots


class BuiltinGateIntegrationTests(unittest.TestCase):
    def make_git_repo(self, root):
        root.mkdir(parents=True, exist_ok=True)
        subprocess.run(
            ["git", "init", "--quiet", str(root)],
            check=True,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
        )
        (root / "Script").mkdir(exist_ok=True)
        return root

    def run_gate(self, root, *arguments, gate=GATE):
        return subprocess.run(
            [sys.executable, str(gate), "--root", str(root), *arguments],
            cwd=root,
            text=True,
            capture_output=True,
            check=False,
            timeout=30,
        )

    def assert_finding(self, result, path, line, name):
        output = result.stdout + result.stderr
        self.assertEqual(result.returncode, 1, output)
        self.assertIn(f"{path}:{line}: error:", output)
        self.assertIn(name.upper(), output.upper())

    def test_clean_script_is_accepted(self):
        with tempfile.TemporaryDirectory(prefix="kos-bindings-clean-") as directory:
            root = Path(directory)
            (root / "Script").mkdir()
            (root / "Script" / "Flight.ks").write_text(
                "print ship:altitude.\n",
                encoding="utf-8",
            )

            result = self.run_gate(root)

        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("PASS: 1 scripts", result.stdout)

    def test_local_read_only_builtin_and_stock_body_alias_report_file_and_line(self):
        with tempfile.TemporaryDirectory(prefix="kos-bindings-collision-") as directory:
            root = Path(directory)
            (root / "Script").mkdir()
            (root / "Script" / "Bad.ks").write_text(
                "function broken {\n"
                "    local altitude to 1.\n"
                "    local mun to 2.\n"
                "}\n",
                encoding="utf-8",
            )

            result = self.run_gate(root)

        output = result.stdout + result.stderr
        self.assertEqual(result.returncode, 1, output)
        self.assertIn("Script/Bad.ks:2: error:", output)
        self.assertIn("ALTITUDE", output.upper())
        self.assertIn("Script/Bad.ks:3: error:", output)
        self.assertIn("MUN", output.upper())

    def test_empty_script_tree_is_rejected(self):
        with tempfile.TemporaryDirectory(prefix="kos-bindings-empty-") as directory:
            root = Path(directory)
            (root / "Script").mkdir()

            result = self.run_gate(root)

        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        self.assertIn("no KerboScript files found", result.stderr)

    def test_custom_body_name_is_checked(self):
        with tempfile.TemporaryDirectory(prefix="kos-bindings-custom-body-") as directory:
            root = Path(directory)
            (root / "Script").mkdir()
            (root / "Script" / "Custom.ks").write_text(
                "function unused {\n    global vallena to 1.\n}\n",
                encoding="utf-8",
            )

            result = self.run_gate(root, "--body-name", "VALLENA")

        self.assert_finding(result, "Script/Custom.ks", 2, "VALLENA")

    def test_uppercase_ks_extension_is_checked(self):
        with tempfile.TemporaryDirectory(prefix="kos-bindings-uppercase-") as directory:
            root = Path(directory)
            (root / "Script").mkdir()
            (root / "Script" / "Uppercase.KS").write_text(
                "function unused {\n    local altitude to 1.\n}\n",
                encoding="utf-8",
            )

            result = self.run_gate(root)

        self.assert_finding(result, "Script/Uppercase.KS", 2, "ALTITUDE")

    def test_staged_gate_uses_index_blob_and_does_not_mutate_host_git_state(self):
        before = host_index_and_config(ROOT)
        with tempfile.TemporaryDirectory(prefix="kos-bindings-staged-bad-") as directory:
            root = self.make_git_repo(Path(directory) / "repo")
            script = root / "Script" / "Staged.ks"
            script.write_text(
                "function staged_bad {\n    local altitude to 1.\n}\n",
                encoding="utf-8",
            )
            subprocess.run(["git", "-C", str(root), "add", "Script/Staged.ks"], check=True)
            # Repair only the working copy. The staged invalid blob must remain visible.
            script.write_text(
                "function staged_bad {\n    local safe_altitude to 1.\n}\n",
                encoding="utf-8",
            )

            result = self.run_gate(root, "--staged")

        self.assert_finding(result, "Script/Staged.ks", 2, "ALTITUDE")
        self.assertEqual(host_index_and_config(ROOT), before)

    def test_staged_clean_blob_passes_despite_unstaged_bad_edit(self):
        before = host_index_and_config(ROOT)
        with tempfile.TemporaryDirectory(prefix="kos-bindings-staged-clean-") as directory:
            root = self.make_git_repo(Path(directory) / "repo")
            script = root / "Script" / "WorkingCopy.ks"
            script.write_text("print ship:altitude.\n", encoding="utf-8")
            subprocess.run(["git", "-C", str(root), "add", "Script/WorkingCopy.ks"], check=True)
            script.write_text(
                "function working_copy_bad {\n    local altitude to 1.\n}\n",
                encoding="utf-8",
            )

            result = self.run_gate(root, "--staged")

        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("PASS: 1 scripts", result.stdout)
        self.assertEqual(host_index_and_config(ROOT), before)

    def test_fresh_checkout_gate_needs_only_tracked_and_unignored_inputs(self):
        if os.environ.get("POS_BUILTIN_GATE_SKIP_CHECKOUT_PROBE") == "1":
            self.skipTest("the enclosing fresh-checkout probe already covers the gate")

        checkout_paths = tracked_and_unignored_paths(ROOT)
        required = {
            "tools/check-kos-bindings",
            "tools/pos_sim/__init__.py",
            "tools/pos_sim/builtin_catalog.py",
            "tools/pos_sim/engines.py",
            "tools/pos_sim/math3d.py",
            "tools/pos_sim/source_audit.py",
        }
        self.assertFalse(
            required - checkout_paths,
            "gate dependencies are missing from tracked or nonignored checkout inputs: "
            + ", ".join(sorted(required - checkout_paths)),
        )

        ignored_local_helpers = {
            "tools/__init__.py",
            "tools/pos_sim/aero.py",
            "tools/pos_sim/results/",
            "Script/POS_calibration/",
        }
        self.assertFalse(ignored_local_helpers & checkout_paths)

        with tempfile.TemporaryDirectory(prefix="kos-bindings-fresh-checkout-") as directory:
            fresh_root = Path(directory) / "checkout"
            selected = {
                path for path in checkout_paths
                if path in {".gitignore", "tools/check-kos-bindings"}
                or (path.startswith("tools/pos_sim/") and path.endswith(".py"))
                or (path.startswith("Script/") and path.lower().endswith(".ks"))
                or path in {
                    "tests/test_builtin_clobbering.py",
                    "tests/test_builtin_validation.py",
                    "tests/test_builtin_gate.py",
                }
            }
            for relative in selected:
                source = ROOT / relative
                if not source.is_file():
                    continue
                target = fresh_root / relative
                target.parent.mkdir(parents=True, exist_ok=True)
                shutil.copy2(source, target)

            self.assertFalse((fresh_root / "tools" / "__init__.py").exists())
            self.assertFalse((fresh_root / "tools" / "pos_sim" / "aero.py").exists())
            self.assertFalse((fresh_root / "tools" / "pos_sim" / "results").exists())
            self.assertFalse((fresh_root / "Script" / "POS_calibration").exists())
            isolated_gate = fresh_root / "tools" / "check-kos-bindings"
            isolated_gate.chmod(isolated_gate.stat().st_mode | 0o111)

            # Give this minimal checkout its own index. Its files come only
            # from tracked and nonignored source inputs selected above.
            subprocess.run(
                ["git", "init", "--quiet", str(fresh_root)],
                check=True,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
            )
            subprocess.run(
                ["git", "-C", str(fresh_root), "add", "-A"],
                check=True,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
            )

            environment = os.environ.copy()
            environment.pop("PYTHONPATH", None)
            result = subprocess.run(
                [sys.executable, str(isolated_gate), "--root", str(fresh_root)],
                cwd=fresh_root,
                env=environment,
                text=True,
                capture_output=True,
                check=False,
                timeout=60,
            )
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertIn("PASS:", result.stdout)

            # These focused tests also import their runtime from the fresh
            # checkout, with ignored tools/__init__.py and simulation helpers
            # absent. Skip only this enclosing probe when it runs recursively.
            focused_tests = (
                "tests/test_builtin_clobbering.py",
                "tests/test_builtin_validation.py",
                "tests/test_builtin_gate.py",
            )
            environment["PYTHONPATH"] = str(fresh_root)
            environment["POS_BUILTIN_GATE_SKIP_CHECKOUT_PROBE"] = "1"
            for relative_test in focused_tests:
                with self.subTest(fresh_checkout_test=relative_test):
                    test_result = subprocess.run(
                        [sys.executable, str(fresh_root / relative_test)],
                        cwd=fresh_root,
                        env=environment,
                        text=True,
                        capture_output=True,
                        check=False,
                        timeout=60,
                    )
                    self.assertEqual(
                        test_result.returncode,
                        0,
                        test_result.stdout + test_result.stderr,
                    )


if __name__ == "__main__":
    unittest.main()
