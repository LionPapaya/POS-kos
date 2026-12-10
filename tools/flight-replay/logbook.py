#!/usr/bin/env python3
"""Index every POS flight log into a searchable logbook.

The index, the per-flight descriptions and a readable LOGBOOK.md live in
``<log dir>/_logbook/``, next to the logs they describe (not in git). Logs are
only read. Unchanged flights are taken from the cache.

    py -3 tools/flight-replay/logbook.py                 # refresh the index
    py -3 tools/flight-replay/logbook.py --digest DIR    # digests to describe
    py -3 tools/flight-replay/logbook.py --merge DIR     # add written descriptions
"""
from __future__ import annotations

import argparse
import csv
import json
import math
import os
import re
import sys
import time
from collections import Counter
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

INDEX_VERSION = 1
ROOT = Path(__file__).resolve().parent
REPO = ROOT.parent.parent
FLIGHT_NAME = re.compile(r"^flight_(\d+)$")
AIRBORNE = {"FLYING", "SUB_ORBITAL", "ORBITING", "ESCAPING"}
SURFACE = {"LANDED", "SPLASHED", "PRELAUNCH"}
RADII = {"moho": 250000, "eve": 700000, "gilly": 13000, "kerbin": 600000, "mun": 200000,
         "minmus": 60000, "duna": 320000, "ike": 130000, "dres": 138000, "jool": 6000000,
         "laythe": 500000, "vall": 300000, "tylo": 600000, "bop": 65000, "pol": 44000,
         "eeloo": 210000}
G0 = 9.80665
SENTINEL = 9e5


def default_log_dir():
    """The kOS log folder from local.json, or None when it is not configured."""
    try:
        config = json.loads((REPO / "local.json").read_text(encoding="utf-8"))
        return Path(config["ksp_root"]).expanduser() / "Ships" / "Script" / "POS_logs"
    except (OSError, ValueError, KeyError):
        return None


def flight_dirs(log_dir):
    found = []
    if log_dir and Path(log_dir).is_dir():
        for entry in os.scandir(log_dir):
            match = FLIGHT_NAME.match(entry.name)
            if match and entry.is_dir():
                found.append((int(match.group(1)), Path(entry.path)))
    return [path for _, path in sorted(found)]


def signature(folder):
    parts = []
    for name in ("flight.csv", "events.csv"):
        try:
            stat = (folder / name).stat()
            parts.append(f"{stat.st_size}:{int(stat.st_mtime)}")
        except OSError:
            parts.append("-")
    return f"{INDEX_VERSION}/" + "/".join(parts)


def number(text):
    try:
        value = float(text)
    except (TypeError, ValueError):
        return None
    return value if math.isfinite(value) and abs(value) < SENTINEL else None


def parse_detail(detail):
    return dict(part.split("=", 1) for part in detail.split("|") if "=" in part)


def truthy(text):
    return str(text).lower() in ("true", "1")


def runway_offsets(sample, body):
    """(metres along the runway from its start, metres right of centre line)."""
    keys = ("runway_start_latitude", "runway_start_longitude",
            "runway_end_latitude", "runway_end_longitude", "latitude", "longitude")
    values = [number(sample.get(key)) for key in keys]
    if any(value is None for value in values):
        return None
    lat0, lng0, lat1, lng1, lat, lng = values
    if lat0 == lat1 and lng0 == lng1:
        return None
    scale = RADII.get(body.lower(), 600000) * math.pi / 180
    cos = math.cos(math.radians(lat0))

    def local(a, b):
        return ((b - lng0 + 540) % 360 - 180) * scale * cos, (a - lat0) * scale

    ex, ey = local(lat1, lng1)
    px, py = local(lat, lng)
    length = math.hypot(ex, ey)
    if not length or math.hypot(px, py) > 50000:
        return None
    return (px * ex + py * ey) / length, (px * ey - py * ex) / length


def read_samples(path):
    """Yield dicts of the columns the logbook needs; tolerate a partial tail."""
    wanted = ("ut", "program", "body", "step", "vessel_status", "latitude", "longitude",
              "altitude", "radar_altitude", "airspeed", "surface_speed", "vertical_speed",
              "pitch", "roll", "mass", "dynamic_pressure", "mach", "acceleration_x",
              "acceleration_y", "acceleration_z", "gpws_pullup_active", "envelope_state",
              "terminal_phase", "terminal_go_around_reason", "runway_start_latitude",
              "runway_start_longitude", "runway_end_latitude", "runway_end_longitude",
              "terminal_liquid_fuel", "terminal_oxidizer", "terminal_gear")
    with open(path, newline="", encoding="utf-8", errors="replace") as handle:
        reader = csv.reader(line.replace("\0", "") for line in handle)
        header = next(reader, None)
        if not header:
            return
        columns = [(key, header.index(key)) for key in wanted if key in header]
        width = len(header)
        for row in reader:
            if len(row) >= width:
                yield {key: row[index] for key, index in columns}


def index_flight(folder):
    folder = Path(folder)
    info = {"id": folder.name, "number": int(FLIGHT_NAME.match(folder.name).group(1)),
            "signature": signature(folder), "samples": 0, "events": 0, "bytes": 0,
            "schema": None, "program": "", "body": "", "bodies": [], "runway": "",
            "date": None, "duration": 0, "steps": [], "touchdowns": [], "liftoffs": 0,
            "go_arounds": [], "pullups": 0, "upsets": [], "warnings": {}, "landing": None,
            "max": {}, "start": None, "end": None, "notes": []}
    flight, events_file = folder / "flight.csv", folder / "events.csv"
    for path in (flight, events_file):
        if path.exists():
            stat = path.stat()
            info["bytes"] += stat.st_size
            info["date"] = max(info["date"] or 0, int(stat.st_mtime))

    first_ut = last_ut = None
    warnings = Counter()
    programs, bodies = Counter(), []
    if events_file.exists():
        with open(events_file, newline="", encoding="utf-8", errors="replace") as handle:
            reader = csv.reader(line.replace("\0", "") for line in handle)
            next(reader, None)
            for row in reader:
                if len(row) < 7:
                    continue
                schema, _, ut, _, program, event, detail = row[:7]
                info["events"] += 1
                info["schema"] = info["schema"] or schema
                stamp = number(ut) if len(ut) else None
                try:
                    stamp = float(ut)
                except ValueError:
                    stamp = None
                if stamp is not None:
                    first_ut = stamp if first_ut is None else min(first_ut, stamp)
                    last_ut = stamp if last_ut is None else max(last_ut, stamp)
                if program:
                    programs[program] += 1
                values = None
                if event == "flight_start":
                    values = parse_detail(detail)
                    if values.get("body"):
                        bodies.append(values["body"])
                elif event == "runway_selected":
                    values = parse_detail(detail)
                    info["runway"] = f"{values.get('location', '?')} {values.get('runway', '')}".strip()
                elif event == "landing_outcome":
                    values = parse_detail(detail)
                    info["landing"] = {key: values[key] for key in
                                       ("success", "reason", "along_track", "cross_track")
                                       if key in values}
                elif event == "step":
                    name = detail.split("|")[0].replace("value=", "")
                    if not info["steps"] or info["steps"][-1] != name:
                        info["steps"].append(name)
                if re.search(r"abort|go_around|fail|reject|emergency|upset|contingency|crash|"
                             r"flameout|divert|held", event) and not event.endswith("_sample"):
                    warnings[event] += 1

    previous = None
    status_since = None
    peak = {}
    first = last = None

    def best(key, value, larger=True):
        if value is None:
            return
        if key not in peak or (value > peak[key] if larger else value < peak[key]):
            peak[key] = value

    if flight.exists():
        for sample in read_samples(flight):
            info["samples"] += 1
            try:
                ut = float(sample.get("ut", ""))
            except ValueError:
                continue
            first_ut = ut if first_ut is None else min(first_ut, ut)
            last_ut = ut if last_ut is None else max(last_ut, ut)
            status = sample.get("vessel_status", "").upper()
            body = sample.get("body") or (bodies[-1] if bodies else "Kerbin")
            if not bodies or bodies[-1] != body:
                bodies.append(body)
            if sample.get("program"):
                programs[sample["program"]] += 1
            step = sample.get("step", "")
            if step and step not in info["steps"][-3:]:
                info["steps"].append(step)
            airborne = status in AIRBORNE
            best("altitude", number(sample.get("altitude")))
            best("speed", number(sample.get("surface_speed")))
            if airborne:
                q = number(sample.get("dynamic_pressure"))
                best("q_kpa", None if q is None else q * 101.325)
                if q and q > 0.001:
                    best("mach", number(sample.get("mach")))
                parts = [number(sample.get(f"acceleration_{axis}")) for axis in "xyz"]
                if None not in parts:
                    best("g", math.hypot(*parts) / G0)
                radar = number(sample.get("radar_altitude"))
                if radar is not None and radar < 300:
                    sink = number(sample.get("vertical_speed"))
                    best("sink_low", None if sink is None else -sink)
            if previous:
                was = previous.get("vessel_status", "").upper()
                lasted = ut - status_since if status_since is not None else 0
                if was in SURFACE and airborne:
                    if lasted > 2:
                        info["liftoffs"] += 1
                elif was in AIRBORNE and status in SURFACE and lasted > 2:
                    sinks = [v for v in (number(previous.get("vertical_speed")),
                                         number(sample.get("vertical_speed"))) if v is not None]
                    offsets = runway_offsets(sample, body)
                    touch = {"sink": round(-min(sinks), 1) if sinks else None,
                             "speed": rounded(number(sample.get("surface_speed")), 1),
                             "pitch": rounded(number(sample.get("pitch")), 1),
                             "roll": rounded(number(sample.get("roll")), 1),
                             "gear": truthy(sample.get("terminal_gear")),
                             "surface": status.lower()}
                    if offsets:
                        touch["along"], touch["cross"] = round(offsets[0]), round(offsets[1])
                    info["touchdowns"].append(touch)
                if (was in SURFACE) != (status in SURFACE):
                    status_since = ut
                if truthy(sample.get("gpws_pullup_active")) and not truthy(previous.get("gpws_pullup_active")):
                    info["pullups"] += 1
                reason = sample.get("terminal_go_around_reason", "")
                if reason and reason.lower() not in ("none", "inactive", "0", "false") and \
                        reason != previous.get("terminal_go_around_reason"):
                    info["go_arounds"].append(reason)
                state = sample.get("envelope_state", "")
                if state and state.lower() != "normal" and state != previous.get("envelope_state") \
                        and state not in info["upsets"]:
                    info["upsets"].append(state)
            else:
                first, status_since = sample, ut
            previous = sample
        last = previous

    def snapshot(sample):
        if not sample:
            return None
        offsets = runway_offsets(sample, sample.get("body") or (bodies[-1] if bodies else "Kerbin"))
        result = {"status": sample.get("vessel_status", ""), "step": sample.get("step", ""),
                  "altitude": rounded(number(sample.get("altitude"))),
                  "radar": rounded(number(sample.get("radar_altitude"))),
                  "speed": rounded(number(sample.get("surface_speed")), 1),
                  "vs": rounded(number(sample.get("vertical_speed")), 1),
                  "mass": rounded(number(sample.get("mass")), 1)}
        if offsets and sample.get("vessel_status", "").upper() in SURFACE:
            result["along"], result["cross"] = round(offsets[0]), round(offsets[1])
        return result

    info["start"], info["end"] = snapshot(first), snapshot(last)
    info["max"] = {key: round(value, 2) for key, value in peak.items()}
    info["duration"] = round(last_ut - first_ut) if first_ut is not None else 0
    info["program"] = programs.most_common(1)[0][0] if programs else ""
    info["bodies"] = list(dict.fromkeys(bodies))
    info["body"] = bodies[0] if bodies else ""
    info["warnings"] = dict(warnings.most_common(8))
    info["steps"] = info["steps"][:24]
    info["go_arounds"] = info["go_arounds"][:8]
    info["outcome"] = classify(info)
    return info


def rounded(value, digits=0):
    if value is None:
        return None
    return round(value, digits) if digits else round(value)


def classify(info):
    """One word for how the log ends. Heuristic; the log may simply stop early."""
    if not info["samples"]:
        return "no-telemetry"
    end, touches = info["end"], info["touchdowns"]
    status = end["status"].upper()
    landing = info["landing"]
    # A fast, steep final sample just above the ground is where logging dies.
    if status in AIRBORNE and end["radar"] is not None and end["radar"] < 150 and (end["vs"] or 0) < -15:
        return "crash-suspected"
    if touches and (touches[-1]["sink"] or 0) > 12:
        return "crash-suspected"
    if landing:
        if truthy(landing.get("success")):
            return "landed"
        return "off-runway" if landing.get("reason") == "off_runway_stop" else "landing-failed"
    if status == "ORBITING":
        return "orbit"
    if touches:
        if status in AIRBORNE:
            return "airborne-after-touch"
        return "hard-landing" if (touches[-1]["sink"] or 0) > 4 else "landed"
    if status in SURFACE:
        return "ground-only" if not info["liftoffs"] else "landed"
    return "ends-airborne"


def load_json(path, fallback):
    try:
        return json.loads(Path(path).read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return fallback


def save_json(path, value):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_suffix(f".{os.getpid()}.tmp")
    temporary.write_text(json.dumps(value, separators=(",", ":")), encoding="utf-8")
    os.replace(temporary, path)


def refresh(log_dir, jobs=None, progress=None):
    """Return every flight's index entry, re-reading only changed logs."""
    log_dir = Path(log_dir)
    cache_path = log_dir / "_logbook" / "index.json"
    cache = load_json(cache_path, {})
    folders = flight_dirs(log_dir)
    stale = [f for f in folders if cache.get(f.name, {}).get("signature") != signature(f)]
    if stale:
        if len(stale) > 8:
            with ProcessPoolExecutor(max_workers=jobs) as pool:
                results = []
                for result in pool.map(index_flight, [str(f) for f in stale], chunksize=1):
                    results.append(result)
                    if progress:
                        progress(len(results), len(stale))
        else:
            results = [index_flight(f) for f in stale]
        for result in results:
            cache[result["id"]] = result
    names = {f.name for f in folders}
    if stale or set(cache) - names:
        cache = {key: value for key, value in cache.items() if key in names}
        save_json(cache_path, cache)
    return [cache[f.name] for f in folders if f.name in cache]


def descriptions(log_dir):
    return load_json(Path(log_dir) / "_logbook" / "descriptions.json", {})


def digest_line(info):
    """Compact facts about one flight, for writing its description."""
    keys = ("id", "program", "bodies", "runway", "schema", "duration", "samples", "events",
            "outcome", "steps", "start", "end", "liftoffs", "touchdowns", "landing",
            "go_arounds", "pullups", "upsets", "warnings", "max")
    short = {key: info[key] for key in keys if info.get(key) not in (None, "", [], {}, 0)}
    short["date"] = time.strftime("%Y-%m-%d", time.localtime(info["date"])) if info["date"] else None
    if len(short.get("touchdowns", [])) > 4:
        short["touchdown_count"] = len(short["touchdowns"])
        short["touchdowns"] = short["touchdowns"][:2] + short["touchdowns"][-2:]
    return json.dumps(short, separators=(",", ":"))


def write_digests(log_dir, flights, out_dir, batches):
    known = descriptions(log_dir)
    missing = [f for f in flights if known.get(f["id"], {}).get("signature") != f["signature"]]
    out_dir = Path(out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    size = math.ceil(len(missing) / batches) if missing else 0
    for batch in range(batches if size else 0):
        part = missing[batch * size:(batch + 1) * size]
        if part:
            (out_dir / f"digest_{batch + 1:02}.jsonl").write_text(
                "\n".join(digest_line(f) for f in part) + "\n", encoding="utf-8")
    print(f"{len(missing)} flights need a description; digests in {out_dir}")


def merge_descriptions(log_dir, flights, source):
    """Merge ``*.json`` files holding {flight id: {summary, tags}}."""
    known = descriptions(log_dir)
    current = {f["id"]: f for f in flights}
    added = 0
    for path in sorted(Path(source).glob("*.json")):
        for key, value in load_json(path, {}).items():
            if key in current and isinstance(value, dict) and value.get("summary"):
                known[key] = {"summary": str(value["summary"]).strip(),
                              "tags": [str(t) for t in value.get("tags", [])][:8],
                              "signature": current[key]["signature"]}
                added += 1
    save_json(Path(log_dir) / "_logbook" / "descriptions.json", known)
    write_markdown(log_dir, flights)
    print(f"merged {added} descriptions; {len(set(current) - set(known))} flights still without one")


def write_markdown(log_dir, flights):
    known = descriptions(log_dir)
    lines = ["# POS flight logbook", "",
             "Generated by `tools/flight-replay/logbook.py`; search it as text. "
             "Descriptions are written by a small model from log statistics: "
             "check the log before relying on one.", "",
             "| Flight | Date | Program | Body | Outcome | Tags | Description |",
             "| --- | --- | --- | --- | --- | --- | --- |"]
    for info in reversed(flights):
        note = known.get(info["id"], {})
        date = time.strftime("%Y-%m-%d %H:%M", time.localtime(info["date"])) if info["date"] else ""
        cells = [info["id"], date, info["program"], info["body"], info["outcome"],
                 ", ".join(note.get("tags", [])), note.get("summary", "")]
        lines.append("| " + " | ".join(str(c).replace("|", "/").replace("\n", " ") for c in cells) + " |")
    path = Path(log_dir) / "_logbook" / "LOGBOOK.md"
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text("\n".join(lines) + "\n", encoding="utf-8")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--logs", type=Path, default=default_log_dir(), help="POS_logs folder")
    parser.add_argument("--jobs", type=int, help="parallel readers")
    parser.add_argument("--digest", type=Path, help="write digests of undescribed flights here")
    parser.add_argument("--batches", type=int, default=8)
    parser.add_argument("--merge", type=Path, help="merge description JSON files from here")
    args = parser.parse_args()
    if not args.logs or not args.logs.is_dir():
        sys.exit("No log folder. Set ksp_root in local.json or pass --logs.")
    started = time.time()
    flights = refresh(args.logs, args.jobs,
                      lambda done, total: done % 50 == 0 and print(f"  {done}/{total}", flush=True))
    print(f"{len(flights)} flights indexed in {time.time() - started:.0f} s")
    if args.digest:
        write_digests(args.logs, flights, args.digest, args.batches)
    if args.merge:
        merge_descriptions(args.logs, flights, args.merge)
    else:
        write_markdown(args.logs, flights)


if __name__ == "__main__":
    main()
