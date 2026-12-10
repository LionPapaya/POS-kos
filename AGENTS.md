# POS-kos development

kOS flight software for the Poseidon SSTO in Kerbal Space Program. This is the
**private** development repository, `LionPapaya/POS-kos-dev`. Players get the
flight files from the public `LionPapaya/POS-kos`.

## Where things are

| Path | Contents |
| --- | --- |
| `Script/` | Flight code, plus in-game checks in `Script/Tests/` and `Script/Checks/` |
| `tests/` | Offline tests ([guide](tests/README.md)) |
| `tools/` | Release, deploy, gates and analysis tools ([index](tools/README.md)) |
| `docs/` | Everything explanatory ([index](docs/README.md)) |
| `Simulator/` | Separate private repo `POS-kos-simulator`, cloned here, ignored by this one |
| `code-atlas/`, `support/` | Source-map viewer and a chart-building helper |
| `readme.md`, `*.craft` | Published with the flight code |
| `local.json` | This machine's KSP path and logging level, untracked |

## What to read for a task

| Task | Read |
| --- | --- |
| Set up or sync a machine, find logs | [docs/machines.md](docs/machines.md) |
| Find a past flight, replay or watch one | [tools/flight-replay](tools/flight-replay/README.md) |
| Edit KerboScript | the rules below, [docs/offline-testing.md](docs/offline-testing.md) |
| Install into KSP, test in game | [docs/ksp-testing.md](docs/ksp-testing.md) |
| Publish to players | [docs/releasing.md](docs/releasing.md) |
| Aborts, contingencies | [docs/design/](docs/design/) |
| What is actually flight-proven | [docs/validation/status.md](docs/validation/status.md) |

## Rules

- **Git:** pull before starting, commit and push to this repo when stopping.
  Work on a branch for anything unfinished, and delete the branch and worktree
  once merged. Flight logs, calibration data and generated results stay out.
- **Public repo:** only `tools/release.py` writes to it, and `--push` only when
  the user asks for a release. Never add it as a remote here.
- **kOS names:** built-ins are read-only, including `ship` suffixes such as
  `altitude` and names such as `vessel`, `target` and `throttle`. Assigning one
  crashes the script. Use descriptive names (`craft_mass`, `target_site`).
  Run `tools/check-kos-bindings` on the final tree.
- **Flight logger:** every change to guidance, protection or control behavior
  also reviews the logger. Add the samples and state-transition events needed
  to validate it in a later flight. Keep the logger out of trajectory
  simulations and preserve its low/medium/high performance model.
- **Evidence:** a simulator pass is not KSP/FAR parity and never justifies a
  flight-guidance change on its own. Report what was and was not flown.
- **Docs:** when you move or add something, update this map and the folder index.

## Subagents

Delegate with T3 Code's `delegate_task` to `codex` / `gpt-6-luna` with
`reasoningEffort: high`, for nested subagents too, and put this preference in
the task text. On 2026-12-09 the user asked for Claude Sonnet or Haiku instead
because Codex usage was nearly exhausted. Use another model only when the user
asks, and say so rather than substituting silently.

## Flight-log evidence

When the user supplies POS flight or event CSVs, use the `pos-roll-archive`
skill before finishing the analysis
(`~/.codex/skills/pos-roll-archive/SKILL.md`; the archive is on the MacBook).
Save takeoff-roll, rejected-takeoff and landing-stop evidence, including failed
runs. Do not backfill old logs or refit models automatically. If the skill is
unavailable on this machine, say so instead of claiming the data was saved.
