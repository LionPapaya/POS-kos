# Development guidance

## Repository layout and publishing

This is the private development repository. The public
`LionPapaya/POS-kos` repository holds only the flight distribution.

- Commit sources, tests, tools and docs here. Never push this history to the
  public repository. Enable the guard once per clone with
  `git config core.hooksPath .githooks`.
- Publish with `python tools/release.py` (shows the changes), then
  `python tools/release.py --push` when the user asks for a release.
  `tools/release_manifest.txt` lists everything that becomes public.
- Install into KSP with `python tools/deploy.py`. Machine settings live in the
  untracked `local.json`; start from `local.example.json`.
- Sync between machines through this repository: pull before starting, push
  when stopping. Flight logs and evidence stay out of git.
- Remove a task's worktree and branch once it is merged.

## Local KSP installation target

The user's active KSP installation is `C:\Users\Leon\Documents\stock_`.
Install POS scripts into its `Ships\Script` directory. Do not assume the Steam
installation is the correct destination. The currently running KSP instance is
always authoritative: inspect the running KSP process executable path before
deployment, and use that installation if it differs from the path above.
Back up the destination scripts before replacing them. The user currently wants
flight logging set to `high` in the installed copy; preserve that preference
when deploying updates.

For every change to flight guidance, vehicle protection, or control behavior, review the flight logger as part of the same change. Add or update the telemetry samples and state-transition events needed to validate the behavior in a later flight and diagnose failures. Keep the logger out of trajectory simulations and preserve its low/medium/high performance model.

## In-game POS testing

Use the **Trans Kerbin Asosiation** career save (the spelling shown in KSP and on disk).
Load a named `AGENT` quicksave with the aircraft's kOS CPU already running so
POS boots on load. The CPU is hidden on the aircraft. Verify that the terminal
shows `POS Ready` or that the expected POS screen opens.

- Choose a quicksave from the list below. To capture a new test setup, create a
  named quicksave using `AGENT <descriptive name>` and add its exact name and
  starting state here. Keep the kOS CPU running and preserve existing baselines.
- To place the active craft in a specific orbit, open the KSP cheat menu with
  **AltGr + F12** (right Alt + F12), then choose **Set Orbit**. Select the body
  and enter the orbital parameters. The semi-major axis is measured from the
  body's center, so add the body's radius to the desired circular orbit altitude.
- To set fuel quantities, click the **H** icon in the right flight toolbar to
  open **HyperEdit**, then click **Misc Tools**. Under **Resources**, click or
  drag the **LiquidFuel**, **MonoPropellant**, or **Oxidizer** slider. Scroll
  within the resource list if needed. Check the resulting fuel state before
  starting the test.

### Quicksave inventory

| Quicksave name | Starting state |
| --- | --- |
| `AGENT Landed on Laythe at Survey 1` | Landed at Laythe Survey 1, ready for takeoff. |
| `Agent POS in Polar Laythe Orbit 186750m` | Circular Laythe orbit at 186,750 m altitude and 90° inclination. |
| `AGENT in Kerbin Orbit Equator` | Near-equatorial Kerbin orbit at 2.8° inclination, with 108.751 km apoapsis and 103.714 km periapsis. |
| `AGENT in Kerbin Polar Orbit 86750m` | Circular Kerbin orbit at 86,750 m altitude and 90° inclination. |
| `AGENT In TEAM to KSC 09` | Descending near KSC at about 4,700 m ASL and 261 m/s airspeed. Poseidon Return is on the setup screen with KSC runway 09 selected in the reference screenshot. |
| `AGENT On final to KSC 09` | TEAM final toward KSC runway 09, about 4,000 m ASL and 212 m/s airspeed in the reference screenshot. |
| `AGENT in Polar Duna Orbit 166750m` | Circular Duna orbit at 166,750 m altitude and 90° inclination. |
| `AGENT Duna Fueled Landing Baseline` | Same polar Duna orbit with about 3,734 units of LiquidFuel and 785 units of Oxidizer. The current landing admission rejects this heavier fuel load. |
| `AGENT Duna Landing Comparison Orbit` | Circular polar Duna orbit at 166,750 m with about 2,502 units of LiquidFuel, 785 units of Oxidizer, and 275 units of MonoPropellant. |
| `AGENT Duna Landing Comparison Orbit 100km` | Circular polar Duna orbit at 100,000 m with about 2,502 units of LiquidFuel, 785 units of Oxidizer, and 275 units of MonoPropellant. POS boots on load. |
| `AGENT Duna Lowlands Before Burn` | Circular polar Duna orbit at 166,750 m with the original Lowlands deorbit node about 83 seconds ahead. The CPU and NERVs were running when the checkpoint was saved. |
| `AGENT Duna Powered Landing Approach Checkpoint` | Poseidon already running in the Lowlands return, aerodynamic glide at about 22.9 km altitude, 513 m/s airspeed, and -106 m/s vertical speed, with about 2,502 LiquidFuel and 785 Oxidizer. Saved before the powered descent; entry target and Duna landing guidance are active. |
| `AGENT Duna Powered Landing Pre-Brake Flight 574` | Flight 574 on the Lowlands return, in the Duna glide immediately before powered braking, about 5.6 km above terrain, 420 m/s airspeed, and -62 m/s vertical speed. Pad was about 129 km ahead; about 2,502 LiquidFuel and 785 Oxidizer remained. kOS and landing guidance were running. |
| `AGENT Duna Powered Landing Pre-Thrust Flight 574` | Flight 574 on the Lowlands return at the start of pitch-up, about 2.46 km above terrain, 254 m/s airspeed, and -52 m/s vertical speed, with no thrust yet. Pad was about 154 km away; about 2,502 LiquidFuel and 785 Oxidizer remained. kOS landing guidance was running. |

## Offline simulation workflow

Use the framework in `tools/pos_sim/` as the normal pre-KSP validation path. It is a deterministic approximation for finding source, guidance, timing, state-machine, and coarse dynamics failures; KSP remains the final authority for vehicle behavior.

- **GUI workbench status: experimental and incomplete.** `tools/test-pos gui` is a browser projection of a hosted kOS widget tree, not a KSP/Unity renderer. Its layout, timing, vessel state, image placement, and interactive behavior can differ from an in-game flight. Use it to diagnose source/state-machine/callback issues only; validate every GUI or vehicle-behavior conclusion in KSP before treating it as ready.

- Run `tools/test-pos audit` after every KerboScript edit. Run the relevant targeted unit tests while iterating, and run `tools/test-pos all` before handing off a completed change.
- Put pure guidance/control mathematics under tests that execute the real `.ks` functions through `tools/pos_sim/kos_runtime.py`. Keep the independent physics model separate from the onboard predictor so a shared implementation cannot make both agree falsely.
- For an end-to-end POS5 check, call `tools.pos_sim.scenarios.minmus_pos5()` from Python. It starts in Minmus orbit, executes `0:/POS5.ks` and its real flight-critical dependencies, models the deorbit node/engines/fuel/attitude/terrain, and automatically approves the exact `Execute this node` GUI action. Only `flight_log.ks` is virtualized as a passive observer, preserving the rule that logging must not affect simulated trajectories.
- Write full-run evidence to `tools/pos_sim/results/` by passing `trace_path` and `events_path`; inspect phase transitions, the first failure event, accepted-command health, alignment error, fuel, clearance, and terminal velocities before changing code. Generated reports and calibration data are local artifacts and must not be committed.
- Keep the standard simulation contract at 2,000 IPU and a 0.02-second physics tick unless a test explicitly studies another value. Do not remove scheduler yields or replace actual source execution with native reimplementations merely to make a scenario pass.
- Treat model gaps explicitly. The simulator does not yet reproduce aerodynamic moments, engine gimbal, flex, RCS authority, slopes, landing-gear suspension, bounce, or wheel friction. Prefer a conservative fix that is sound in both models, but do not tune production flight law indefinitely to compensate for a documented simulator omission; validate that final margin in KSP and use the flight logger to compare it afterward.
- When KSP/FAR calibration is needed, run `0:/Tests/POS_Calibrate.ks` in a safe flight or orbit and copy `POS_calibration/` beside the repository scripts. The framework selects valid local calibration automatically and labels analytic fallbacks in reports.

### Compiler compatibility gate

Before handing off any KerboScript change, run `python3 tools/check-kos-bindings` against the final source tree. This portable check is required even when numerical or flight simulations pass. Both offline interpreters also reject protected bindings at source load; do not bypass that validation or disable `CLOBBERBUILTINS` to obtain a pass.

Use the versioned catalog in `tools/pos_sim/builtin_catalog.py`, including actual short aliases and stock body names. Prefer descriptive names such as `craft_mass`, `target_site`, `orbit_note`, and `terrain_path_state`; do not guess which abbreviations are reserved. Add installed-game body/binding names when needed. See `KOS_VALIDATION.md` for the staged commit hook, CI gate, and catalog verification.

### Read only built in variables
There are a some build in variables in KOS. These are read only, trying to write to them will crash the script. These vars are all buildin functions, suffixes of ship like f.e. "altitude"  or things like "vessel". Make sure not to use these when writing new code.

use a this model as a subagent when running the tests to above
## Subagent model preference

Whenever you delegate work to a subagent, use GPT-6-Luna with
high reasoning effort, regardless of the main conversation's
selected model.

Use T3 Code's `delegate_task` tool and explicitly set this target
on every delegation:

{
  "providerInstanceId": "codex",
  "model": "gpt-6-luna",
  "options": {
    "reasoningEffort": "high"
  }
}

Apply this preference to nested subagents as well, and include it
in delegated task instructions so child agents follow it.

Use a different model or reasoning effort only when I explicitly
request it. If this configuration is unavailable, tell me rather
than silently substituting another model.

## POS flight-log evidence archive

Whenever a user supplies POS-kos flight/event CSV logs or an archive containing them, use the `pos-roll-archive` skill before completing the analysis. Read `/Users/leonlackas/.codex/skills/pos-roll-archive/SKILL.md` and run its importer on the supplied companion files. Save takeoff-roll, rejected-takeoff-stop, and landing-stop evidence, including failed or incomplete runs, in the shared local archive; report import failures or missing evidence. This rule applies in any thread handling POS logs, even outside the POS checkout. Consult the archive before later model calibration. Do not backfill unrelated historical logs or automatically refit/push models. If the skill is unavailable, say so rather than claiming the data was saved.
