#!/usr/bin/env python3
"""Copy this checkout's POS scripts into the KSP installation on this machine.

Settings come from local.json in the repository root (see local.example.json).
A running KSP instance takes precedence over the configured path. Replaced
files are backed up first, and nothing in the destination is deleted.
"""
import argparse
import json
import os
import shutil
import subprocess
import sys
from datetime import datetime
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "tools"))
from release import release_files  # noqa: E402

LOG_MODES = ("none", "low", "medium", "high")


def load_config():
    path = ROOT / "local.json"
    if not path.exists():
        sys.exit("Missing local.json. Copy local.example.json and set the KSP path.")
    config = json.loads(path.read_text(encoding="utf-8"))
    if config.get("logging_mode") not in (None, *LOG_MODES):
        sys.exit(f"logging_mode must be one of {LOG_MODES}")
    return config


def running_ksp_root():
    """Return the folder of the running KSP instance, or None."""
    try:
        if os.name == "nt":
            output = subprocess.run(
                ["powershell", "-NoProfile", "-Command",
                 "(Get-Process KSP*,KSP_x64 -ErrorAction SilentlyContinue).Path"],
                capture_output=True, text=True).stdout
        else:
            output = subprocess.run(["ps", "-axo", "comm="],
                                    capture_output=True, text=True).stdout
    except OSError:
        return None
    for line in output.splitlines():
        executable = Path(line.strip())
        if executable.name in ("KSP_x64.exe", "KSP.exe"):
            return executable.parent
        if executable.name == "KSP" and "KSP.app" in executable.parts:
            return Path(*executable.parts[:executable.parts.index("KSP.app")])
    return None


def with_logging_mode(source, mode):
    """Set the logging default in the installed POS.ks only."""
    marker = b"RUNONCEPATH("
    index = source.index(marker)
    newline = b"\r\n" if b"\r\n" in source else b"\n"
    block = newline.join([
        b"if not(defined POS_LOGGING_MODE) {",
        b'    global POS_LOGGING_MODE is "' + mode.encode() + b'".',
        b"}", b""])
    return source[:index] + block + source[index:]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--dry-run", action="store_true")
    args = parser.parse_args()

    config = load_config()
    ksp_root = running_ksp_root()
    if ksp_root:
        print(f"KSP is running from {ksp_root}")
    else:
        ksp_root = Path(config["ksp_root"]).expanduser()
    destination = ksp_root / "Ships" / "Script"
    if not destination.is_dir():
        sys.exit(f"Not a KSP script folder: {destination}")

    changes = []
    tests = subprocess.run(["git", "ls-files", "Script/Tests"], cwd=ROOT,
                           capture_output=True, text=True).stdout.splitlines()
    for name in release_files("HEAD") + tests:
        if not name.startswith("Script/"):
            continue
        data = (ROOT / name).read_bytes()
        if name == "Script/POS.ks" and config.get("logging_mode"):
            data = with_logging_mode(data, config["logging_mode"])
        target = destination / name[len("Script/"):]
        if target.exists():
            current = target.read_bytes()
            if current.replace(b"\r\n", b"\n") == data.replace(b"\r\n", b"\n"):
                continue
        changes.append((target, data))

    if not changes:
        print("The installation is already up to date.")
        return
    backup = Path(config.get("backup_dir", "~/POS-kos-install-backups")).expanduser()
    backup = backup / datetime.now().strftime("%Y%m%d-%H%M%S")
    for target, data in changes:
        relative = target.relative_to(destination)
        print(("update " if target.exists() else "add    ") + relative.as_posix())
        if args.dry_run:
            continue
        if target.exists():
            (backup / relative).parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(target, backup / relative)
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(data)
    if args.dry_run:
        print("\nDry run. Nothing was copied.")
    else:
        print(f"\nInstalled {len(changes)} files. Backup: {backup}")


if __name__ == "__main__":
    main()
