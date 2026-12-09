#!/usr/bin/env python3
"""Publish the files in release_manifest.txt to the public POS-kos repository.

Without --push this only shows what would change. Files are read from a
committed ref (default HEAD), never from the working tree.
"""
import argparse
import io
import subprocess
import sys
import tarfile
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
MANIFEST = ROOT / "tools" / "release_manifest.txt"
PUBLIC_URL = "https://github.com/LionPapaya/POS-kos.git"


def git(cwd, *args, binary=False):
    command = ["git", "-c", "core.autocrlf=false", "-c", "core.quotepath=false", *args]
    result = subprocess.run(command, cwd=cwd, capture_output=True)
    if result.returncode:
        sys.exit(f"git {' '.join(args)} failed:\n{result.stderr.decode(errors='replace')}")
    return result.stdout if binary else result.stdout.decode("utf-8", errors="replace")


def manifest_entries():
    lines = MANIFEST.read_text(encoding="utf-8").splitlines()
    return [line.strip() for line in lines if line.strip() and not line.startswith("#")]


def release_files(ref):
    tracked = git(ROOT, "ls-tree", "-r", "--name-only", "-z", ref).split("\0")
    selected = set()
    for entry in manifest_entries():
        matches = [p for p in tracked
                   if p == entry or (entry.endswith("/") and p.startswith(entry))]
        if not matches:
            sys.exit(f"Manifest entry matches nothing at {ref}: {entry}")
        selected.update(matches)
    leaked = [p for p in selected
              if p.endswith((".py", ".md")) and p != "readme.md"]
    if leaked:
        sys.exit("Refusing to publish development files:\n" + "\n".join(sorted(leaked)))
    return sorted(selected)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--ref", default="HEAD", help="commit or branch to publish")
    parser.add_argument("--public-url", default=PUBLIC_URL)
    parser.add_argument("--push", action="store_true", help="commit and push the release")
    parser.add_argument("-m", "--message", help="release commit message")
    args = parser.parse_args()

    files = release_files(args.ref)
    source = git(ROOT, "rev-parse", "--short", args.ref).strip()
    archive = git(ROOT, "archive", "--format=tar", args.ref, "--", *files, binary=True)

    with tempfile.TemporaryDirectory(prefix="pos-release-") as temp:
        clone = Path(temp) / "public"
        git(ROOT, "clone", "--quiet", "--depth", "1", args.public_url, str(clone))
        git(clone, "config", "core.autocrlf", "false")
        git(clone, "rm", "-rq", "--ignore-unmatch", ".")
        with tarfile.open(fileobj=io.BytesIO(archive)) as tar:
            tar.extractall(clone, filter="data")
        git(clone, "add", "--all", "--force")

        changes = git(clone, "diff", "--cached", "--name-status").strip()
        print(f"{len(files)} files from {args.ref} ({source})")
        if not changes:
            print("The public repository already matches.")
            return
        print(changes)
        if not args.push:
            print("\nDry run. Nothing was pushed; add --push to publish.")
            return
        git(clone, "commit", "--quiet", "-m", args.message or "Update POS flight distribution")
        git(clone, "push", "--quiet", "origin", "HEAD")
        print("\nPublished.")


if __name__ == "__main__":
    main()
