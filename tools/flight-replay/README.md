# Local POS Flight Replay

Run from the POS-kos root:

```sh
python3 tools/flight-replay/serve.py --open
```

Open **http://127.0.0.1:8766** in Safari or another WebGL browser. Keep the terminal running; Ctrl-C stops it. The viewer needs HTTP because Safari restricts modules and asset fetches from `file://`. All scripts, the aircraft, paint textures, and stock body color/normal maps are bundled locally. Blender is an authoring tool and is not needed to use the replay.

Choose a medium/high `flight.csv`, optionally its matching `events.csv`, then **Load replay**. **Runway demo** uses synthetic two-second samples and does not read historical flight files. Imported CSVs remain in browser memory; this tool does not upload or archive them.

## Playback and inspection

- **Engine demo** compares RAPIER air-breathing, RAPIER closed-cycle plus NERVs, NERV-only burns, and coast. In **Engines & plumes**, choose **Waterfall-inspired**, **Compact / subtle**, **Cinematic**, or **Off**. The selected style is remembered on that browser. All styles use the same recorded engine state; they change appearance only.
- Exhaust follows `throttle_actual`, `rapier_mode`, `rapiers_active`, and `nervs_active`; recorded zero total `thrust` suppresses plumes. If actual throttle is missing, commanded throttle is an explicitly labelled estimate. Missing family switches or an unknown RAPIER mode do not invent a firing engine. Numeric engine switches remain discrete during smooth playback.
- Six engine mounts (18 nozzle exits) are derived from the supplied Block 2.5 craft, stock game `.mu` thrust transforms, and bell-exit coordinates. Plumes preserve the cockpit origin and do not participate in landing contact or trajectory calculations. `prepare_engine_mounts.py` reproduces the mount asset with the standalone io_object_mu reader and numpy.
- The original WebGL volume shader takes visual cues from [StockWaterfallEffects' RAPIER configuration](https://github.com/KnightofStJohn/StockWaterfallEffects/blob/master/Engine%20Configurations/Rapier.cfg) and [NERV configuration](https://github.com/KnightofStJohn/StockWaterfallEffects/blob/master/Engine%20Configurations/Nerv.cfg): blue/violet methane/methalox RAPIER exhaust, a pale-blue NERV core and warm outer plume, layered density and shock diamonds. It is a browser approximation, not a port of Waterfall's Unity renderer. Atmospheric expansion uses supplied pressure or a stock-body altitude approximation. Family telemetry cannot resolve individual engine flameouts, gimbal motion, or propellant starvation when another family is still producing thrust.

- **1× real time** follows elapsed recorded UT (mission time for older logs). Irregular sample intervals retain their real duration. The viewer renders between samples on animation frames.
- **Smooth motion & path** uses shape-preserving interpolation for numeric values and the shortest route for heading, longitude, and bank. It avoids adding altitude extrema between samples. Discrete phases/events retain their recorded times. Turn smoothing off to compare original stepped samples.
- The main instruments show interpolated values. **Recorded sample & all variables** always shows the original preceding sample and has a search filter.
- Chase is a close flight view. Aircraft orbit supports dragging and wheel zoom. Global route uses an enlarged locator; close views keep the aircraft at physical scale.
- Gear and airbrakes animate from the logged commands, with an inferred gear-down state for landed/prelaunch samples when actual gear telemetry is absent. The four airbrake leaves come from the original mesh; gear mechanisms are reconstructed using the craft's attachment positions and stock wheel dimensions. Extension timing and linkages are estimates, not measured game animation state. Unknown states are identified in the UI.

Smoothing cannot reconstruct unlogged motion, failures or impacts. Body transitions hold the previous body's sample until the next recorded body rather than drawing a flight through the planet. Backward clocks are rejected; duplicate timestamps select the final sample at that time.

## Graphs and flight readouts

- **Graphs** (under the 3D view; toggle with the **Graphs** checkbox, drag the divider to resize) plot any numeric column of the loaded log. Choose a **Preset** (altitude, AoA/bank tracking, entry/TEAM energy, GPWS clearance, throttle, PDI, rendezvous, modes…) or type any column name in **Add variable**. The ↗ button in *Recorded sample & all variables* graphs that column. Mode columns (step, terminal phase, envelope/GPWS state…) render as coloured state lanes.
- A chart never mixes units on one axis; a variable with a different unit gets its own chart. **+ to this** sends the next variable to a specific chart. Layouts are remembered per POS program.
- Click a chart to seek, drag across it to zoom every chart to that window, double-click or **Full flight** to reset, ctrl/⌘-scroll to zoom. Scroll sideways on a trackpad, shift-scroll, or drag the bar above the charts to move a zoomed window left and right.
- **±** on a line flips its sign. POS logs every bank command (`bank_target`, `smooth_bank`, `entry_bank_command`, `aoa_roll_command`, `handback_*_bank`, …) with the opposite sign to `roll` (verified on flights 522–543), so those are drawn flipped by default (shown as “−Bank target”) and sit on top of the flown roll. `envelope_max_bank` and `entry_predictive_*` are not flipped. **Follow** keeps a window around the playhead during playback. Phases shade the background; alerts and touchdown/liftoff show as dashed markers.
- Inactive-subsystem placeholders (999999 / 1e6 clearances) are gaps, not values. Derived series include G-load, dynamic pressure in kPa, AoA/bank/VS tracking errors, entry energy vs reference (%), TWR and time-to-ground.
- **What's happening** (top of the side panel) summarises the current state in words and lists the checks that matter in that phase: AoA/bank tracking, entry energy vs reference, TEAM energy surplus/deficit and trend, approach geometry, sink rate vs target (advisory while AoA steering), GPWS margin, envelope protection, throttle lag, TWR, stopping distance vs remaining runway, vacuum descent margins and rendezvous. Each is marked good / caution / warning. Bank is compared as flown (−roll) against the rate-limited `smooth_bank` the DAP is flying, with `bank_target` shown as where it is heading; AoA likewise uses `smooth_aoa`. Below 1 kPa dynamic pressure tracking is shown but not graded. A log that clearly uses the same sign for roll and command switches the convention.
- **Key moments** lists liftoff, touchdown (sink rate, speed, attitude), wheels stopped, phase changes, engine mode switches, GPWS pull-ups, envelope protection, go-arounds and peaks (max q, max Mach, peak g, lowest terrain margin, max sink near the ground). Click to jump; `[` / `]` step between them.
- **Decision events** hides routine trace lines by default, merges repeats into one entry with a count, and shows the detail fields as labelled values. Click an event to jump.
- The strip above the timeline shows flight phases and alert ticks. Keyboard: space play/pause, ←/→ 1 s (shift 10 s).

## Surface and aircraft fidelity

The logged `runway_altitude` is the Poseidon cockpit's MSL altitude when sitting on the runway. The viewer anchors the aircraft at that cockpit reference, directly on the recorded trajectory. It lowers the flat runway plane by the cockpit-to-deployed-wheel clearance. Stable on-runway landed/prelaunch samples refine that plane using their original recorded positions and attitudes; without those samples the level deployed-gear model supplies an estimated clearance. Runway width is nominally 70 m because width is not recorded. Nearby terrain blends beneath the derived pavement. No ground-contact or airborne height correction is applied to the aircraft or its recorded path. Pavement and cockpit reference altitudes are labelled separately. Gear/suspension geometry remains an approximation, so small contact differences can remain between individual samples; off-runway collisions are not simulated.

The paint pack uses the supplied **Poseidon SSTO Block 2_5.craft**, installed KSP part meshes, stock textures, TURD paint masks, and saved Textures Unlimited RGB/surface values. UV recovery is exact where source triangles match, and uses local surface projection where tessellation differs. Unmatched surfaces use a neutral material. See `assets/replay-surfaces.json` for exact/projected coverage and source fingerprint. Lighting, reflections, metalness and roughness approximate KSP's shaders. Reference frames were checked from the local `KOS VIDS/KSP KOS RTLS abort with SSTO.mp4`.

`assets/replay-moving-parts.json` was generated with Blender from a separate reference object. The original printable OBJ is preserved. A local authoring workbench is saved under `blender/POS_Replay_Workbench.blend`; it is not used by the browser.

Game-derived assets are for this local viewer and remain under the repository's existing ignore rules. No `.ks` flight/control/logger source is changed by this viewer work.

The local planet pack includes native installed-game color maps and converted normal maps for Kerbin and all 15 other stock planets/moons. Kerbin color is 8K; the other maps retain their native resolution, up to 8K. Runtime normals are limited to 4K to control GPU memory. Orbital Kerbin clouds use the installed Spectra layer at its configured 4,600 m height; this is an illustrative layer, not recorded weather. The close runway terrain uses stock grass detail and normals. `assets/kerbin-game/registration.json` records Kerbin's coastline alignment check. Other bodies use the shared stock longitude convention; precise geographic registration is not verified against KSP for each body.

Absolute terrain elevations still use the separately cached Kittopia reference height maps; scaled-space game normal maps do not encode absolute elevation. `assets/local-body-textures.json` selects each local pack, and extraction manifests in `kerbin-game/`, `bodies-game/`, and `reference-heights/` retain provenance. Local game files were read without modification.

## Validation and authoring

```sh
node --test tools/flight-replay/test_replay.mjs
node --check tools/flight-replay/replay.js
```

To regenerate paint, use Python with numpy, scipy and Pillow and a local copy of the GPL standalone `mu.py` reader from <https://github.com/taniwha/io_object_mu>:

```sh
python3 tools/flight-replay/build_paint_assets.py --craft '/path/to/Poseidon SSTO Block 2_5.craft' --mu-reader-dir '/path/to/io_object_mu'
```

This reads the installed game and its final ModuleManager cache but does not modify them. `prepare_model.py` is the Blender-only moving-part extraction helper; its reference object is `POS_Replay_Reference`. Three.js 0.160.0, its OBJ loader, and geometry helpers are vendored with their MIT license in `vendor/`.
