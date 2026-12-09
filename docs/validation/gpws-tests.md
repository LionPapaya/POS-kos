# GPWS_tests: terrain avoidance and departure routing

This branch addresses the flight 380 departure accident: ascent alignment began
about 6 seconds after liftoff at 34 m radar altitude; a roughly 48-degree bank
removed the climb. GPWS activated at 230 m/s, -11 m/s vertical speed, and 47 degrees
of bank. Roll-out and descent arrest took approximately 3 and 4 seconds. The heavy
aircraft could not attain the requested 20-degree AoA. Changing the requested AoA
or delaying every departure turn is not the intended solution.

## Flight behavior

- Before engine spool/brake release, sample candidate departure corridors from
  an early estimated liftoff position. Search runway-relative offsets of 0,
  +/-5, +/-15, +/-30, +/-60 and +/-90 degrees, plus the bounded orbital course.
  Each candidate turns toward its departure course and then toward the orbital
  course after 6 km. Check 18 km, retain 1 km waypoints, and select the clear
  candidate with the smallest orbital-course penalty. Hold takeoff if none of
  these candidates passes, or if runway/takeoff geometry is unavailable.
- Keep the existing 30 m transition into early alignment. Seed its AoA smoother
  from the measured takeoff AoA. Limit the final normal alignment pitch command
  to 30 degrees nose up, including the AoA steering output, and use configured
  AoA rather than feeding measured AoA back into bank compensation. Reduce bank
  continuously when climb weakens and restore full power when climb needs it. Resume
  normal acceleration as soon as the checked dogleg and alignment permit it;
  remaining straight verification waypoints do not impose a speed hold.
- Keep the short 2/4/7-second GPWS probes, and add curved terrain corridors with
  a nominal 35-second range, at least 15 km and at most 45 km. Probe the centre
  and both corridor edges every 250 m. Width starts at 60 m and grows with range.
- Model acceleration, initial-bank roll-out and a 7-second sensing/response
  delay. Limit predicted turn authority to 15 degrees of bank. Credit only
  measured climb, capped at 10 m/s, and reserve sink while turning. Requested
  20-degree AoA does not imply achieved climb authority.
- Check small left/right changes first, then larger offsets up to 60 degrees.
  A candidate must clear the sampled corridor by an additional 50 m before it
  can authorize a turn. Command at most 25 degrees of escape bank. Interleave
  straight-ahead scans with candidate checks, publish results individually,
  recheck the selected side, and reject results older than 4 seconds or from a
  significantly different track. Use the existing wings-level pull-up when no
  current lateral candidate passes. A clear lateral exit can release in level
  flight after the stability dwell.

During ascent alignment, upset pull-up recovery also limits pitch to 30 degrees
and releases only after 2 continuous seconds of forward flight: at least 110 m/s,
0–35 degrees pitch, at most 30 degrees bank, safe AoA and low AoA rate. The initial
zero-AoA unloading stage is unchanged. GPWS terrain escape retains full pull-up
authority; the alignment pitch cap must not suppress terrain avoidance.
Heading guidance, waypoint tracking and the speed-build handoff are unchanged.

All tuning is in `AVES["Ascent"]` and `AVES["Envelope"]["Terrain"]["Navigation"]`.
The shared path math is in `terrain_navigation.ks`. The departure climb envelope uses flight 405 as evidence: established manual
climb was about 28–35% near 69 t with pitch reaching 33 degrees. The planner
uses a derated 20% established gradient with a 30-degree alignment command cap.
It retains the original 2.5% initial gradient for the first 1 km after the
predicted path origin, then ramps to 20% over the next 2 km. Both gradients are
reduced above the reference mass. This is an evidence-based tuning assumption,
not a calibrated FAR performance guarantee for every speed, bank or payload. Preflight logs label its model as
unvalidated. A finite candidate search can hold a departure even if some other
route exists. Discrete probes can miss terrain between samples; KSP terrain
queries also do not represent buildings or other vessels.

## Telemetry

Schema 28 retains the schema 27 fields and adds `alignment_pitch_limit` alongside
the actual pitch and final steering command, so a flight can distinguish the
configured limit from tracking overshoot or GPWS override. Schema 27 appended long-range margin, time to conflict, threat position/height,
scan age/range, escape mode/course/offset/margin/validity, departure route
progress, and alignment commands. Low mode records plan/waypoint and escape
state events; medium/high retain their existing sample cadence. Planning and
trajectory calculations never call the production flight logger. Model
parameters and preflight waypoint coordinates are recorded separately for later
comparison with a KSP flight.

## Offline evidence and KSP validation

Run `tools/test-pos audit`, then
`python3 -m unittest discover -s tests -p 'test_terrain_navigation.py'`, and
`tools/test-pos all`. The offline framework and older tests are locally ignored
in this repository; the new regression file is included explicitly.

The regressions execute real `.ks` functions in the normal interpreters at
2,000 IPU / 0.02 s. They cover a 5 km mountain wall beyond seven seconds, a clear
small left escape with the right side blocked, an unavoidable near wall,
corridor-edge obstacles, ocean clearance, a mass penalty, waypoint advancement,
climb-preserving turn commands, stale escapes, recovery release, and logger
contracts. A coupled source-loop scenario integrates roll and Cartesian motion
independently with **no positive climb authority** and requires lateral
avoidance to pass. It is a coarse horizontal-avoidance test, not a FAR flight
reconstruction or evidence that the exact flight 380 is now recoverable.

Local evidence is written under `tools/pos_sim/results/` and must not be
committed. In the wall scenario, GPWS detected the threat at about 0.96 s,
selected a -5-degree escape at 2.06 s, and cleared the wall without positive
climb. Inspect `gpws_wall_trace.csv`, `gpws_wall_events.csv` and
`gpws_wall_report.json`. Full-suite and Minmus POS5 evidence use the `gpws_`
prefix in that directory.

The local source-fingerprint suite already expects functions absent from the
unchanged main-branch logger (26 errors and one failed assertion when tested
against that logger). Report that separately; do not hide it by weakening its
assertions or claiming the complete suite is green.

For the first KSP/FAR check, use Area-15 runway 31 with the flight 380 mass and
payload. Verify the selected departure route before/through takeoff, pitch and
climb continuity during the early turn, scan duration/age, actual versus
commanded bank/pitch, clearance through the detour, and the final release back
to nominal ascent. Repeat with left/right terrain constraints and no clear
candidate. Validate heavy-aircraft lift and roll authority in KSP; aerodynamic
moments, control surfaces and other omitted dynamics cannot be certified by
these offline tests.

## Manual recording and rejected-route diagnostics

On the main POS screen, select **Manual Flight Logging** from the program menu.
Recording starts in **OFF**; select **CSS** in the DAP menu for the existing
assisted controls. AUTO is unavailable in this recording mode. Engines, brakes,
gear and throttle remain pilot operated. OFF records without running DAP control
updates; CSS retains its normal envelope/terrain protection. No departure route
approval is required. Select **Stop manual recording** or another program to end
the recording. Files use the normal `/POS_logs/flight_N/` directory and
`program=manual`. None/low logging is temporarily raised to medium (one sample
per second); an existing high setting is retained. The previous logging setting
is restored on exit.

Departure checks now return diagnostic summaries to the caller for every tested
candidate, including rejected ones. `departure_candidate` events contain initial
course/offset, final course, turn distance, pass/fail, worst clearance margin,
distance to the worst sample, predicted bottom altitude, required clearance,
terrain height/position, first conflict time and the maximum climb gradient
needed across the sampled path. A `departure_best_rejected` event identifies the
closest-to-passing rejected candidate. These events are available in low,
medium and high logging modes. Route scoring, assumed climb performance and
acceptance criteria are unchanged; the path routines perform no logging or I/O.

The `departure_climb_model` event records the initial/established gradients,
transition distances, alignment pitch limit and flight 405 evidence identifier.
The model stays explicitly unvalidated until compared with automatic departures.
The delay/ramp model does not change the terrain clearance requirement, lateral
corridor width, route search, waypoint tracking or speed-build handoff. In-flight
GPWS still credits only measured climb with its existing conservative cap.

## Delayed recovery corridors (schema 39)

The forward corridor still runs to its full 15–45 km range after a projected
constant-vertical-speed impact. At each terrain station it also checks recovery
starts delayed by 0, 4, 8, 12 and 20 seconds against the centre and both edges.
The recovery includes seven seconds of response delay, bounded net upward
acceleration, and at most 10 m/s subsequent climb. Integration is absolute in
time; the descent-arrest nadir is included between stations. A candidate must
clear the complete sampled corridor by the terrain clearance plus 50 m and
complete descent arrest at least five seconds before the scan ends. An
unfinished recovery cannot authorize delay. This is a finite sampled corridor,
not proof of clearance beyond its range or between terrain probes.

Two bounded FAR queries at the start of each central scan support recovery authority.
The first sample uses at most 12 degrees AoA (never above the escape command);
the second checks the higher effective AoA of the actual level-base escape
command during descent. The weaker result is used so a favourable low-AoA
sample cannot hide a stalled escape attitude. Both use 80% of
current airspeed, and an altitude above the largest modeled recovery climb.
Signed lift projected into the relative-wind frame is divided by current mass,
derated for 25 degrees bank, reduced by gravity, multiplied by 0.5, and capped
at 2 m/s² net recovery acceleration. These are explicit conservative design
assumptions, not a calibrated FAR performance guarantee. Forward acceleration
is used for terrain reach, never to claim stronger future lift. Falling below
the sampled speed or changing source-state/configuration invalidates deferral.
No authority is inferred from commanded AoA alone.

Deferral currently requires nearly wings-level flight (at most 1 degree bank),
because delayed recoveries reuse the central horizontal corridor. Banked flight
retains the original conservative trigger; a future extension would need separate
delayed bank/roll-out footprints. Missing FAR support, non-positive sampled
recovery authority, scan age over four seconds, course change over five degrees,
brakes/gear or recovery-model configuration changes, mass changes over 1%, and configured speed/height/sink/bank
drift also retain the original protection. A later fresh scan can restore a
supported estimate. While a supported delayed recovery has margin, central
updates take priority over lateral candidate searches so normal descent does
not age its own terrain data into an unnecessary takeover. Urgent or unsupported
threats retain the existing interleaved lateral search.

A long-range conflict initially gives caution while the remaining tested safe
delay exceeds four seconds. Scan age is subtracted from that delay. Takeover
occurs when this reserve is consumed; the independent short 2/4/7-second probes
can always intervene earlier. A ridge beyond the original descent's first
impact can therefore force an early escape, while flat terrain permits a later
descent arrest. Lateral candidates remain independently conservative: they
receive no new unachieved climb credit, and an ongoing turn is preserved until
recovery can release safely.

A fresh supported corridor with at least eight seconds remaining delay, at least
100 m recovery margin, safe short probes and at most 5 m/s sink may release after
the existing 1.5-second stability dwell. The original climb-based release remains
available when the raw corridor is clear. This permits a stable shallow descent
without requiring every recovery to finish climbing.

Schema 39 appends takeover reason, authority/freshness reason, immediate-recovery
margin, remaining tested safe delay, assumed net recovery acceleration, and the
immediate-recovery limiting terrain coordinates/height. Unknown or expired safe delay is
-1. Existing raw long-range fields retain their meaning. Low mode emits changes
of decision/authority/escape state; medium/high keep their existing sample
cadence. Logging only reads cached results and never performs terrain searches,
FAR queries or recovery integration. Transition events also retain the sampled
speed/altitude and source mass/sink, and label the recovery model unvalidated.

KSP checks must compare the paired cases in the user's sketch at the same
height, speed, mass and sink rate: flat terrain versus a ridge beyond the raw
impact point. Verify earlier action for the ridge, later action with positive
clearance over flat ground, correct fallback after configuration/bank changes,
and stable CSS handback without repeated takeovers. Repeat heavy, slow and
steep-descent cases. Offline tests establish source decisions and coarse
response only; KSP/FAR establishes actual lift, delay, stall and energy margins.

Final offline recovery evidence: all 54 targeted terrain/recovery tests pass.
The independent vertical plant starts both paired cases at 650 m lowest-point
height, 230 m/s, and -20 m/s sink. The 250 m ridge starts at 14 km, beyond the
raw descent's modeled first ground impact at 12.756 km. The real controller
intervenes at 1.64 s for the ridge versus 5.24 s over flat terrain; both decisions
use fresh FAR-supported recovery margin, with minimum clearances of 265.1 m and
305.0 m respectively. These numbers describe this synthetic plant only. The
full 625-test run has one unrelated fresh-checkout packaging failure because
binding-gate development dependencies are ignored by this distribution. Final
source audit and protected-binding checks pass with the two existing missing
static RUNPATH warnings. See local `gpws_recovery_*` reports under results.

The separate Minmus POS5 run ends in the existing `vacuum_pitch_over` unbounded
UNTIL-loop failure with a `terrain_contact` report. An isolated unchanged-GPWS
baseline using the same host/calibration produces byte-for-byte identical flight
and event CSVs, the same phases, and the same failure. It is recorded separately
in `gpws_recovery_pos5_baseline.json`; this atmospheric GPWS change does not alter
that vacuum trajectory or claim to fix its landing outcome.
