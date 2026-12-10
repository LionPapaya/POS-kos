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

The GamingPC has no Node. T3 Code's executable runs the replay's JavaScript
tests when `ELECTRON_RUN_AS_NODE=1` is set.

## Syncing

- Code, tests, docs: this repo. Pull before starting, push when stopping.
- Simulator: pull and push inside `Simulator/`.
- Not in git: `local.json`, logs, calibration (`POS_calibration/`, about 35 MB),
  simulator output. Copy these by hand or with a file-sync tool.

## Where data lives

| Data | Location |
| --- | --- |
| In-game logs | `<KSP>/Ships/Script/POS_logs/` (about 2 GB on the GamingPC) |
| Flight logbook (index and descriptions) | `<KSP>/Ships/Script/POS_logs/_logbook/`; search `LOGBOOK.md` |
| Roll archive database | MacBook `~/.local/share/POS-kos/roll_archive.sqlite3` |
| Flight evidence | GamingPC `C:\Users\Leon\POS-kos-flight-evidence` |
| Raw logs, replay assets and Blender files, calibration, old results | MacBook `~/Developer/POS-data/` (see its README; only copy, not backed up) |

## Older checkouts

These predate the 2026-12-09 split. Do not start new work in them.

- GamingPC `C:\Users\Leon\POS-kos`: old checkout of the public repo.
- GamingPC `C:\Users\Leon\Documents\GitHub\POS-kos`: second public checkout.
- MacBook `~/Documents/GitHub/POS-kos`: kept until its last two worktrees are
  closed. Its contents are saved in `~/Developer/POS-data` and on
  `archive/mac/*` branches.

Unpushed MacBook work is on `archive/mac/*`, uncommitted work on
`archive/mac/wip/*`. Not on `main`: the Duna targeted-landing change
(`wip/t3-06fa4930-...`) and a `brake_mu` 0.4 to 0.88 change
(`wip/t3-8927303e-...`).
