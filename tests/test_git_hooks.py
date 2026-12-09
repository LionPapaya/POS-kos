"""The shared hooks enforce rules that used to live only in AGENTS.md prose."""

import os
from pathlib import Path
import subprocess
import tempfile
import unittest

HOOKS = Path(__file__).resolve().parents[1] / ".githooks"


def git(repo, *args, check=True):
    return subprocess.run(["git", "-C", str(repo), *args], capture_output=True, text=True, check=check)


class HookTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="pos-hooks-")
        root = Path(self.temp.name)
        self.remote, self.repo = root / "remote.git", root / "work"
        subprocess.run(["git", "init", "-q", "--bare", "-b", "main", str(self.remote)], check=True)
        subprocess.run(["git", "init", "-q", "-b", "main", str(self.repo)], check=True)
        for key, value in (("user.name", "t"), ("user.email", "t@example.invalid"),
                           ("core.hooksPath", str(HOOKS)), ("commit.gpgsign", "false")):
            git(self.repo, "config", key, value)
        git(self.repo, "remote", "add", "origin", str(self.remote))
        self.commit("Script/POS.ks", "print \"hello\".\n")
        git(self.repo, "push", "-q", "origin", "main")

    def tearDown(self):
        self.temp.cleanup()

    def commit(self, name, text, check=True):
        path = self.repo / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text)
        git(self.repo, "add", name)
        return git(self.repo, "commit", "-q", "-m", "change " + name, check=check)

    def test_push_with_simulator_history_is_refused(self):
        self.commit("Simulator/sim.py", "print('local only')\n")
        self.commit("Script/POS1.ks", "print \"after\".\n")
        for args in (("origin", "main"), ("origin", "main:refs/heads/new-branch")):
            with self.subTest(args=args):
                result = git(self.repo, "push", *args, check=False)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("local-only Simulator/", result.stderr)
        self.assertEqual(git(self.remote, "branch", "--list", "new-branch").stdout, "")

    def test_push_without_simulator_changes_is_allowed(self):
        self.commit("Script/POS1.ks", "print \"flight\".\n")
        self.assertEqual(git(self.repo, "push", "origin", "main:refs/heads/feature", check=False).returncode, 0)

    def test_commit_rejects_kos_builtin_clobbering(self):
        result = self.commit("Script/POS2.ks", "local target is 5.\nprint target.\n", check=False)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("target", result.stdout + result.stderr)

    def test_commit_gate_ratchets_past_errors_already_at_head(self):
        git(self.repo, "config", "core.hooksPath", "/dev/null")
        self.commit("Script/POS2.ks", "local target is 5.\nprint target.\n")
        git(self.repo, "config", "core.hooksPath", str(HOOKS))
        self.assertEqual(self.commit("Script/POS3.ks", "print \"unrelated\".\n").returncode, 0)
        result = self.commit("Script/POS4.ks", "local throttle is 1.\nprint throttle.\n", check=False)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("1 new", result.stdout + result.stderr)

    def test_commit_rejects_machine_specific_path_in_flight_scripts(self):
        result = self.commit("Script/POS2.ks", "runpath(\"/Users/someone/POS.ks\").\n", check=False)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("machine-specific path", result.stderr)

    def test_clean_flight_script_commits(self):
        self.assertEqual(self.commit("Script/POS2.ks", "local craft_mass is 5.\nprint craft_mass.\n").returncode, 0)


if __name__ == "__main__":
    unittest.main()
