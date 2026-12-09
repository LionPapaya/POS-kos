"""The PostToolUse hook archives real POS logs an agent touches; it replaces an ignored prose rule."""
import json, os, sqlite3, subprocess, sys, tempfile, unittest
from pathlib import Path

from tests.test_roll_archive import flight_row, write_pair, write_text

HOOK = Path(__file__).resolve().parents[1] / "tools/hooks/archive_pos_logs.py"


class ArchiveHookTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="pos-hook-")
        self.root = Path(self.temp.name)
        self.db = self.root / "db/archive.sqlite3"
        self.project = self.root / "repo"; self.project.mkdir()
        rows = [flight_row("s1", 1, speed=0), flight_row("s1", 2, speed=30)]
        self.real = write_pair(self.root / "upload/real", "s1", rows=rows)
        write_text(self.root / "upload/sim/manifest.json", json.dumps({"simulated_evidence": True}))
        self.sim = write_pair(self.root / "upload/sim/POS_logs/flight_1", "s2", rows=rows)

    def tearDown(self):
        self.temp.cleanup()

    def fire(self, tool_input, cwd=None, roots=None):
        event = {"cwd": str(cwd or self.project), "tool_name": "Bash", "tool_input": tool_input}
        result = subprocess.run([sys.executable, str(HOOK)], input=json.dumps(event), capture_output=True, text=True,
                                env=dict(os.environ, POS_ROLL_ARCHIVE_DB=str(self.db),
                                         POS_UPLOAD_ROOTS=str(roots or self.root / "uploads-root")), timeout=60)
        self.assertEqual(result.returncode, 0, result.stderr)
        return json.loads(result.stdout)["hookSpecificOutput"]["additionalContext"] if result.stdout.strip() else ""

    def sources(self):
        if not self.db.exists():
            return 0
        with sqlite3.connect(self.db) as db:
            return db.execute("select count(*) from sources").fetchone()[0]

    def test_listing_an_upload_archives_real_logs_and_refuses_simulator_logs(self):
        note = self.fire({"command": f"ls {self.root / 'upload/real'} {self.root / 'upload/sim'}"},
                         roots=self.root / "upload")
        self.assertIn("archived as real flight evidence", note)
        self.assertIn("NOT archived", note)
        self.assertEqual(self.sources(), 2)

    def test_reading_one_csv_archives_its_companion_once(self):
        self.assertIn("sources added 2", self.fire({"file_path": str(self.real[0])}))
        self.assertEqual(self.fire({"file_path": str(self.real[1])}), "")
        self.assertEqual(self.sources(), 2)

    def test_csvs_inside_the_project_are_ignored(self):
        self.assertEqual(self.fire({"file_path": str(self.real[0])}, cwd=self.root / "upload"), "")
        self.assertEqual(self.sources(), 0)

    def test_logs_inside_any_git_work_tree_are_never_backfilled(self):
        (self.root / "upload/.git").mkdir()
        self.assertEqual(self.fire({"command": f"ls {self.root / 'upload'} {self.real[0]}"}), "")
        self.assertEqual(self.sources(), 0)

    def test_listing_a_directory_outside_upload_roots_does_not_backfill(self):
        self.assertEqual(self.fire({"command": f"ls {self.root / 'upload/real'}"}), "")
        self.assertEqual(self.sources(), 0)

    def test_named_csv_archives_only_its_own_pair_not_neighbouring_flights(self):
        rows = [flight_row("s9", 1, speed=0), flight_row("s9", 2, speed=30)]
        write_pair(self.root / "upload/real", "s9", rows=rows, flight_name="flight-2.csv", event_name="events-2.csv")
        self.assertIn("sources added 2", self.fire({"file_path": str(self.real[0])}))
        self.assertEqual(self.sources(), 2)

    def test_bulk_listing_of_many_flights_is_not_archived(self):
        rows = [flight_row("b", 1, speed=0)]
        for n in range(8):
            write_pair(self.root / f"upload/bulk/flight_{n}", f"b{n}", rows=rows)
        note = self.fire({"command": f"ls {self.root / 'upload/bulk'}"}, roots=self.root / "upload")
        self.assertIn("not archived automatically", note)
        self.assertEqual(self.sources(), 0)

    def test_relative_csv_after_cd_is_resolved(self):
        folder = self.real[0].parent
        note = self.fire({"command": f"cd {folder.parent} && head -3 {folder.name}/flight.csv"})
        self.assertIn("sources added 2", note)

    def test_unrelated_commands_do_nothing(self):
        self.assertEqual(self.fire({"command": "git status && ls /nonexistent/path"}), "")


if __name__ == "__main__":
    unittest.main()
