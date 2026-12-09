# Machines and syncing

## Set up a clone

```sh
git clone https://github.com/LionPapaya/POS-kos-dev.git
cd POS-kos-dev
git config core.hooksPath .githooks
git clone https://github.com/LionPapaya/POS-kos-simulator.git Simulator
cp local.example.json local.json      # then set this machine's KSP path
```

## Machines

| | GamingPC (Windows) | MacBook |
| --- | --- | --- |
| This repo | `C:\Users\Leon\POS-kos-dev` | `~/Developer/POS-kos-dev` (outside iCloud) |
| Python | `py -3` (plain `python` is the Store stub) | `python3` (3.9) |
| KSP | `C:\Users\Leon\Documents\stock_` | Steam installation |
| GitHub CLI | not installed | `gh`, signed in |

On Windows run the simulator with `py -3 -X utf8`.

## Syncing

- Code, tests, docs: this repo. Pull before starting, push when stopping.
- Simulator: pull and push inside `Simulator/`.
- Not in git: `local.json`, logs, calibration (`POS_calibration/`, about 35 MB),
  simulator output. Copy these by hand or with a file-sync tool.

## Where data lives

| Data | Location |
| --- | --- |
| In-game logs | `<KSP>/Ships/Script/POS_logs/` (about 2 GB on the GamingPC) |
| Roll archive database | MacBook `~/.local/share/POS-kos/roll_archive.sqlite3` |
| Flight evidence | GamingPC `C:\Users\Leon\POS-kos-flight-evidence` |
| 3D replay assets and Blender files | MacBook `~/Documents/GitHub/POS-kos/tools/flight-replay/` only |

## Older checkouts

These predate the 2026-12-09 split. Do not start new work in them.

- GamingPC `C:\Users\Leon\POS-kos`: old checkout of the public repo.
- GamingPC `C:\Users\Leon\Documents\GitHub\POS-kos`: second public checkout.
- MacBook `~/Documents/GitHub/POS-kos`: has worktrees, uncommitted work and raw
  logs that were not migrated. Check before deleting anything there.

Unpushed MacBook work from before the split is kept on `archive/mac/*` branches.
