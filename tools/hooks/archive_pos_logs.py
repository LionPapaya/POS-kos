#!/usr/bin/env python3
"""Claude Code PostToolUse hook: archive real POS flight/event CSVs as soon as an agent touches them.

Replaces the AGENTS.md prose rule "when the user supplies POS logs, run the roll archive",
which agents ignored in 9/9 ablation runs. Content-deduplicated, refuses simulator output,
skips CSVs inside the current repository (fixtures, test data). Never blocks the tool call.
"""
import hashlib, json, os, re, sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))
from tools.pos_sim import roll_archive  # noqa: E402

POS_CSV = re.compile(r"^(flight|events)[-_0-9]*\.csv$", re.I)
MAX_FOLDERS = 6


def upload_roots():
    """Directories whose contents count as user-supplied uploads (colon-separated override)."""
    default = "~/.t3/userdata/attachments:~/.codex/attachments:~/.claude/uploads"
    return [Path(os.path.expanduser(p)).resolve() for p in os.environ.get("POS_UPLOAD_ROOTS", default).split(":") if p]


def candidates(tool_input, cwd):
    """Folders to archive: the folder of each explicitly named POS CSV, or upload-root directories."""
    raw = set(re.findall(r"""(?:~|/)[^\s"'`;|&<>()*?]+""", json.dumps(tool_input)))
    for value in (tool_input.get("file_path"), tool_input.get("path")):
        if value:
            raw.add(value)
    command = tool_input.get("command") or ""
    bases = [Path(os.path.expanduser(d)) for d in re.findall(r"""\bcd\s+["']?([^\s"';&|]+)""", command)]
    bases.append(Path(cwd))
    for token in re.findall(r"""[^\s"'`;|&<>()*?=]+\.csv\b""", command):
        if not token.startswith(("/", "~")):
            raw.update(str(base / token) for base in bases)
    roots = upload_roots()
    files, folders = set(), set()
    for item in raw:
        path = Path(os.path.expanduser(item.rstrip(",.:"))).resolve()
        if POS_CSV.match(path.name) and path.is_file():
            files.add(path)
            twin = path.with_name(re.sub(r"^(flight|events)", lambda m: "events" if m.group(1).lower() == "flight" else "flight", path.name, flags=re.I))
            if twin.is_file():
                files.add(twin)
        elif path.is_dir() and any(path == r or r in path.parents for r in roots):
            folders.add(path)
    return files, folders


def in_work_tree(path):
    """Repositories hold fixtures and historical exports, never fresh uploads: never backfill them."""
    return any((parent / ".git").exists() for parent in (path, *path.parents))


def log_files(folder, deep):
    patterns = ("*", "*/*", "*/*/*") if deep else ("*",)  # deep: upload roots only
    found = []
    for pattern in patterns:
        found += [p for p in folder.glob(pattern) if POS_CSV.match(p.name) and p.is_file()]
    return sorted(set(found))


def main():
    event = json.load(sys.stdin)
    project = Path(event.get("cwd") or os.getcwd()).resolve()
    named, uploads = candidates(event.get("tool_input") or {}, project)
    outside = lambda f: not (f == project or project in f.parents or in_work_tree(f))
    files = sorted(f for f in named if outside(f.parent))
    for folder in uploads:
        if outside(folder):
            files += log_files(folder, True)
    files = sorted(set(files))
    if not files:
        return
    if len({f.parent for f in files}) > MAX_FOLDERS:
        print(json.dumps({"hookSpecificOutput": {"hookEventName": "PostToolUse", "additionalContext":
            f"POS roll archive hook: {len({f.parent for f in files})} log folders touched at once; not archived "
            "automatically (bulk listing). If the user supplied these logs, run "
            "`python3 tools/pos_sim/roll_archive.py import <paths>` for the ones they supplied."}}))
        return
    db = os.environ.get("POS_ROLL_ARCHIVE_DB", str(roll_archive.DEFAULT_DATABASE))
    cache = Path(db + ".hook-seen.json")
    seen = set(json.loads(cache.read_text())) if cache.exists() else set()
    fresh = {}
    for f in files:
        key = hashlib.sha256(f"{f.resolve()}|{f.stat().st_mtime_ns}".encode()).hexdigest()
        if key not in seen:
            fresh.setdefault(f.parent, []).append((f, key))
    notes = []
    for folder, items in sorted(fresh.items()):
        paths = [f for f, _ in items]
        try:
            result = roll_archive.import_logs(paths)
            if len(result["skipped_files"]) == len(paths):
                seen.update(key for _, key in items)
                continue  # not POS logs: stay silent
            notes.append(f"{folder}: archived as real flight evidence (sources added {result['sources_added']}, "
                         f"datasets created {result['datasets_created']}, rolls added {result['rolls_added']}, "
                         f"skipped {len(result['skipped_files'])})")
        except roll_archive.SimulatedEvidenceError:
            notes.append(f"{folder}: simulator-generated (manifest simulated_evidence=true); NOT archived")
        except Exception as error:  # report, never block the agent's tool call
            notes.append(f"{folder}: archive import FAILED: {type(error).__name__}: {error}")
            continue
        seen.update(key for _, key in items)
    cache.write_text(json.dumps(sorted(seen)))
    if not notes:
        return
    print(json.dumps({"hookSpecificOutput": {"hookEventName": "PostToolUse", "additionalContext":
        "POS roll archive hook (" + db + "):\n- " + "\n- ".join(notes) +
        "\nTell the user what was archived, duplicated, refused or failed."}}))


if __name__ == "__main__":
    try:
        main()
    except Exception as error:
        print(f"archive_pos_logs hook error: {error}", file=sys.stderr)
