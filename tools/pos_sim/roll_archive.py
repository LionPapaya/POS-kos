#!/usr/bin/env python3
"""Local, append-only evidence archive for POS takeoff and stopping rolls.

Uses only the Python standard library. Raw CSV bytes are retained in SQLite,
including fields the current extractor does not understand. Nothing here fits
models, changes KerboScript, or runs inside a trajectory simulation.
"""
from __future__ import annotations

import argparse
import bisect
import csv
from datetime import datetime, timezone
import hashlib
import io
import json
import math
import os
from pathlib import Path
import shutil
import sqlite3
import subprocess
import tarfile
import zipfile
import zlib


VERSION = 1
DEFAULT_DATABASE = Path.home() / ".local/share/POS-kos/roll_archive.sqlite3"
RADII = {"Kerbin": 600000, "Mun": 200000, "Minmus": 60000, "Moho": 250000,
         "Eve": 700000, "Gilly": 13000, "Duna": 320000, "Ike": 130000,
         "Dres": 138000, "Laythe": 500000, "Vall": 300000, "Tylo": 600000,
         "Bop": 65000, "Pol": 44000, "Eeloo": 210000}
GROUND = {"LANDED", "PRELAUNCH"}


def encoded(value):
    return json.dumps(value, sort_keys=True, ensure_ascii=False, separators=(",", ":"), allow_nan=False)


def digest(value):
    return hashlib.sha256(value).hexdigest()


def now():
    return datetime.now(timezone.utc).isoformat()


def number(value):
    try:
        value = float(value)
        return value if math.isfinite(value) else None
    except (ValueError, TypeError):
        return None


def truth(value):
    return str(value).strip().lower() in {"true", "1", "yes"}


def detail(row):
    return dict(item.split("=", 1) for item in str(row.get("detail") or "").split("|") if "=" in item)


def connect(database_path=None):
    path = Path(database_path or os.environ.get("POS_ROLL_ARCHIVE_DB", DEFAULT_DATABASE)).expanduser()
    path.parent.mkdir(parents=True, exist_ok=True)
    db = sqlite3.connect(path, timeout=30)
    db.row_factory = sqlite3.Row
    db.execute("PRAGMA foreign_keys=ON")
    db.execute("PRAGMA busy_timeout=30000")
    db.executescript("""
      CREATE TABLE IF NOT EXISTS metadata(key TEXT PRIMARY KEY, value TEXT NOT NULL);
      CREATE TABLE IF NOT EXISTS sources(
        sha256 TEXT PRIMARY KEY, kind TEXT NOT NULL, byte_length INTEGER NOT NULL,
        fields_json TEXT NOT NULL, raw_zlib BLOB NOT NULL, received_at TEXT NOT NULL);
      CREATE TABLE IF NOT EXISTS source_locations(
        source_sha256 TEXT REFERENCES sources(sha256), location TEXT NOT NULL,
        first_seen TEXT NOT NULL, PRIMARY KEY(source_sha256,location));
      CREATE TABLE IF NOT EXISTS datasets(
        id TEXT PRIMARY KEY, session TEXT NOT NULL, first_ut REAL, last_ut REAL,
        body TEXT, extractor_version INTEGER NOT NULL, quality_flags_json TEXT NOT NULL,
        received_at TEXT NOT NULL);
      CREATE TABLE IF NOT EXISTS dataset_sources(
        dataset_id TEXT REFERENCES datasets(id), source_sha256 TEXT REFERENCES sources(sha256),
        PRIMARY KEY(dataset_id,source_sha256));
      CREATE TABLE IF NOT EXISTS rolls(
        id TEXT PRIMARY KEY, dataset_id TEXT NOT NULL REFERENCES datasets(id),
        kind TEXT NOT NULL, start_ut REAL NOT NULL, end_ut REAL NOT NULL,
        outcome TEXT NOT NULL, summary_json TEXT NOT NULL, quality_flags_json TEXT NOT NULL);
      CREATE TABLE IF NOT EXISTS samples(
        roll_id TEXT NOT NULL REFERENCES rolls(id), sequence INTEGER NOT NULL,
        ut REAL NOT NULL, source_sha256 TEXT NOT NULL REFERENCES sources(sha256),
        source_row INTEGER NOT NULL, derived_json TEXT NOT NULL, raw_json TEXT NOT NULL,
        PRIMARY KEY(roll_id,sequence));
      CREATE TABLE IF NOT EXISTS annotations(
        id TEXT PRIMARY KEY, dataset_id TEXT NOT NULL REFERENCES datasets(id),
        note TEXT NOT NULL, tags_json TEXT NOT NULL, received_at TEXT NOT NULL);
      CREATE INDEX IF NOT EXISTS datasets_session ON datasets(session);
      CREATE INDEX IF NOT EXISTS samples_time ON samples(ut);
    """)
    version = db.execute("SELECT value FROM metadata WHERE key='schema_version'").fetchone()
    if version and int(version[0]) != VERSION:
        db.close()
        raise ValueError("Archive schema version differs; migrate it explicitly, never overwrite it")
    db.execute("INSERT OR IGNORE INTO metadata VALUES('schema_version',?)", (str(VERSION),))
    db.execute("INSERT OR IGNORE INTO metadata VALUES('created_at',?)", (now(),))
    db.commit()
    return db, path


class SimulatedEvidenceError(ValueError):
    """An import would mix POS simulator output into the real flight-evidence archive."""


def _marks_simulated(data):
    try:
        return bool(json.loads(data).get("simulated_evidence"))
    except (ValueError, AttributeError):
        return False


def reject_simulated(path):
    """Refuse simulator logs: the simulator writes manifest.json with simulated_evidence=true."""
    path = Path(path)
    folders = [path] if path.is_dir() else []
    folders += list(path.parents)[:8]
    manifests = [folder / "manifest.json" for folder in folders]
    if path.is_dir():
        manifests += sorted(path.rglob("manifest.json"))
    for manifest in manifests:
        if manifest.is_file() and _marks_simulated(manifest.read_bytes()):
            raise SimulatedEvidenceError(
                f"refusing simulator-generated log {path}: {manifest} has simulated_evidence=true")


def reject_simulated_members(path, members):
    """Refuse an archive that carries a simulator manifest; members are (name, read) pairs."""
    for name, read in members:
        if name.lower().rsplit("/", 1)[-1] == "manifest.json" and _marks_simulated(read()):
            raise SimulatedEvidenceError(
                f"refusing simulator-generated archive {path}: member {name} has simulated_evidence=true")


def payloads(paths):
    """Read archive members without extracting paths into the filesystem."""
    for item in paths:
        path = Path(item).expanduser().resolve()
        reject_simulated(path)
        if path.is_dir():
            yield from payloads(sorted(path.rglob("*.csv")))
        elif path.suffix.lower() == ".csv":
            yield str(path), path.read_bytes()
        elif zipfile.is_zipfile(path):
            with zipfile.ZipFile(path) as archive:
                reject_simulated_members(path, [(m.filename, lambda m=m: archive.read(m))
                                                for m in archive.infolist() if not m.is_dir()])
                for member in archive.infolist():
                    if not member.is_dir() and member.filename.lower().endswith(".csv"):
                        yield f"{path}::{member.filename}", archive.read(member)
        elif path.suffix.lower() == ".7z":
            reader = shutil.which("bsdtar")
            if not reader:
                raise ValueError("7z import needs bsdtar; pass the uncompressed CSV files instead")
            names = subprocess.check_output([reader, "-tf", str(path)], text=True).splitlines()
            for member in names:
                if member.lower().endswith(".csv"):
                    yield f"{path}::{member}", subprocess.check_output([reader, "-xOf", str(path), "--", member])
        elif tarfile.is_tarfile(path):
            with tarfile.open(path) as archive:
                reject_simulated_members(path, [(m.name, lambda m=m: archive.extractfile(m).read())
                                                for m in archive.getmembers() if m.isfile()])
                for member in archive:
                    if member.isfile() and member.name.lower().endswith(".csv"):
                        yield f"{path}::{member.name}", archive.extractfile(member).read()
        else:
            raise ValueError(f"Unsupported log input: {path}")


def parse_payload(location, data):
    reader = csv.DictReader(io.StringIO(data.decode("utf-8-sig"), newline=""))
    fields = reader.fieldnames or []
    if not {"session", "ut"}.issubset(fields):
        return None
    kind = "events" if {"event", "detail"}.issubset(fields) else "flight"
    if kind == "flight" and not {"surface_speed", "vessel_status"}.issubset(fields):
        return None
    grouped = {}
    for index, raw in enumerate(reader, 2):
        # Keep malformed surplus fields too; the original bytes remain intact.
        raw = {key if key is not None else "__surplus_fields__": value for key, value in raw.items()}
        if not any(raw.values()):
            continue
        session = raw.get("session") or "missing_session_" + digest(data)[:16]
        grouped.setdefault(session, []).append({"raw": raw, "source_row": index,
            "source_sha256": digest(data), "source_kind": kind, "ut": number(raw.get("ut"))})
    return {"location": location, "data": data, "sha256": digest(data), "fields": fields,
            "kind": kind, "sessions": grouped}


def group_sources(sources):
    by_session = {}
    for source in sources:
        for session, rows in source["sessions"].items():
            part = {**source, "rows": rows,
                    "fingerprint": digest(encoded([r["raw"] for r in rows]).encode())}
            by_session.setdefault(session, []).append(part)
    for session, parts in by_session.items():
        unique = {}
        for part in parts:
            unique.setdefault((part["kind"], part["fingerprint"]), []).append(part)
        flight = [v for (kind, _), v in unique.items() if kind == "flight"]
        events = [v for (kind, _), v in unique.items() if kind == "events"]
        if len(flight) <= 1 and len(events) <= 1:
            yield session, parts, []
        else:
            # Reused counters / alternate exports are not silently combined.
            # Passing each intended flight pair in its own invocation resolves
            # which evidence belongs together without guessing from filenames.
            for variants in unique.values():
                yield session, variants, ["ambiguous_session_pairing"]


def distance(a, b, body):
    if body not in RADII or any(v is None for v in (*a, *b)):
        return None
    p, q = math.radians(a[0]), math.radians(b[0])
    dl = math.radians((b[1]-a[1]+180) % 360-180)
    h = math.sin((q-p)/2)**2 + math.cos(p)*math.cos(q)*math.sin(dl/2)**2
    return 2*RADII[body]*math.asin(min(1, math.sqrt(max(0, h))))


def nearest(rows, ut):
    return min(rows, key=lambda r: abs(r["ut"]-ut)) if rows else None


def coordinates(raw):
    return number(raw.get("latitude")), number(raw.get("longitude"))


def origin_at(rows, ut, event=None):
    if event:
        point = coordinates(detail(event["raw"]))
        if None not in point:
            return point
    if not rows:
        return None, None
    times = [r["ut"] for r in rows]
    pos = bisect.bisect_left(times, ut)
    a, b = rows[max(0, pos-1)], rows[min(len(rows)-1, pos)]
    first, last = coordinates(a["raw"]), coordinates(b["raw"])
    if None in (*first, *last):
        return coordinates(nearest(rows, ut)["raw"])
    fraction = 0 if a["ut"] == b["ut"] else max(0, min(1, (ut-a["ut"])/(b["ut"]-a["ut"])))
    return (first[0]+fraction*(last[0]-first[0]),
            first[1]+fraction*((last[1]-first[1]+180) % 360-180))


def context(rows, events, ut):
    near = nearest(rows, ut)
    raw = near["raw"] if near else {}
    selected = [e for e in events if e["ut"] <= ut and e["raw"].get("event") == "runway_selected"]
    runway = detail(selected[-1]["raw"]) if selected else {}
    body = raw.get("body")
    if not body:
        for event in events:
            if event["ut"] <= ut:
                body = detail(event["raw"]).get("body") or body
    return {"body": body, "site": runway.get("location"), "runway": runway.get("runway"),
            "runway_altitude_m": number(runway.get("altitude", raw.get("runway_altitude"))),
            "runway_heading_deg": number(runway.get("heading", raw.get("runway_heading")))}


def sample_point(item, rows, start, origin, ctx, failure_ut):
    raw = item["raw"]
    near = nearest(rows, item["ut"]) if item["source_kind"] == "events" else item
    base = near["raw"] if near else {}
    values = detail(raw) if item["source_kind"] == "events" else raw
    def get(*keys):
        for collection in (values, base):
            for key in keys:
                if collection.get(key) not in (None, ""):
                    return collection[key]
        return None
    point = {"ut": item["ut"], "elapsed_s": item["ut"]-start,
        "source_kind": item["source_kind"], "context_sample_ut": near["ut"] if near else None,
        **ctx, "latitude": number(get("latitude")), "longitude": number(get("longitude")),
        "mass_t": number(get("mass_t", "mass")), "airspeed_mps": number(get("airspeed", "speed_mps")),
        "surface_speed_mps": number(get("surface_speed")), "vertical_speed_mps": number(get("vs_mps", "vertical_speed")),
        "altitude_m": number(get("altitude")), "pitch_deg": number(get("pitch_deg", "pitch")),
        "heading_deg": number(get("heading")), "thrust_kn": number(get("thrust_kn", "thrust")),
        "throttle_command": number(get("throttle_command")), "throttle_actual": number(get("throttle_actual")),
        "wheel_brakes": None if get("wheel_brakes") is None else truth(get("wheel_brakes")),
        "gear": None if get("gear") is None else truth(get("gear")),
        "rapier_mode": get("rapier_mode"), "dynamic_pressure_atm": number(get("dynamic_pressure")),
        "status": get("status", "vessel_status"), "phase": get("phase", "step"),
        "logged_roll_m": number(values.get("roll_m")), "acceleration_mps2": None}
    point["displacement_m"] = distance(origin, (point["latitude"], point["longitude"]), ctx["body"])
    point["distance_m"] = point["logged_roll_m"] if point["logged_roll_m"] is not None else point["displacement_m"]
    point["distance_basis"] = "logger_release_distance" if point["logged_roll_m"] is not None else "body_reference_sphere"
    flags = []
    if ctx["body"] not in RADII:
        flags.append("unknown_body_geometry")
    if point["surface_speed_mps"] is None:
        flags.append("missing_surface_speed")
    if point["mass_t"] is None:
        flags.append("missing_mass")
    if point["distance_m"] is None:
        flags.append("missing_distance")
    if item["ut"] >= failure_ut:
        flags.append("after_failure")
    point["ground_sample"] = point["status"] in GROUND
    point["fit_candidate"] = point["ground_sample"] and not flags and point["distance_m"] is not None
    point["quality_flags"] = flags
    return {"ut": item["ut"], "source_sha256": item["source_sha256"], "source_row": item["source_row"],
            "derived": point, "raw": raw}


def extract_rolls(rows, events, dataset_flags):
    rows = sorted((r for r in rows if r["ut"] is not None), key=lambda r: r["ut"])
    events = sorted((e for e in events if e["ut"] is not None), key=lambda e: e["ut"])
    all_times = [r["ut"] for r in rows+events]
    if not all_times:
        return []
    last_ut = max(all_times)
    releases = [e for e in events if e["raw"].get("event") == "takeoff_brake_release"]
    starts = [(e["ut"], "takeoff_roll", e, []) for e in releases]
    if not releases:
        launch = [r for r in rows if r["raw"].get("step") in {"launch", "rotate"}
                  and number(r["raw"].get("surface_speed")) is not None
                  and number(r["raw"].get("surface_speed")) > 1 and not truth(r["raw"].get("wheel_brakes"))]
        if launch:
            starts.append((launch[0]["ut"], "takeoff_roll", None, ["release_not_observed"]))
    for event in events:
        data = detail(event["raw"])
        if event["raw"].get("event") == "abort_detected":
            near = nearest(rows, event["ut"])
            release_ut = max((e["ut"] for e in releases if e["ut"] <= event["ut"]), default=-math.inf)
            lifted = any(e["raw"].get("event") == "takeoff_liftoff" and release_ut <= e["ut"] <= event["ut"] for e in events)
            ground_abort = near and near["raw"].get("vessel_status") in GROUND and not lifted
            if data.get("mode") == "runway_abort" or (data.get("phase") in {"launch", "rotate"} and ground_abort):
                starts.append((event["ut"], "rejected_takeoff_stop", event, []))
        if event["raw"].get("event") == "landing_contact_state" and data.get("state") == "touchdown" and truth(data.get("confirmed")):
            starts.append((event["ut"], "landing_stop", event, []))
    if not any(kind == "landing_stop" for _, kind, _, _ in starts):
        previous = None
        for row in rows:
            raw = row["raw"]
            if raw.get("vessel_status") == "LANDED" and raw.get("step") not in {"launch", "rotate", "runway_abort"}:
                speed = number(raw.get("surface_speed"))
                airborne = previous and previous["raw"].get("vessel_status") == "FLYING"
                landing_phase = any(word in raw.get("step", "").lower() for word in ("land", "flare", "rollout"))
                if (airborne or landing_phase) and speed is not None and speed > 1:
                    starts.append((row["ut"], "landing_stop", None, ["contact_inferred_from_samples"]))
                    break
            previous = row
    starts.sort(key=lambda item: item[0])
    output = []
    for index, (start, kind, anchor, extra_flags) in enumerate(starts):
        if kind == "landing_stop" and any(r["kind"] == kind and r["start_ut"] <= start <= r["end_ut"] for r in output):
            continue
        flags = list(dataset_flags)+extra_flags
        limit = starts[index+1][0] if index+1 < len(starts) else last_ut
        later = [e for e in events if start <= e["ut"] <= limit]
        failures = [e for e in later if e["raw"].get("event") == "recovery_engine_failure"]
        failure_ut = failures[0]["ut"] if failures else math.inf
        selected_rows = [r for r in rows if start <= r["ut"] <= limit]
        rotation = next((e for e in later if e["raw"].get("event") == "takeoff_rotation"), None)
        liftoff = next((e for e in later if e["raw"].get("event") == "takeoff_liftoff"), None)
        screen = next((e for e in later if e["raw"].get("event") == "takeoff_screen_height"), None)
        if kind == "takeoff_roll":
            end = min(liftoff["ut"] if liftoff else limit, failure_ut)
            if not liftoff:
                inferred = next((r for r in selected_rows if r["raw"].get("vessel_status") == "FLYING"), None)
                if inferred:
                    end = min(inferred["ut"], end)
                    flags.append("liftoff_inferred_from_samples")
            # Restrict failure attribution to the departure, not a later orbital failure.
            departure_failure = next((e for e in failures if not screen or e["ut"] < screen["ut"]), None)
            if liftoff and departure_failure and departure_failure["ut"]-liftoff["ut"] <= 60:
                outcome = "failure_after_liftoff"
                flags.append("departure_failure")
            elif screen:
                outcome = "screen_height_observed"
            elif liftoff or "liftoff_inferred_from_samples" in flags:
                outcome = "liftoff_observed_climb_unconfirmed"
            else:
                outcome = "incomplete"
                flags.append("no_liftoff_observed")
        else:
            stop = None
            for a, b in zip(selected_rows, selected_rows[1:]):
                speeds = [number(r["raw"].get("surface_speed")) for r in (a, b)]
                if all(r["raw"].get("vessel_status") == "LANDED" for r in (a, b)) and all(v is not None and v <= 1 for v in speeds):
                    stop = b
                    break
            # Engine loss initiates many rejected takeoffs. Preserve the braking
            # sequence after it; per-sample flags prevent treating post-failure
            # data as an automatically acceptable calibration candidate.
            end = stop["ut"] if stop else limit
            outcome = "stopped" if stop else "incomplete"
            if not stop:
                flags.append("stop_not_observed")
            bounces = [e for e in later if e["raw"].get("event") == "landing_contact_state"
                       and detail(e["raw"]).get("state") in {"bounce", "recontact", "unconfirmed_rebound"} and e["ut"] <= end]
            if bounces:
                flags.append("bounce_or_recontact")
            if failures and failure_ut <= end:
                outcome = "failure_during_stop"
                flags.append("failure_during_roll")
        ctx = context(rows, events, start)
        if ctx["body"] not in RADII:
            flags.append("unknown_body_geometry")
        origin = origin_at(rows, start, anchor)
        points = []
        chosen = [r for r in rows if start <= r["ut"] <= end]
        chosen += [e for e in events if start <= e["ut"] <= end and e["raw"].get("event") in
                   {"takeoff_sample", "takeoff_brake_release", "takeoff_rotation", "takeoff_liftoff", "landing_contact_state"}]
        for item in sorted(chosen, key=lambda r: (r["ut"], r["source_kind"], r["source_row"])):
            point = sample_point(item, rows, start, origin, ctx, failure_ut)
            if kind != "takeoff_roll":
                # A takeoff_sample's roll_m has the brake-release origin,
                # not the touchdown/rejected-takeoff braking origin.
                point["derived"]["distance_m"] = point["derived"]["displacement_m"]
                point["derived"]["distance_basis"] = "body_reference_sphere"
            if "ambiguous_session_pairing" in flags or "nonmonotonic_timeline" in flags:
                point["derived"]["fit_candidate"] = False
            if kind == "takeoff_roll" and point["derived"]["wheel_brakes"] is not False:
                point["derived"]["fit_candidate"] = False
            points.append(point)
        flight_points = [p for p in points if p["derived"]["source_kind"] == "flight"]
        walked = 0.0
        previous_position = origin
        for point in flight_points:
            current_position = point["derived"]["latitude"], point["derived"]["longitude"]
            increment = distance(previous_position, current_position, ctx["body"])
            if increment is not None:
                walked += increment
                point["derived"]["path_distance_m"] = walked
                previous_position = current_position
            else:
                point["derived"]["path_distance_m"] = None
        for a, b in zip(flight_points, flight_points[1:]):
            dt = b["ut"]-a["ut"]
            va, vb = a["derived"]["surface_speed_mps"], b["derived"]["surface_speed_mps"]
            if dt > 0 and va is not None and vb is not None:
                b["derived"]["acceleration_mps2"] = (vb-va)/dt
        if len(flight_points) < 2:
            flags.append("sparse_flight_samples")
        summary = {**ctx, "origin_latitude": origin[0], "origin_longitude": origin[1],
            "start_speed_mps": points[0]["derived"]["surface_speed_mps"] if points else None,
            "end_speed_mps": points[-1]["derived"]["surface_speed_mps"] if points else None,
            "start_mass_t": points[0]["derived"]["mass_t"] if points else None,
            "end_distance_m": points[-1]["derived"]["distance_m"] if points else None,
            "sample_count": len(points), "stop_threshold_mps": 1 if kind != "takeoff_roll" else None,
            "rotation": detail(rotation["raw"]) if rotation else None,
            "liftoff": detail(liftoff["raw"]) if liftoff else None,
            "screen_height": detail(screen["raw"]) if screen else None,
            "first_failure_ut": None if failure_ut == math.inf else failure_ut,
            "events": [e["raw"] for e in later if e["raw"].get("event") != "takeoff_sample"]}
        output.append({"kind": kind, "start_ut": start, "end_ut": end, "outcome": outcome,
                       "summary": summary, "quality_flags": sorted(set(flags)), "samples": points})
    return output


def import_logs(paths, database_path=None):
    parsed, skipped = [], []
    for location, data in payloads(paths):
        source = parse_payload(location, data)
        if source:
            parsed.append(source)
        else:
            skipped.append(location)
    db, path = connect(database_path)
    result = {"database": str(path), "sources_added": 0, "datasets_created": 0,
              "datasets_seen": 0, "rolls_added": 0, "skipped_files": skipped, "datasets": []}
    try:
        db.execute("BEGIN IMMEDIATE")
        timestamp = now()
        for source in parsed:
            cursor = db.execute("INSERT OR IGNORE INTO sources VALUES(?,?,?,?,?,?)",
                (source["sha256"], source["kind"], len(source["data"]), encoded(source["fields"]),
                 zlib.compress(source["data"], 9), timestamp))
            result["sources_added"] += cursor.rowcount
            db.execute("INSERT OR IGNORE INTO source_locations VALUES(?,?,?)", (source["sha256"], source["location"], timestamp))
        for session, parts, initial_flags in group_sources(parsed):
            # Parsed content, not CSV line endings or upload order, determines identity.
            signatures = sorted(set((p["kind"], p["fingerprint"]) for p in parts))
            dataset_id = digest(encoded([VERSION, session, signatures]).encode())
            unique = {}
            for part in parts:
                unique.setdefault((part["kind"], part["fingerprint"]), part)
            rows = [r for (kind, _), p in unique.items() if kind == "flight" for r in p["rows"]]
            events = [r for (kind, _), p in unique.items() if kind == "events" for r in p["rows"]]
            flags = list(initial_flags)
            if not rows:
                flags.append("flight_samples_missing")
            if not events:
                flags.append("events_missing")
            for collection in (rows, events):
                if any(r["ut"] is None for r in collection):
                    flags.append("invalid_time_rows")
                times = [r["ut"] for r in collection if r["ut"] is not None]
                if any(b < a for a, b in zip(times, times[1:])):
                    flags.append("nonmonotonic_timeline")
            times = [r["ut"] for r in rows+events if r["ut"] is not None]
            body = context(sorted((r for r in rows if r["ut"] is not None), key=lambda r: r["ut"]),
                           sorted((r for r in events if r["ut"] is not None), key=lambda r: r["ut"]), min(times))["body"] if times else None
            cursor = db.execute("INSERT OR IGNORE INTO datasets VALUES(?,?,?,?,?,?,?,?)",
                (dataset_id, session, min(times) if times else None, max(times) if times else None,
                 body, VERSION, encoded(sorted(set(flags))), timestamp))
            created = bool(cursor.rowcount)
            result["datasets_created"] += int(created)
            result["datasets_seen"] += 1
            for part in parts:
                db.execute("INSERT OR IGNORE INTO dataset_sources VALUES(?,?)", (dataset_id, part["sha256"]))
            rolls = extract_rolls(rows, events, flags) if created else []
            roll_records = []
            for index, roll in enumerate(rolls):
                roll_id = digest(encoded([dataset_id, roll["kind"], roll["start_ut"], index]).encode())
                db.execute("INSERT INTO rolls VALUES(?,?,?,?,?,?,?,?)", (roll_id, dataset_id, roll["kind"],
                    roll["start_ut"], roll["end_ut"], roll["outcome"], encoded(roll["summary"]), encoded(roll["quality_flags"])))
                for sequence, sample in enumerate(roll["samples"]):
                    db.execute("INSERT INTO samples VALUES(?,?,?,?,?,?,?)", (roll_id, sequence, sample["ut"],
                        sample["source_sha256"], sample["source_row"], encoded(sample["derived"]), encoded(sample["raw"])))
                result["rolls_added"] += 1
                roll_records.append({k: roll[k] for k in ("kind", "start_ut", "end_ut", "outcome", "quality_flags")})
            result["datasets"].append({"id": dataset_id, "session": session, "created": created,
                                       "quality_flags": sorted(set(flags)), "rolls": roll_records})
        db.commit()
    except Exception:
        db.rollback()
        raise
    finally:
        db.close()
    return result


def annotate(dataset_id, note, tags=None, database_path=None):
    db, _ = connect(database_path)
    try:
        if not db.execute("SELECT 1 FROM datasets WHERE id=?", (dataset_id,)).fetchone():
            raise ValueError("Unknown dataset ID; use summary to find its complete ID")
        tags_json = encoded(tags or {})
        identity = digest(encoded([dataset_id, note, tags or {}]).encode())
        db.execute("INSERT OR IGNORE INTO annotations VALUES(?,?,?,?,?)", (identity, dataset_id, note, tags_json, now()))
        db.commit()
        return {"id": identity, "dataset_id": dataset_id}
    finally:
        db.close()


def archive_summary(database_path=None):
    db, path = connect(database_path)
    try:
        result = {"database": str(path), "schema_version": VERSION}
        for table in ("sources", "datasets", "rolls", "samples", "annotations"):
            result[table] = db.execute("SELECT COUNT(*) FROM "+table).fetchone()[0]
        result["datasets_detail"] = []
        for row in db.execute("SELECT * FROM datasets ORDER BY received_at,id"):
            item = dict(row)
            item["session_dataset_count"] = db.execute("SELECT COUNT(*) FROM datasets WHERE session=?", (row["session"],)).fetchone()[0]
            item["quality_flags"] = json.loads(item.pop("quality_flags_json"))
            item["rolls"] = [dict(r) for r in db.execute("SELECT id,kind,start_ut,end_ut,outcome FROM rolls WHERE dataset_id=?", (row["id"],))]
            item["annotations"] = [dict(r) for r in db.execute("SELECT note,tags_json,received_at FROM annotations WHERE dataset_id=?", (row["id"],))]
            result["datasets_detail"].append(item)
        return result
    finally:
        db.close()


def export_archive(output_dir, database_path=None, include_raw=False):
    directory = Path(output_dir)
    directory.mkdir(parents=True, exist_ok=True)
    db, path = connect(database_path)
    try:
        with (directory/"rolls.jsonl").open("w", encoding="utf-8") as stream:
            for row in db.execute("SELECT r.*,d.session FROM rolls r JOIN datasets d ON r.dataset_id=d.id ORDER BY d.received_at,r.start_ut"):
                item = dict(row)
                item["summary"] = json.loads(item.pop("summary_json"))
                item["quality_flags"] = json.loads(item.pop("quality_flags_json"))
                item["annotations"] = [dict(r) for r in db.execute("SELECT note,tags_json FROM annotations WHERE dataset_id=?", (row["dataset_id"],))]
                stream.write(encoded(item)+"\n")
        columns = ["roll_id", "sequence", "dataset_id", "session", "kind", "ut", "elapsed_s", "distance_m", "distance_basis",
            "latitude", "longitude", "altitude_m", "runway_altitude_m", "body", "site", "runway", "mass_t", "airspeed_mps",
            "surface_speed_mps", "vertical_speed_mps", "pitch_deg", "heading_deg", "thrust_kn", "throttle_command", "throttle_actual",
            "wheel_brakes", "gear", "rapier_mode", "dynamic_pressure_atm", "acceleration_mps2", "path_distance_m", "status", "phase", "source_kind",
            "source_sha256", "source_row", "fit_candidate", "quality_flags_json", "derived_json", "raw_json"]
        with (directory/"samples.csv").open("w", newline="", encoding="utf-8") as stream:
            writer = csv.DictWriter(stream, fieldnames=columns, extrasaction="ignore")
            writer.writeheader()
            for row in db.execute("SELECT s.*,r.dataset_id,r.kind,d.session FROM samples s JOIN rolls r ON s.roll_id=r.id JOIN datasets d ON d.id=r.dataset_id ORDER BY s.roll_id,s.sequence"):
                item = dict(row)
                derived = json.loads(item["derived_json"])
                item.update(derived)
                item["quality_flags_json"] = encoded(derived["quality_flags"])
                writer.writerow(item)
        (directory/"summary.json").write_text(json.dumps(archive_summary(path), indent=2)+"\n", encoding="utf-8")
        if include_raw:
            raw_dir = directory/"raw_sources"
            raw_dir.mkdir(exist_ok=True)
            for row in db.execute("SELECT sha256,raw_zlib FROM sources"):
                (raw_dir/(row["sha256"]+".csv")).write_bytes(zlib.decompress(row["raw_zlib"]))
        return {"database": str(path), "export_directory": str(directory.resolve()), "raw_included": include_raw}
    finally:
        db.close()


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--db", type=Path, help="Override the shared local archive (use a temporary path in tests)")
    commands = parser.add_subparsers(dest="command", required=True)
    importer = commands.add_parser("import", help="Import paired CSV uploads, directories, ZIP or 7z logs")
    importer.add_argument("paths", nargs="+", type=Path)
    commands.add_parser("summary")
    exporter = commands.add_parser("export")
    exporter.add_argument("output_dir", type=Path)
    exporter.add_argument("--raw", action="store_true", help="Also export exact original CSV bytes")
    notes = commands.add_parser("annotate", help="Append user-reported facts; never replace recorded evidence")
    notes.add_argument("dataset_id")
    notes.add_argument("--note", required=True)
    notes.add_argument("--tags", default="{}", help="Structured JSON facts with explicit provenance")
    args = parser.parse_args(argv)
    if args.command == "import":
        try:
            result = import_logs(args.paths, args.db)
        except SimulatedEvidenceError as error:
            raise SystemExit(f"error: {error}")
    elif args.command == "summary":
        result = archive_summary(args.db)
    elif args.command == "export":
        result = export_archive(args.output_dir, args.db, args.raw)
    else:
        result = annotate(args.dataset_id, args.note, json.loads(args.tags), args.db)
    print(json.dumps(result, indent=2))


if __name__ == "__main__":
    main()
