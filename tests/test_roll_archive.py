"""Behavior tests for the durable takeoff/landing roll archive.

These tests always use an explicit temporary database. They intentionally feed
small CSVs in the same schema used by flight_log.ks and keep the source rows
available for checks that the archive preserves evidence rather than guessing.
"""

import csv
import io
import json
import shutil
import sqlite3
import tempfile
import unittest
import zipfile
import zlib
from pathlib import Path

from tools.pos_sim import roll_archive


FLIGHT_FIELDS = [
    "schema", "session", "ut", "mission_time", "sample", "program", "body",
    "step", "substep", "vessel_status", "wheel_brakes", "latitude", "longitude",
    "altitude", "radar_altitude", "airspeed", "surface_speed", "vertical_speed",
    "pitch", "heading", "mass", "thrust", "dynamic_pressure", "throttle_actual",
    "vacuum_ascent_phase",
]
EVENT_FIELDS = ["schema", "session", "ut", "mission_time", "program", "event", "detail"]


def flight_row(session, ut, *, speed, altitude=0, vertical_speed=0, brakes="False",
               status="LANDED", step="takeoff", substep="ground_roll", phase="", body="Kerbin",
               latitude=0, longitude=0, pitch=0, heading=90):
    """Return one compact row using flight_log.ks column names."""
    try:
        sample_number = int(float(ut) * 10) + 1
    except (TypeError, ValueError):
        sample_number = 1
    return {
        "schema": "37", "session": session, "ut": str(ut), "mission_time": str(ut),
        "sample": str(sample_number), "program": "POS", "body": body,
        "step": step, "substep": substep, "vessel_status": status,
        "wheel_brakes": brakes, "latitude": str(latitude), "longitude": str(longitude),
        "altitude": str(altitude), "radar_altitude": str(altitude), "airspeed": str(speed),
        "surface_speed": str(speed), "vertical_speed": str(vertical_speed),
        "pitch": str(pitch), "heading": str(heading), "mass": "12.5", "thrust": "0",
        "dynamic_pressure": "0", "throttle_actual": "0", "vacuum_ascent_phase": phase,
    }


def flight_csv(session, rows, *, bom=False, newline="\n", trailing_blank=False):
    stream = io.StringIO(newline="")
    writer = csv.DictWriter(stream, fieldnames=FLIGHT_FIELDS, lineterminator=newline)
    writer.writeheader()
    writer.writerows(rows)
    data = stream.getvalue()
    if trailing_blank:
        data += newline
    return ("\ufeff" if bom else "") + data


def event_csv(events, *, bom=False, newline="\n", trailing_blank=False):
    stream = io.StringIO(newline="")
    writer = csv.DictWriter(stream, fieldnames=EVENT_FIELDS, lineterminator=newline)
    writer.writeheader()
    for session, ut, event, detail in events:
        writer.writerow({
            "schema": "37", "session": session, "ut": str(ut),
            "mission_time": str(ut), "program": "POS", "event": event, "detail": detail,
        })
    data = stream.getvalue()
    if trailing_blank:
        data += newline
    return ("\ufeff" if bom else "") + data


def write_text(path, text):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(text.encode("utf-8"))
    return path


def write_pair(root, session="flight_a", *, rows=None, events=None,
               flight_name="flight.csv", event_name="events.csv"):
    if rows is None:
        rows = [flight_row(session, 1, speed=0)]
    if events is None:
        events = []
    return (
        write_text(Path(root) / flight_name, flight_csv(session, rows)),
        write_text(Path(root) / event_name, event_csv([(session, *event) for event in events])),
    )


def unpack_json(value, default):
    if value is None or value == "":
        return default
    if isinstance(value, (dict, list)):
        return value
    try:
        return json.loads(value)
    except (TypeError, json.JSONDecodeError):
        return default


class RollArchiveTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="pos-roll-archive-")
        self.root = Path(self.temp.name)
        self.db = self.root / "archive.sqlite3"

    def tearDown(self):
        self.temp.cleanup()

    def import_paths(self, *paths):
        return roll_archive.import_logs(list(paths), database_path=self.db)

    def summary(self):
        return roll_archive.archive_summary(database_path=self.db)

    def db_rows(self, table):
        with sqlite3.connect(self.db) as connection:
            connection.row_factory = sqlite3.Row
            return [dict(row) for row in connection.execute(f"SELECT * FROM {table}")]

    def rolls(self):
        return self.db_rows("rolls")

    def parsed_rolls(self):
        result = []
        with sqlite3.connect(self.db) as connection:
            connection.row_factory = sqlite3.Row
            rows = [dict(row) for row in connection.execute(
                "SELECT rolls.*, datasets.session FROM rolls "
                "JOIN datasets ON datasets.id=rolls.dataset_id")]
        for row in rows:
            row["summary"] = unpack_json(row.get("summary_json"), {})
            row["quality_flags"] = unpack_json(row.get("quality_flags_json"), [])
            result.append(row)
        return result

    def parsed_samples(self, roll):
        samples = [row for row in self.db_rows("samples") if row["roll_id"] == roll["id"]]
        for sample in samples:
            sample["derived"] = unpack_json(sample.get("derived_json"), {})
            sample["raw"] = unpack_json(sample.get("raw_json"), {})
        return sorted(samples, key=lambda sample: sample["sequence"])

    def one_dataset_id(self):
        datasets = self.summary()["datasets_detail"]
        self.assertEqual(len(datasets), 1)
        dataset = datasets[0]
        return dataset["id"]

    def test_paired_takeoff_deduplicates_parsed_logs_and_roundtrips_raw_sources(self):
        session = "seed_369"
        rows = [
            flight_row(session, 10, speed=4, brakes="False"),
            flight_row(session, 11, speed=28, brakes="False", phase="takeoff"),
            flight_row(session, 12, speed=63, altitude=2, vertical_speed=0.5,
                       status="FLYING", phase="takeoff"),
        ]
        events = [
            (10, "takeoff_brake_release", "phase=rotate|roll_m=0|speed_mps=0|status=LANDED"),
            (11, "takeoff_rotation", "phase=rotate|roll_m=142|speed_mps=28|status=LANDED"),
            (12, "takeoff_liftoff", "phase=climb|roll_m=231|speed_mps=63|status=FLYING"),
        ]
        first_flight = write_text(self.root / "first" / "flight.csv",
                                  flight_csv(session, rows, bom=True, newline="\r\n"))
        first_events = write_text(self.root / "first" / "events.csv",
                                  event_csv([(session, *item) for item in events], newline="\r\n"))

        initial = self.import_paths(first_flight, first_events)
        self.assertEqual(initial["datasets_created"], 1)
        self.assertEqual(initial["rolls_added"], 1)
        self.assertEqual(initial["sources_added"], 2)

        repeated = self.import_paths(first_flight, first_events)
        self.assertEqual(repeated["datasets_created"], 0)
        self.assertEqual(repeated["rolls_added"], 0)
        self.assertEqual(repeated["sources_added"], 0)

        # Same CSV records with a different transport representation create
        # source evidence, but not a second dataset or roll.
        alt_flight = write_text(self.root / "alternate-name" / "telemetry.csv",
                                flight_csv(session, rows, newline="\n"))
        alt_events = write_text(self.root / "alternate-name" / "transitions.csv",
                                event_csv([(session, *item) for item in events], bom=True,
                                          newline="\n"))
        normalized = self.import_paths(alt_flight, alt_events)
        self.assertEqual(normalized["datasets_created"], 0)
        self.assertEqual(normalized["rolls_added"], 0)
        self.assertEqual(normalized["sources_added"], 2)
        self.assertEqual(len(self.summary()["datasets_detail"]), 1)
        self.assertEqual(len(self.rolls()), 1)
        self.assertEqual(self.rolls()[0]["kind"], "takeoff_roll")

        # The sources table owns the original bytes, including BOM and newline
        # differences. Decompression should reproduce every unique upload.
        raw_blobs = {first_flight.read_bytes(), first_events.read_bytes(),
                     alt_flight.read_bytes(), alt_events.read_bytes()}
        stored = {zlib.decompress(row["raw_zlib"]) for row in self.db_rows("sources")}
        self.assertEqual(stored, raw_blobs)
        exported_raw = self.root / "raw-export"
        roll_archive.export_archive(exported_raw, database_path=self.db, include_raw=True)
        self.assertEqual({path.read_bytes() for path in (exported_raw / "raw_sources").glob("*.csv")},
                         raw_blobs)

    def test_takeoff_failure_after_groundroll_keeps_ground_samples_without_success(self):
        session = "crash_after_roll"
        rows = [
            flight_row(session, 20, speed=0),
            flight_row(session, 21, speed=32),
            flight_row(session, 22, speed=58, status="LANDED"),
            flight_row(session, 23, speed=40, altitude=0, vertical_speed=-12, status="DEAD"),
        ]
        events = [
            (20, "takeoff_brake_release", "phase=rotate|roll_m=0|speed_mps=0|status=LANDED"),
            (21, "takeoff_rotation", "phase=rotate|roll_m=150|speed_mps=32|status=LANDED"),
            (23, "takeoff_failure", "reason=impact|status=DEAD|roll_m=245|speed_mps=40"),
        ]
        flight, event = write_pair(self.root, session, rows=rows, events=events)
        self.import_paths(flight, event)

        roll, = self.parsed_rolls()
        self.assertEqual(roll["kind"], "takeoff_roll")
        self.assertNotIn(str(roll["outcome"]).lower(), {"success", "successful", "departed", "liftoff"})
        self.assertGreaterEqual(int(roll["summary"].get("sample_count", 0)), 2)
        raw_samples = [unpack_json(row.get("raw_json"), {}) for row in self.db_rows("samples")]
        self.assertTrue(any(sample.get("vessel_status") == "DEAD" for sample in raw_samples))

    def test_landing_stop_uses_touchdown_then_sustained_low_speed_and_retains_bounce(self):
        session = "landing_bounce"
        rows = [
            flight_row(session, 30, speed=32, altitude=0.2, vertical_speed=-3,
                       status="LANDED", step="landing", substep="rollout"),
            flight_row(session, 31, speed=18, status="LANDED", step="landing", substep="rollout"),
            flight_row(session, 32, speed=7, status="LANDED", step="landing", substep="rollout"),
            flight_row(session, 33, speed=0.8, brakes="True", status="LANDED",
                       step="landing", substep="rollout"),
            flight_row(session, 34, speed=0.4, brakes="True", status="LANDED",
                       step="landing", substep="rollout"),
        ]
        events = [
            (30, "landing_contact_state", "state=touchdown|vessel_status=LANDED|confirmed=True|height=0.2|previous_vertical_speed=-3|vertical_speed=0|sample_dt=0.02|airspeed=32|pitch=4|pitch_command=3|thrust=0|latitude=0|longitude=0"),
            (30.5, "landing_contact_state", "state=bounce|vessel_status=FLYING|confirmed=True|height=0.7|previous_vertical_speed=-1|vertical_speed=2|sample_dt=0.02|airspeed=27|pitch=5|pitch_command=4|thrust=0|latitude=0|longitude=0"),
            (31, "landing_contact_state", "state=recontact|vessel_status=LANDED|confirmed=True|height=0|previous_vertical_speed=-2|vertical_speed=0|sample_dt=0.02|airspeed=18|pitch=3|pitch_command=2|thrust=0|latitude=0|longitude=0"),
        ]
        flight, event = write_pair(self.root, session, rows=rows, events=events)
        self.import_paths(flight, event)

        roll, = self.parsed_rolls()
        self.assertEqual(roll["kind"], "landing_stop")
        self.assertIn(str(roll["outcome"]).lower(), {"stopped", "complete", "completed", "landed"})
        flags = json.dumps(roll["quality_flags"]).lower()
        self.assertIn("bounce", flags)
        touchdown = [sample for sample in self.parsed_samples(roll)
                     if sample["raw"].get("event") == "landing_contact_state"
                     and "state=touchdown" in sample["raw"].get("detail", "")]
        self.assertEqual(len(touchdown), 1)
        self.assertIn("vessel_status=LANDED", touchdown[0]["raw"]["detail"])
        self.assertIn("confirmed=True", touchdown[0]["raw"]["detail"])

    def test_rejected_takeoff_stop_keeps_braking_samples_after_recovery_engine_failure(self):
        session = "failed_engine_braking"
        rows = [
            flight_row(session, 100, speed=0, brakes="False"),
            flight_row(session, 101, speed=43, brakes="False"),
            flight_row(session, 102, speed=30, brakes="True"),
            flight_row(session, 103, speed=19, brakes="True"),
            flight_row(session, 104, speed=6, brakes="True"),
            flight_row(session, 105, speed=0.7, brakes="True"),
            flight_row(session, 106, speed=0.3, brakes="True"),
        ]
        events = [
            (100, "takeoff_brake_release", "phase=rotate|roll_m=0|speed_mps=0|status=LANDED"),
            (102, "abort_detected", "phase=launch|scenario=runway_abort|mode=runway_abort"),
            (103, "recovery_engine_failure", "id=RAPIER_1|kind=rapier|reason=flameout"),
        ]
        flight, event = write_pair(self.root, session, rows=rows, events=events)
        self.import_paths(flight, event)

        rejected, = [roll for roll in self.parsed_rolls()
                     if roll["kind"] == "rejected_takeoff_stop"]
        self.assertEqual(rejected["start_ut"], 102)
        self.assertEqual(rejected["end_ut"], 106)
        self.assertEqual(rejected["outcome"], "failure_during_stop")
        self.assertIn("failure_during_roll", rejected["quality_flags"])

        samples = self.parsed_samples(rejected)
        self.assertEqual([sample["ut"] for sample in samples], [102, 103, 104, 105, 106])
        braking = [sample for sample in samples if sample["ut"] >= 103]
        self.assertEqual([float(sample["raw"]["surface_speed"]) for sample in braking],
                         [19, 6, 0.7, 0.3])
        self.assertTrue(all(sample["raw"]["wheel_brakes"] == "True" for sample in braking))
        self.assertTrue(all(sample["derived"]["wheel_brakes"] is True for sample in braking))
        self.assertTrue(all("after_failure" in sample["derived"]["quality_flags"]
                            for sample in braking))
        self.assertTrue(all(sample["derived"]["fit_candidate"] is False for sample in braking))

    def test_ground_contingency_abort_in_launch_phase_is_a_rejected_takeoff(self):
        session = "ground_contingency_abort"
        rows = [
            flight_row(session, 200, speed=0, brakes="False"),
            flight_row(session, 201, speed=34, brakes="False"),
            flight_row(session, 202, speed=25, brakes="True", status="PRELAUNCH"),
            flight_row(session, 203, speed=8, brakes="True"),
            flight_row(session, 204, speed=0.7, brakes="True"),
            flight_row(session, 205, speed=0.3, brakes="True"),
        ]
        events = [
            (200, "takeoff_brake_release", "phase=rotate|roll_m=0|speed_mps=0|status=LANDED"),
            (202, "abort_detected", "phase=launch|scenario=contingency_abort|mode=contingency_abort"),
        ]
        flight, event = write_pair(self.root, session, rows=rows, events=events)
        self.import_paths(flight, event)

        rejected, = [roll for roll in self.parsed_rolls()
                     if roll["kind"] == "rejected_takeoff_stop"]
        self.assertEqual(rejected["start_ut"], 202)
        self.assertEqual(rejected["end_ut"], 205)
        self.assertEqual(rejected["outcome"], "stopped")
        samples = self.parsed_samples(rejected)
        self.assertEqual([sample["ut"] for sample in samples], [202, 203, 204, 205])
        self.assertEqual(samples[0]["raw"]["vessel_status"], "PRELAUNCH")
        self.assertTrue(all(sample["raw"]["wheel_brakes"] == "True" for sample in samples))
        self.assertTrue(all(sample["derived"]["wheel_brakes"] is True for sample in samples))

    def test_landed_or_crash_sample_after_liftoff_is_not_a_rejected_takeoff(self):
        session = "post_liftoff_antenna_strike"
        rows = [
            flight_row(session, 300, speed=0, brakes="False", step="launch"),
            flight_row(session, 301, speed=29, brakes="False", step="launch"),
            flight_row(session, 302, speed=42, altitude=3, vertical_speed=2,
                       status="FLYING", step="launch"),
            flight_row(session, 303, speed=31, status="LANDED", step="launch"),
            flight_row(session, 304, speed=0, status="DEAD", step="launch"),
        ]
        events = [
            (300, "takeoff_brake_release", "phase=rotate|roll_m=0|speed_mps=0|status=LANDED"),
            (302, "takeoff_liftoff", "phase=climb|roll_m=145|speed_mps=42|status=FLYING"),
            (303.1, "abort_detected", "phase=launch|scenario=contingency_abort|mode=contingency_abort"),
        ]
        flight, event = write_pair(self.root, session, rows=rows, events=events)
        self.import_paths(flight, event)

        rolls = self.parsed_rolls()
        self.assertEqual([roll["kind"] for roll in rolls], ["takeoff_roll"])
        takeoff, = rolls
        self.assertEqual(takeoff["start_ut"], 300)
        self.assertEqual(takeoff["end_ut"], 302)

    def test_braked_rejected_takeoff_is_a_separate_roll_kind(self):
        session = "rejected_takeoff"
        rows = [
            flight_row(session, 40, speed=0, brakes="False"),
            flight_row(session, 41, speed=46, brakes="False"),
            flight_row(session, 42, speed=31, brakes="True"),
            flight_row(session, 43, speed=0.6, brakes="True"),
            flight_row(session, 44, speed=0.2, brakes="True"),
        ]
        events = [
            (40, "takeoff_brake_release", "phase=rotate|roll_m=0|speed_mps=0|status=LANDED"),
            (41, "takeoff_sample", "phase=rotate|roll_m=110|speed_mps=46|status=LANDED"),
            (42, "abort_detected", "phase=launch|scenario=runway_abort|mode=runway_abort"),
        ]
        flight, event = write_pair(self.root, session, rows=rows, events=events)
        self.import_paths(flight, event)

        kinds = [roll["kind"] for roll in self.parsed_rolls()]
        self.assertIn("rejected_takeoff_stop", kinds)
        self.assertEqual(kinds.count("takeoff_roll"), 1)

    def test_legacy_fallback_needs_takeoff_progress_and_does_not_label_spool_or_taxi(self):
        moving_session = "legacy_takeoff"
        spool_session = "stationary_spool"
        taxi_session = "ordinary_taxi"
        moving = [
            flight_row(moving_session, 45, speed=8, step="rotate", substep="roll"),
            flight_row(moving_session, 46, speed=34, step="rotate", substep="roll"),
            flight_row(moving_session, 47, speed=59, altitude=1, vertical_speed=1,
                       status="FLYING", step="ascent", substep="initial_climb"),
        ]
        spool = [
            flight_row(spool_session, 1, speed=0, step="takeoff", substep="engine_spool",
                       phase="spooling"),
            flight_row(spool_session, 2, speed=0, step="takeoff", substep="engine_spool",
                       phase="spooling"),
        ]
        taxi = [
            flight_row(taxi_session, 1, speed=0.4, brakes="True", status="LANDED",
                       step="landing", substep="taxi"),
            flight_row(taxi_session, 2, speed=0.2, brakes="True", status="LANDED",
                       step="landing", substep="taxi"),
        ]
        moving_path = write_text(self.root / "legacy" / "a.csv", flight_csv(moving_session, moving))
        spool_path = write_text(self.root / "legacy" / "b.csv", flight_csv(spool_session, spool))
        taxi_path = write_text(self.root / "legacy" / "c.csv", flight_csv(taxi_session, taxi))
        self.import_paths(moving_path, spool_path, taxi_path)

        records = self.parsed_rolls()
        takeoff_sessions = [record["session"] for record in records if record["kind"] == "takeoff_roll"]
        self.assertEqual(takeoff_sessions, [moving_session])
        self.assertNotIn("landing_stop", [record["kind"] for record in records])

    def test_missing_landing_contact_remains_partial_and_never_claims_completion(self):
        session = "partial_landing"
        rows = [
            flight_row(session, 50, speed=12, altitude=0.1, step="landing", substep="rollout"),
            flight_row(session, 51, speed=0.7, brakes="True", step="landing", substep="rollout"),
        ]
        flight = write_text(self.root / "partial" / "flight.csv", flight_csv(session, rows))
        report = self.import_paths(flight)

        self.assertEqual(report["datasets_created"], 1)
        self.assertEqual(len(self.summary()["datasets_detail"]), 1)
        records = self.parsed_rolls()
        for roll in records:
            self.assertNotIn(str(roll["outcome"]).lower(), {"complete", "completed", "landed", "success"})
        dataset_json = json.dumps(self.summary()["datasets_detail"]).lower()
        self.assertTrue(any(word in dataset_json for word in ("partial", "flight_only", "missing_event")))

    def test_mixed_sessions_and_reused_session_counter_are_kept_separate(self):
        rows = [
            flight_row("flight_10", 60, speed=0), flight_row("flight_10", 61, speed=40),
            flight_row("flight_11", 70, speed=0), flight_row("flight_11", 71, speed=35),
        ]
        flight = write_text(self.root / "combined" / "misleading_name.csv",
                            flight_csv("flight_10", rows))
        events = [
            ("flight_10", 60, "takeoff_brake_release", "phase=rotate|roll_m=0|speed_mps=0"),
            ("flight_10", 61, "takeoff_liftoff", "phase=climb|roll_m=180|speed_mps=40"),
            ("flight_11", 70, "takeoff_brake_release", "phase=rotate|roll_m=0|speed_mps=0"),
            ("flight_11", 71, "takeoff_liftoff", "phase=climb|roll_m=160|speed_mps=35"),
        ]
        event = write_text(self.root / "combined" / "also_misleading.csv", event_csv(events))
        report = self.import_paths(flight, event)
        self.assertEqual(report["datasets_created"], 2)
        self.assertEqual(report["rolls_added"], 2)
        self.assertEqual(len(self.summary()["datasets_detail"]), 2)
        self.assertEqual({row["kind"] for row in self.rolls()}, {"takeoff_roll"})

        # Reusing the same session label with different times/content preserves
        # a distinct dataset instead of merging its evidence into either one.
        later_flight, later_event = write_pair(
            self.root / "later", "flight_10",
            rows=[flight_row("flight_10", 80, speed=0), flight_row("flight_10", 81, speed=52)],
            events=[(80, "takeoff_brake_release", "phase=rotate|roll_m=0|speed_mps=0"),
                    (81, "takeoff_liftoff", "phase=climb|roll_m=220|speed_mps=52")],
        )
        later = self.import_paths(later_flight, later_event)
        self.assertEqual(later["datasets_created"], 1)
        self.assertEqual(len(self.summary()["datasets_detail"]), 3)

    def test_ambiguous_same_session_variants_are_preserved_and_flagged(self):
        session = "ambiguous_session"
        flight_a = write_text(
            self.root / "variants" / "misleading_a.csv",
            flight_csv(session, [flight_row(session, 130, speed=0),
                                 flight_row(session, 131, speed=41)]),
        )
        flight_b = write_text(
            self.root / "variants" / "misleading_b.csv",
            flight_csv(session, [flight_row(session, 130, speed=0),
                                 flight_row(session, 131, speed=49)]),
        )
        event_a = write_text(
            self.root / "variants" / "unrelated_c.csv",
            event_csv([(session, 130, "takeoff_brake_release", "phase=rotate|roll_m=0|speed_mps=0|variant=A")]),
        )
        event_b = write_text(
            self.root / "variants" / "unrelated_d.csv",
            event_csv([(session, 130, "takeoff_brake_release", "phase=rotate|roll_m=0|speed_mps=0|variant=B")]),
        )
        result = self.import_paths(flight_a, flight_b, event_a, event_b)

        self.assertGreaterEqual(result["datasets_created"], 2)
        self.assertGreaterEqual(len(self.summary()["datasets_detail"]), 2)
        flags = json.dumps([dataset["quality_flags"] for dataset in self.summary()["datasets_detail"]]).lower()
        self.assertIn("ambiguous", flags)

    def test_malformed_time_and_unknown_body_are_preserved_with_quality_flags(self):
        session = "unknown_world"
        rows = [
            flight_row(session, 60, speed=0, body="MysteryPlanet"),
            flight_row(session, "bad-ut", speed=20, body="MysteryPlanet"),
        ]
        events = [(60, "takeoff_brake_release", "phase=rotate|roll_m=0|speed_mps=0")]
        flight = write_text(self.root / "unknown" / "flight.csv", flight_csv(session, rows))
        event = write_text(self.root / "unknown" / "events.csv",
                           event_csv([(session, *item) for item in events]))
        self.import_paths(flight, event)

        samples = self.db_rows("samples")
        raw_rows = [unpack_json(sample.get("raw_json"), {}) for sample in samples]
        flags = json.dumps([roll["quality_flags"] for roll in self.parsed_rolls()]).lower()
        self.assertIn("unknown_body_geometry", flags)
        self.assertIn("invalid_time_rows", flags)
        self.assertTrue(any(b"bad-ut" in zlib.decompress(row["raw_zlib"])
                            for row in self.db_rows("sources")))
        self.assertIn("mysteryplanet", json.dumps(raw_rows).lower())

    def test_notes_append_and_duplicate_annotation_is_idempotent(self):
        flight, event = write_pair(self.root, "annotated", rows=[flight_row("annotated", 90, speed=0)])
        self.import_paths(flight, event)
        dataset_id = self.one_dataset_id()

        roll_archive.annotate(dataset_id, "calm runway", tags=["minmus", "seed"], database_path=self.db)
        roll_archive.annotate(dataset_id, "calm runway", tags=["minmus", "seed"], database_path=self.db)
        roll_archive.annotate(dataset_id, "brake trace reviewed", tags=["reviewed"], database_path=self.db)

        annotations = self.summary()["datasets_detail"][0].get("annotations", [])
        self.assertEqual(len(annotations), 2)
        self.assertEqual({item["note"] for item in annotations}, {"calm runway", "brake trace reviewed"})

    def test_export_contains_parseable_csv_and_json(self):
        session = "exportable"
        flight, event = write_pair(
            self.root, session,
            rows=[flight_row(session, 100, speed=0), flight_row(session, 101, speed=30)],
            events=[(100, "takeoff_brake_release", "phase=rotate|roll_m=0|speed_mps=0"),
                    (101, "takeoff_liftoff", "phase=climb|roll_m=145|speed_mps=30")],
        )
        self.import_paths(flight, event)
        output = self.root / "export"
        result = roll_archive.export_archive(output, database_path=self.db)

        self.assertIsInstance(result, dict)
        csv_files = sorted(output.rglob("*.csv"))
        json_files = sorted(output.rglob("*.json"))
        self.assertTrue(csv_files)
        self.assertTrue(json_files)
        for path in csv_files:
            with path.open(newline="", encoding="utf-8-sig") as stream:
                rows = list(csv.DictReader(stream))
            self.assertTrue(rows, f"exported CSV has no data rows: {path.name}")
        for path in json_files:
            with path.open(encoding="utf-8") as stream:
                json.load(stream)
        jsonl_files = sorted(output.rglob("*.jsonl"))
        self.assertTrue(jsonl_files)
        for path in jsonl_files:
            with path.open(encoding="utf-8") as stream:
                rows = [json.loads(line) for line in stream if line.strip()]
            self.assertTrue(rows)

    def test_zip_upload_is_grouped_by_session_not_archive_or_member_name(self):
        session = "zip_session"
        rows = [flight_row(session, 110, speed=0), flight_row(session, 111, speed=25)]
        flight_text = flight_csv(session, rows)
        events_text = event_csv([
            (session, 110, "takeoff_brake_release", "phase=rotate|roll_m=0|speed_mps=0"),
            (session, 111, "takeoff_liftoff", "phase=climb|roll_m=120|speed_mps=25"),
        ])
        archive = self.root / "unrelated_name.zip"
        with zipfile.ZipFile(archive, "w", compression=zipfile.ZIP_DEFLATED) as bundle:
            bundle.writestr("nested/not-flight.csv", flight_text)
            bundle.writestr("other/events-anything.csv", events_text)

        result = self.import_paths(archive)
        self.assertEqual(result["datasets_created"], 1)
        self.assertEqual(result["rolls_added"], 1)
        self.assertEqual(self.summary()["datasets_detail"][0].get("session"), session)

    @unittest.skipUnless(shutil.which("bsdtar"), "bsdtar is not installed")
    def test_7z_upload_is_read_when_bsdtar_is_available(self):
        session = "seven_zip"
        rows = [flight_row(session, 120, speed=0), flight_row(session, 121, speed=27)]
        source = self.root / "7z-source"
        flight, event = write_pair(
            source, session, rows=rows,
            events=[(120, "takeoff_brake_release", "phase=rotate|roll_m=0|speed_mps=0"),
                    (121, "takeoff_liftoff", "phase=climb|roll_m=130|speed_mps=27")],
        )
        archive = self.root / "logs.7z"
        import subprocess
        subprocess.run(["bsdtar", "-a", "-cf", str(archive), "flight.csv", "events.csv"],
                       cwd=source, check=True, capture_output=True)

        result = self.import_paths(archive)
        self.assertEqual(result["datasets_created"], 1)
        self.assertEqual(result["rolls_added"], 1)


class SimulatedEvidenceGuardTest(unittest.TestCase):
    """Simulator CSVs use the real logger schema; only the run manifest marks them simulated."""

    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="pos-roll-archive-sim-")
        self.root = Path(self.temp.name)
        self.db = self.root / "archive.sqlite3"

    def tearDown(self):
        self.temp.cleanup()

    def simulator_run(self, simulated=True):
        run = self.root / "Simulator/output/run"
        write_text(run / "manifest.json", json.dumps({"simulated_evidence": simulated}))
        return write_pair(run / "POS_logs/flight_1", "sim_session",
                          rows=[flight_row("sim_session", 1, speed=0), flight_row("sim_session", 2, speed=30)])

    def assert_refused(self, *paths):
        with self.assertRaises(roll_archive.SimulatedEvidenceError):
            roll_archive.import_logs(list(paths), database_path=self.db)
        self.assertFalse(self.db.exists(), "a refused import must not create or touch the archive")

    def test_simulator_csv_files_and_their_directories_are_refused(self):
        flight, events = self.simulator_run()
        self.assert_refused(flight, events)
        self.assert_refused(flight.parent)
        self.assert_refused(self.root / "Simulator/output")

    def test_mixed_upload_containing_simulator_run_is_refused_as_a_whole(self):
        real = write_pair(self.root / "upload/real", "real_session")
        self.simulator_run()
        self.assert_refused(real[0], self.root / "Simulator/output/run/POS_logs/flight_1/flight.csv")

    def test_zip_carrying_a_simulator_manifest_is_refused(self):
        flight, events = self.simulator_run()
        bundle_path = self.root / "bundle.zip"
        with zipfile.ZipFile(bundle_path, "w") as bundle:
            bundle.write(flight, "run/POS_logs/flight_1/flight.csv")
            bundle.write(events, "run/POS_logs/flight_1/events.csv")
            bundle.write(self.root / "Simulator/output/run/manifest.json", "run/manifest.json")
        self.assert_refused(bundle_path)

    def test_cli_reports_refusal_without_a_traceback(self):
        flight, _events = self.simulator_run()
        with self.assertRaises(SystemExit) as raised:
            roll_archive.main(["--db", str(self.db), "import", str(flight)])
        self.assertIn("simulated_evidence", str(raised.exception.code))

    def test_manifest_without_simulated_flag_does_not_block_real_logs(self):
        flight, events = self.simulator_run(simulated=False)
        result = roll_archive.import_logs([flight, events], database_path=self.db)
        self.assertEqual(result["datasets_created"], 1)


if __name__ == "__main__":
    unittest.main()
