# POS offline simulation and regression framework

This framework catches mathematical, timing, state-contract, and coarse flight-dynamics failures before opening KSP. It executes the real pure KerboScript PDI functions, applies an approximate kOS instruction scheduler at 2,000 IPU, advances independent physics at 0.02 seconds, validates supplied flight logs, and consumes KSP/FAR calibration CSVs when available.

It is a preflight test system, not a claim that KSP has been reproduced. Every report names the active aerodynamic and terrain models so an analytic fallback cannot be mistaken for FAR calibration.

## Quick start

From the repository root:

```sh
tools/test-pos all
```

Individual checks are available for faster iteration:

```sh
tools/test-pos audit
tools/test-pos gui
tools/test-pos gui --smoke
tools/test-pos logs
tools/test-pos pdi
tools/test-pos pos5 --trace tools/pos_sim/results/pos5_trace.csv --events tools/pos_sim/results/pos5_events.csv
tools/test-pos tests
tools/test-pos all --json tools/pos_sim/results/latest.json
```

`all` intentionally leaves out `pos5`: the complete hosted mission is an integration run and currently takes about a minute on this machine.

The existing standard-library command remains supported:

```sh
python3 -m unittest discover -s tests -v
```

Generated reports under `tools/pos_sim/results/` are ignored by Git.

## GUI workbench

`tools/test-pos gui` starts a loopback-only browser workbench for the POS
windows.  Select a window at left, adjust the vehicle/guidance inputs, and use
the rendered buttons, popup menus, text fields, and sliders as if they were
kOS widgets.  The workbench executes the checked-in KerboScript GUI functions
and renders their resulting widget tree; it does not maintain a separate copy
of POS layouts or labels.  The re-entry, ascent, TEAM, terminal-route,
launcher, aerobrake, docking, and RSVP interfaces are available.

The renderer models the kOS GUI semantics that POS uses: hidden GUI roots and
inherited visibility, H/V boxes versus transparent layouts, `SHOWONLY`, mutable
style offsets, rich text/image labels, toggle buttons, reversed slider
endpoints, popup de-selection, and callbacks only for simulated user actions.
It uses a local approximation of KSP's stock skin because Unity's actual
runtime skin is owned by KSP; widget behavior and POS layout/style state come
from the same source consumed by the flight simulator.

Use `tools/test-pos gui --smoke` in automated checks.  It builds every
selectable view and exits without opening a browser.

## What is modeled

| Area | Current behavior | Important boundary |
| --- | --- | --- |
| KerboScript | The real `pdi_guidance.ks` and `pdi_terminal.ks` pure functions execute in a strict subset interpreter. A second hosted runtime executes `POS5.ks`, its vacuum-landing executive, navigation, control, node, craft, and math sources. Unknown syntax fails instead of being skipped. | This is not the complete kOS language or VM. The host implements the POS5-facing GUI, lock, vessel, node, engine, and steering surface rather than claiming general compatibility. `flight_log.ks` alone is replaced with a passive observer. |
| CPU time | AST work has conservative opcode weights. A 2,000-IPU budget is replenished once per 0.02-second physics tick; exhaustion resumes next tick and every `WAIT`, including `WAIT 0`, yields at least one tick. Per-function profiles are reported. | Counts are approximate because the test runtime does not compile to kOS bytecode. The tick/yield boundary matches kOS behavior. |
| Translation | Three-dimensional gravity, body rotation, rotating-atmosphere relative velocity, actual-forward thrust, mass flow, and terrain collision at a fixed 0.02-second step. Continuous invariant flags cover non-finite dynamics, throttle bounds, the Poseidon q=12 kPa limit, propellant exhaustion, and terrain contact. | The truth integrator is deliberately independent from PDI's onboard predictor. |
| Attitude | Orientation, angular rate, box-inertia estimate, finite reaction-wheel torque, turn-rate command, and thrust along the achieved—not requested—direction. | No aerodynamic moment, control-surface moment, gimbal, flex, or RCS yet. |
| Engines | POS5 derives the two LV-N engines from the `Poseidon SSTO Block 2.craft` part count and stock part specifications. Its resource list is LiquidFuel only; Oxidizer is carried in vehicle mass and is never burned by a NERV. | Air-breathing thrust's velocity/intake dependence still needs controlled flown samples. Tank layout and crossfeed are not modeled. |
| Aerodynamics | Four-dimensional FAR interpolation over altitude, speed, AoA, bank, and configuration when `Script/POS_calibration/far.csv` is present. Otherwise a clearly named conservative analytic smoke-test model is used. | The current truth integrator uses the zero-bank pitch-plane slice; the full bank data is retained for a later complete relative-wind model. |
| Terrain | The local 4096×2048 Kittopia Kerbin heightmap is used automatically when present. Other bodies are round unless a terrain model is supplied. Terrain collision is radial. | No slopes, landing-gear suspension, bounce, runway friction, or braking. |
| Bodies | All 17 stock bodies have radius, gravitational parameter, rotation, atmosphere bounds, and terrain ranges. A local `bodies.csv` automatically overrides constants. | The fallback atmosphere curve is an approximation; calibrated FAR forces take precedence. |
| Logs | Ten unmodified supplied traces are checked for schema-independent CSV validity and key events. The full-entry trace is a successful entry/terminal/runway-stop regression. Seven Minmus traces remain known-failure evidence. | Old schemas are read as supplied; they are not rewritten or presented as exact state replays. Missing inertial position in old logs makes the PDI seed explicitly approximate. |
| Source tree | Every `.ks` file receives UTF-8, balanced delimiter/string, and static `RUNPATH`/`RUNONCEPATH` checks. | This is a fast audit, not a complete kOS compilation. |

## Full POS5 integration run

`tools/test-pos pos5` starts the modeled Poseidon in a circular Minmus orbit, runs the checked-in `0:/POS5.ks`, presses the exact `Execute this node` GUI button as soon as it is offered, executes the finite deorbit burn, coasts to ignition, and continues through powered descent, terminal alignment, and translation. The report records source hashes, loaded and virtualized files, phases, opcodes, physics ticks, final state, resource inventory, safety violations, and the mission's own completion reason.

The craft file in this repository contains 5,560 LiquidFuel units (27.8 t) and 1,320 Oxidizer units (6.6 t). Stock LV-N parts declare LiquidFuel alone as their propellant. The Minmus baseline uses 1,054.684632 LiquidFuel units and 309.057706 Oxidizer units from the local KSP Minmus quicksave, plus the 47.364460 t Minmus vehicle mass recorded in `flight_59`; the remaining mass is held as non-NERV-fuel mass. Those readings come from separate saved flight records, so this is a repeatable offline starting condition rather than an exact same-tick replay. The independent physics model burns only LiquidFuel and keeps Oxidizer in the vessel mass.

Simulator success is still only a coarse pre-KSP result. Wheel suspension, bounce, and wheel friction are not modeled, and KSP remains authoritative for the final touchdown behavior.

## Coordinate-system contract

KSP and kOS raw coordinates are physically left-handed. POS does not use one undifferentiated coordinate frame, so the simulator must not globally negate cross products:

- `cross()` returns the same numeric components as kOS `VCRS`. The official example `VCRS(V(1,2,3),V(2,3,4))` therefore produces `V(-1,2,-1)` here too.
- `SHIP:RAW`, body angular velocity, facing vectors, and `ADDONS:FAR:AEROFORCEAT` results remain KSP raw values until explicitly projected.
- FAR forces are projected onto the vessel basis `(VCRS(top,forward), top, forward)` in the calibration script. The desktop model expands those local components into its own current vessel basis; it never treats raw XYZ as inertial XYZ.
- PDI uses the body-centred basis built by `pdi_frame()`. Its `pdi_to_inertial()` and `pdi_to_raw()` functions are the authoritative live boundary.
- Historical raw XYZ columns are not directly compared with desktop XYZ. Older traces are reconstructed from latitude, longitude, local up/east, surface speed, and vertical speed, and the report labels that seed as approximate.

The tests pin both the documented `VCRS` sign and the raw/local projection round trip.

## KSP/FAR calibration

Copy the repository `Script` tree into the KSP kOS archive as usual. Put the Poseidon in a safe Kerbin flight or orbit with at least 25 m terrain clearance, zero throttle, and enough time for gear and airbrake animations, then run:

```ks
runpath("0:/Tests/POS_Calibrate.ks").
```

The script sets `CONFIG:IPU` to 2,000 and writes:

```text
0:/POS_calibration/far.csv
```

The FAR-only sweep deliberately stops before changing gear near terrain; rerun safely in flight or orbit for the file. It uses no cheats, vessel repositioning, time warp, or propulsion operations. It restores the starting gear/brake state after a successful sweep. `far.csv` records the sampled craft and body alongside every force point, so it is self-identifying without a separate craft export.

The FAR grid contains four physical configurations (`clean`, `airbrake`, `gear`, and `landing`), 14 altitudes spanning the current atmosphere, 15 speeds from 0 through 3,500 m/s, dense AoA samples every 2° from −10° through +40°, sparse samples from −180° through +180°, and relative-wind bank from 0° through 180° in 15° increments. That is 458,640 force queries, with explicit yields and progress output, so it is intentionally a long controlled run. Forces are stored as local right/top/forward kN components.

The calibrator checks that the FAR bridge exposes `AEROFORCEAT` before beginning. The relative-wind bank rotates only the synthetic force-query vector around the vessel-forward axis; it does not roll the vessel or issue a flight-control command. A FAR bridge without `AEROFORCEAT` skips the grid with a clear terminal message rather than aborting.

After the run, copy the entire `POS_calibration` directory beside the repository scripts at `Script/POS_calibration/`. That directory is ignored by Git. Matching-body FAR data are then selected automatically. An absent, incomplete, malformed, or wrong-body FAR file falls back to `AnalyticAero` and remains visibly labeled in the report.

## Historical fixtures

`tests/fixtures/flights/manifest.json` describes expected evidence rather than pretending every trace is a success:

- `entry_full` is the supplied successful full entry. It contains 1,019 flight samples, crosses re-entry, terminal-area energy management, and landing, and ends stable and landed.
- `flight_28` and `flight_29` are the linked ascent engine-out/ATR and short re-entry pieces.
- `flight_45`, `48`, `50`, `51`, `54`, `56`, and `59` are different failed Minmus PDI attempts.
- Flight 59 can seed a planar approximation of the actual PDI solver. It currently reproduces a bounded 80-iteration limit under the 2,000-IPU scheduler; this is failure characterization, not a passing landing.

Future schema-7 successful ascent, vacuum landing, and entry logs should be added without converting the old fixtures. They will allow command age, accepted-command health, terrain protection, and final error to be compared directly.

## Architecture

- `kos_runtime.py`: strict pure-function parser/interpreter and approximate opcode scheduler.
- `kos_script_runtime.py`, `pos5_host.py`: hosted POS5 source execution and its modeled kOS/KSP surface.
- `kos_gui.py`, `gui_tester.py`: kOS widget-tree model and the interactive,
  source-driven POS GUI workbench.
- `math3d.py`: kOS-compatible numeric vector operations and explicit basis projection.
- `physics.py`: deterministic translation, attitude, propulsion, atmosphere-relative velocity, and terrain contact.
- `aero.py`: analytic fallback and calibrated FAR table.
- `engines.py`: calibrated pressure/thrust/Isp table.
- `bodies.py`, `terrain.py`, `craft.py`: environment and Poseidon model inputs.
- `logs.py`: version-tolerant trace validation and approximate old-log seeds.
- `scenarios.py`: real-PDI/independent-physics scenarios and log reproductions.
- `source_audit.py`: fast whole-tree KerboScript checks.

## Data needed next

To make the next fidelity jump, collect:

1. One complete `POS_Calibrate.ks` export from the current Poseidon/FAR install.
2. A successful schema-7 vacuum landing on Minmus or Mun, from planning through pitch-over.
3. A successful schema-7 ascent and a schema-7 full entry/runway landing.
4. For RAPIER realism, controlled flight samples at several speeds, altitudes, and both modes containing command throttle, actual/available thrust, flameout/intake state, mass flow, and mode-switch/spool timing. The pressure-only kOS engine suffixes cannot synthesize jet velocity dependence.

Those measurements are the dividing line between the current coarse simulator and a trustworthy ascent/entry calibration. Passing the present suite means the tested contracts and simplified physics pass; KSP remains the final integration environment.


### TEAM route energy budget

`terminal_route.ks` uses the final-approach capture altitude/speed as its energy
anchor. Before final, it adds remaining circuit distance times a clean-glide
energy-loss coefficient, plus a bank-induced turn allowance over the waypoint
headings. It no longer extends the 15-degree final profile around the circuit.
On final the geometric profile remains the capture constraint; this is a coarse
work budget, not a FAR trajectory integration or a guarantee of turn feasibility.

The loss coefficient starts at 0.22 m of energy height per horizontal metre and
learns slowly from clean, unpowered, nearly straight glides. Gear, airbrakes,
thrust, high AoA, high speed and recent brake release inhibit learning. The
six-second margin forecast and route uncertainty reserve affect brake/AoA
energy dumping; normal engine assist still responds to the nominal deficit or
speed floor. Phase changes rebuild the budget before issuing brake commands.
Schema 20 records the capture energy, circuit drag/turn work, uncertainty,
learned coefficient, margin rate and predicted brake margin. Transition events
record brake reasons and energy-versus-speed engine assistance. Logger sampling
levels are unchanged.

Run the source-math and hosted route-update checks with:

```sh
python3 -m unittest discover -s tests -p 'test_terminal_energy.py'
python3 -m tools.pos_sim.terminal_energy_replay /path/to/flight_252 /path/to/flight_253
```

The replay writes local CSV/JSON evidence under `tools/pos_sim/results/`. It
holds vessel states and phases to the recorded flight and executes the current
route update; it cannot predict the changed trajectory, fuel saving or landing
outcome. Flights recorded before the current approach-speed settings also have
different final-speed brake thresholds; do not attribute every replay brake
change to the route budget. Validate actual energy retention and final capture
in KSP/FAR.
