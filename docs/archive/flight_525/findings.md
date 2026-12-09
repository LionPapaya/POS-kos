# Flight 525: entry display and TAEM handoff diagnosis

Source: `C:/Users/Leon/Documents/stock_/Ships/Script/POS_logs/flight_525/`.
This is the newest flight directory present when inspected. It contains 8,606
flight samples and companion events, ending in a successful KSC runway 27
landing. Runway 09 was initially selected; the runway changed to 27 during
terminal routing. Initial logged altitude was approximately 286.7 km.

This deliverable is analysis and a proposed design. No flight code or live
game files were changed. `analyze.py` reproduces the plots and coverage from
the original CSVs; `summary.json` records source hashes and the method.

## Display evidence

`five-entry-graphs.html` overlays the measured flight on the five actual GUI
backgrounds. Each panel shows the portion flown while that page was active.
The original plotting rectangle is outlined; axes extend where necessary to
reveal points that the GUI would hide. Blue is inside the active rectangle;
red is outside it. The shaded historical reference comes from the existing
background image. It is not this flight's prediction or a safety envelope.

| Page | Display time | Off-scale time | Principal cause |
| --- | ---: | ---: | --- |
| 1 | 154 s | 122 s | Energy height starts at 321 km; page ends at 290 km |
| 2 | 138 s | 56 s | Range falls below 450 km before page changes |
| 3 | 167 s | 44 s | Range falls below 150 km before page changes |
| 4 | 48 s | 30 s | Range falls below 50 km before page changes |
| 5 | 8 s | 0 s | Vehicle remains within bounds, close to bottom axis |

Approximately 251 of 515 seconds (49%) are off-scale. These are duration
estimates from sampled telemetry, not an observation of every GUI refresh.
Range uses a 600 km Kerbin radius and the rounded entry-interface target
coordinates logged in `entry_target`. Control, display and logging occur at
different instants, producing small boundary/timing differences. Page 1 has
about 0.4 seconds of boundary overlap at its lower energy edge.

Causes in source: page selection uses energy alone in
`Poseidon_SSTO_Reentry.ks:359`; page bounds come from
`entry_nominal_profile.ks`; `return_render_entry` hides the marker outside
either bound (`return_gui.ks:246`). The prediction sampler likewise discards
off-page points (`gui.ks:691`). The entry renderer currently shows a predicted
path and the current vehicle, not a recorded trail of the flown trajectory.
Late in this entry the prediction also reports `short_path`; autoscaling
cannot manufacture a missing prediction.

Recommended display design:

1. Retain the five energy phases, but adapt the range bounds to include the
   vehicle and valid prediction. Expand page 1's energy ceiling for the actual
   arrival; handle arrivals outside all presets with an auto-fit overview.
2. Include a bounded, decimated flown trail with a distinct style from
   prediction dots. Retain it across entry-page changes. Label the endpoint
   as the TAEM interface, rather than implying range to runway threshold.
3. Give bounds padding, expand immediately near an edge, and delay shrinking
   until a stable interval or page transition. Avoid rescaling every tick.
4. Draw axes and the historical reference using the same live transformation.
   The current PNGs contain baked-in axes; moving only the marker or changing
   numeric labels would misrepresent the reference. Use a neutral plot with
   dynamic labels/reference markers, or generate consistent replacement assets.
5. Keep the existing 2 Hz UI limit and fixed widget pools. Show an explicit
   prediction-unavailable/held status when there is no fresh path. Never pin an
   off-scale vehicle to the edge without an explicit off-scale indicator.

## Upset evidence

Times below are seconds after `team_handoff` at UT 35736.0543. The vehicle was
at 21.86 km altitude and 1,499.9 m/s, descending at 70.0 m/s. The handoff
reason was `passed_gate`.

| Event | Relative time | Evidence |
| --- | ---: | --- |
| First pitch discontinuity | +0.50 s | Command changes from -0.46 to -21.04 degrees between adjacent samples |
| First upset starts | +4.46 s | AoA approximately 53.8 degrees; aircraft pitch approximately -60 degrees |
| First recovery releases | +22.22 s | Adjacent command samples change from +34.31 to -13.46 degrees |
| Second upset starts | +26.92 s | Approximately 4.7 seconds after release |
| Second recovery releases | +50.12 s | Command changes from +33.13 to -17.92 degrees |
| Third upset starts | +54.68 s | Approximately 4.6 seconds after release |
| Third recovery releases | +77.38 s | Command changes from +34.37 to -18.43 degrees |

The steering mode stays `aoa` throughout these upsets. The later switch to
`aerostr` happens well afterward, during final approach. A steering-mode
change is therefore not the initiating event supported by this log.

The terminal controller is already in its high-energy final branch. Its
vertical-speed PID produces a pitch baseline around -23.4 degrees initially,
then reaches its -30 degree lower limit during recovery. Terminal routing
passes that baseline directly to `dap["aoa"]["base_pitch"]`
(`terminal_route.ks:2998`). The DAP slews AoA and bank, but not this baseline
(`control.ks:908`). `aoa_bank_management` then adds the bank-projected AoA to
the absolute baseline (`lib_aerostr.ks:331`). Consequently, smooth AoA and bank
do not guarantee a smooth final steering command. Zero also means "use
prograde" in the DAP; crossing through exactly zero can change baseline
semantics abruptly.

On recovery release, `control.ks:1002` restores the normal steering lock
immediately. Normal guidance and its smooth targets have continued evolving
while recovery owned the final command. There is no reseeding from the
actually applied recovery command. The recovery log explicitly says
`entry=False` and `stable_time=0`: TEAM is excluded from the entry-recovery
phase list (`control.ks:768`), so it uses the generic 30-degree nose-up exit
condition rather than a stable aerodynamic release test. These code paths
and measured command jumps strongly support the repeated-handoff diagnosis;
the logs alone cannot reproduce FAR's aerodynamic moments.

Recommended control design:

1. Define absolute pitch and prograde-relative bias explicitly, with a mode or
   validity flag. Keep zero as a legitimate command. Audit the high-energy PID
   branch so an absolute pitch is not treated as an incremental correction.
2. Add a shared normal-guidance command stage after baseline/AoA/bank
   composition. Limit the final attitude change using the previous applied
   command and real control elapsed time, with wrap-safe heading handling.
   Also constrain effective incidence relative to the velocity vector,
   including a deliberate negative-incidence bound. Merely limiting the
   numeric positive AoA target misses a large negative baseline excursion.
3. Use the same stage at entry-to-TAEM transfer and recovery-to-guidance
   transfer. Seed from the active command, synchronize AoA/bank state, and
   gradually capture the live guidance demand. A limit based on elapsed time
   from an old initial command is not a per-update slew guarantee when the
   demand moves or recovery interrupts ownership.
4. While protection owns steering, track the applied output in the terminal
   PID or freeze/back-calculate its integral. Restart its derivative history
   on release. Saturation at -30 is logged; integral windup is a risk to test,
   not something proven by the existing telemetry.
5. Release TAEM upset recovery on sustained safe AoA, AoA rate and bank,
   adequate speed and terrain clearance, with a controlled guidance capture.
   Do not require a 30-degree climb during a high-energy descent. Recovery
   and urgent terrain escape must retain their own immediate protection
   authority rather than being slowed by a normal-guidance limiter.

Validation for implementation: execute the real KerboScript command-composition
and handoff functions through the project simulator, including moving demands,
zero crossings, irregular update times, heading wrap, and recovery interruptions.
Replay flight 525 to check display coverage and every commanded handoff. Then
run an in-game high-energy arrival to verify FAR behavior and the successful
landing sequence. Add raw/composed/applied commands, baseline mode, limiter
activity, control owner, capture state, recovery release reason and PID tracking
state to appropriate logger samples/events, preserving its performance tiers.

The live terminal-route, AoA composition, craft configuration and return-GUI
sources match this checkout. Live control/reentry differences found during
inspection concern a ground rendezvous hold and default target selection,
respectively; the implicated handoff paths match. This is a comparison with
files currently installed, not proof of the exact code cached by RUNONCEPATH
during the flight. No KSP execution or behavioral validation was performed.

No roll-archive import was performed: the historical `pos-roll-archive` skill
is unavailable in the local skill directories inspected. Source CSVs remain
untouched in the live log directory; this report does not claim an archive
calibration record was created.
