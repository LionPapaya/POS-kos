# AED design: Abort to Energy-managed Diversion

Design only. No AED production guidance is implemented by this document.

## Dispatch contract

- `nerv_assist`, before closed-cycle commitment: any NERV failure with at least one physically usable RAPIER -> AED. 2RO/3RO -> AED even with both NERVs healthy. 1RO with no NERV failure -> bounded ATO attempt.
- `closed_cycle_climb`: 1NO or 2NO -> AED when there are usable RAPIERs. 1RO/no NERV loss -> ATO candidate. 2RO/no NERV loss -> RAPIER-assisted ATO only with confirmed balanced engine geometry and adequate capability. Late 2RO/3RO/4RO with healthy NERVs can alternatively shut all surviving RAPIERs down and enter NERV-only ATO if live energy, thrust, fuel and time feasibility passes. Early cases and rejected NERV-only ATO -> AED with usable RAPIERs, otherwise contingency.
- NERV-only ATO pitch-up is envelope constrained and allowed only after actual atmospheric/energy/thrust/time checks; a loss count or phase name alone does not authorize a hard pitch-up.
- NERV failure takes precedence over RAPIER-only ATO eligibility. Combined failures are explicit scenarios, not whichever check happened first.
- At zero usable RAPIERs, use the existing contingency machinery / dedicated late-ascent emergency return as appropriate. Failure counts alone do not prove delivered thrust: ignition, flameout, fuel, commanded state and usable thrust need a consistent engine-health contract.
- Record whether closed cycle was actually committed, rather than infer only from step text. Sticky failed engine IDs must survive intentional shutdown and recovery handoffs.

## Source facts constraining the design

- `craft_Poseidon_SSTO.ks` ascent config starts NERV activation at 20 km, permits closed cycle at 23 km, targets about 1500 m/s during high-altitude climb, and shuts RAPIERs off at 57 km apoapsis.
- `lib_navigation.ks:define_TEAM_interface` fixes the normal interface at runway elevation +25 km. That interface is above many NERV-assist failures. `entry_guid.ks:sim_with_bank` exits as soon as simulated altitude is below its target, so its normal target can produce no meaningful bridge for those states.
- `entry_guid.ks:entry_possible_square` samples 0/45/90-degree bank using the fixed 25 km altitude and EGAOA profile. This is not an AED powered-flight feasibility test.
- `lib_aerosim.ks:simulate_trajectory*` integrates gravity plus aerodynamic acceleration only. It does not account for RAPIER thrust, fuel consumption or mode transitions.
- `craft_Poseidon_SSTO.ks:EGAOA` is an altitude-based normal entry profile; it is not a powered 20-23 km ascent recovery energy schedule.
- `TerminalRoute/EnergyPlan` clean-loss learning is capped at 350 m/s. Its .22 default loss and terminal planning-turn assumptions cannot be extrapolated to 1500 m/s flight.
- `Poseidon_SSTO_Reentry.ks` initialization clears stored interfaces and entry trajectories; normal entry initialization disables NERVs and enables RAPIERs. Merely RUNPATH-ing normal recovery can overwrite an AED propulsion policy/interface. A deliberate handoff contract is needed.
- Root source review confirms `force_tgt` abort context passed by RTLS/ATR has no actual preserve_propulsion/allow_go_around consumer in Reentry/gui setup. `setup_reentry_script` resets expected-engine flags and estimates NERV presence from maxThrust>110; TEAM handoff calls `reset_sys`. Explicit parsing and restoration of survivor-aware engine policy, reserve and throttle ownership is required across setup/reset/handoff.
- Existing `contingency_select_entry` finds forward-ish targets using a conservative energy budget, but is explicitly a coarse powered approximation, not a solved high-speed runway trajectory. Its 10 km/20 km runway entry geometry should not be copied as proof of reachability.

## Proposed states

`secure -> select_runway -> energy_transit -> capture -> TEAM -> landing -> verify`

Optional substates of energy_transit: `ascending_coast`, `descending_capture`, `energy_dissipation`, `powered_extension`. These identify control intent while keeping one continuous controller and hysteretic transitions.

1. **secure**: warp zero; relinquish nominal ascent command ownership; preserve live AoA/bank initially; unload unsafe climbing/turn commands at configured rates; gear and airbrakes clean unless protection requires otherwise; stop dumping. Latch failure IDs and fuel reserves. Healthy NERVs may be stopped to eliminate unnecessary asymmetric thrust. Use healthy RAPIERs with a capped propulsion policy. No universal throttle cut or hard turn: protect terrain clearance first and avoid compounding a control upset.
2. **select_runway**: evaluate both runway directions using an upstream capture point and capture-state envelope, not touchdown coordinates alone. Prefer ahead candidates after feasibility screening. Cache candidate evidence and use a deadline so selection cannot consume the recovery margin. Do not call the full expensive entry solver for every runway every update.
3. **energy_transit**: guide toward the capture point with an AED-specific AoA/bank controller. Let an ascending vehicle reach a controlled apex when appropriate; do not instantly demand a downward terminal profile. Preserve useful lift/range while high and thin, then modulate drag and route length as atmosphere supplies control authority. Low energy uses bounded healthy-engine assistance or a closer runway; excess energy uses zero throttle and controlled drag/path extension. Terrain/upset protection remains above AED in command priority.
4. **capture**: approach a committed TEAM entry state with descending flight, manageable speed, route geometry and adequate terminal energy. Blend AoA/bank/throttle commands. Do not hand off solely on being below 25 km.
5. **TEAM/landing**: reuse terminal_route with persistent failed-ID masks, propulsion restrictions, fuel reserve and explicit go-around capability. Disable automatic mass dumping if it would violate reserve. A runway target can change only before approach commitment and with enough margin to rebuild the route.
6. **verify**: use actual stopped landed contact; carry structured recovery_result back to the ascent executive. Surface contact alone does not prove vehicle integrity.

## Capture interface and reachability

- Give AED a configurable capture altitude below its starting recovery altitude, with a terrain floor and runway elevation included. Candidates at different capture heights may be evaluated in a small finite set. Do not change global TEAMAltitude to make one abort work.
- A sensible first integration target is TEAM entry at a conservative subsonic/high-subsonic speed around 300-350 m/s and a runway-relative altitude selected from validated corridors. These are starting validation targets, not established flight limits. The actual corridor must be tested against terminal_route's intake capability. An arbitrary 10 km/350 m/s gate is not sufficient evidence.
- Route capture point sits upstream and, if necessary, laterally off the runway so TEAM has distance to align and dissipate remaining energy. Use terminal route geometry to determine necessary entry room rather than a fixed distance for all speeds/heights.
- Ahead preference uses track-to-entry bearing and required turn, not runway-heading equality. A runway aligned opposite the flight track may still have a useful reciprocal direction. Feasible behind targets can be used only if the complete turn and entry are affordable; no speculative high-speed RTLS.
- Energy height for assessment: H = runway-relative altitude + (V^2 - V_capture^2)/(2g). Required work includes measured/predicted aerodynamic loss over route, climb/turn cost, capture reserve and uncertainty. At 1500 m/s the kinetic term is roughly 115 km of height at 9.8 m/s^2: distance to a runway alone cannot characterize overshoot risk.
- Screen both shortage AND excess: minimum required energy plus reserve, and enough remaining path/drag authority to arrive no faster/higher than the capture envelope. Current contingency energy gating addresses shortage but not enough of excess/overshoot.
- Use an AED-specific predictor profile, parameterized by live altitude, speed, flight-path angle, density/dynamic pressure and propulsion policy. Start with clean unpowered trajectory families so normal gravity/aero integrators can be reused without pretending thrust is modeled. Powered extension must have a separately bounded fuel/time/dv budget and continuous live reassessment; if credited in a trajectory, extend the predictor explicitly with engine/fuel physics. Never feed powered live guidance into an unpowered predictor and label its runway decision certified.
- Use current measured drag/energy-loss rate plus bounded FAR sampling. Do not learn high-speed loss from airbrake transients then apply it to clean glide. Separate low-drag reachability and drag-limited dissipation envelopes.
- Prediction validity requires descending crossing of the selected interface, bounded iterations/time, valid aerodynamic authority, and enough control-update cadence. Predictor nonconvergence is a degraded decision with a fallback, never a reason to freeze flight controls.

## Energy/path management

- AoA is scheduled for safe lift and energy loss, constrained by envelope limits and rate limits. Excess energy alone cannot justify a maximum AoA demand in thin air or a large pull-up at high pressure.
- Bank sign controls cross-track capture; bank magnitude balances turn demand, lift loss and dissipated energy. Avoid treating bank as an independent range knob: aggressive banking changes both footprint and vertical support.
- Ahead/long runway target: conserve energy with low/moderate AoA and modest bank; do not brake early merely because speed is high.
- Ahead/short runway target: if drag and route extension cannot produce safe capture, reject it and select farther ahead. Wide bank reversals/S-turns or a bounded dogleg are possible only with sufficient clearance and validated structural/control authority. Tight 2500 m TEAM holding turns do not belong at 1500 m/s.
- Low energy: remove drag first, then request bounded thrust. Healthy RAPIERs stay airbreathing only while actual intake/thrust supports it; otherwise closed cycle requires oxidizer and reserve. Include mode transition cooldown and prevent repetitive AIR/CLOSED oscillation.
- Fuel dumping is deferred until runway recovery is feasible, terminal mass reduction is useful, and reserves remain sufficient. Propulsion assistance and brake commands are mutually exclusive except an explicit protection override.
- The 0.2 single-NERV limit supplied by the user is a provisional throttle cap requiring KSP/FAR verification; AED can preferentially turn a lone NERV off and use RAPIERs. A common global throttle cannot independently implement different NERV and RAPIER throttle limits without per-engine limiting/selection.

## Handoff and fallbacks

- Gate on route-relative distance/position, capture altitude band, speed band, nonexcessive descent, heading/cross-track, safe predicted terminal margin, stable attitude and sufficient turn space. Persist the gate for a configured stable interval; blend commands from current values.
- Add an explicit recovery context/initial-phase parameter instead of normal reentry resetting AED to its original 25 km interface and propulsion defaults. This context must preserve abort mode, phase, engine masks, reserves, selected runway, capture interface, previous commands and outcome callback.
- Loss of target energy or new engine failures -> single reassessment with target hysteresis. Lock runway during committed final. A target can be rejected with a reason, avoiding repeated selection of the same impossible runway.
- No runway feasible -> existing contingency entry_coast followed by emergency glide/site_search, preserving surviving propulsion restrictions. Terrain threat takes immediate priority over runway search. Exhausted control authority -> explicit pilot handoff.
- If trajectory is already ballistic above the atmosphere, use the late-ascent emergency return executive with AED runway capture as the atmospheric endpoint; avoid aircraft heading turns in vacuum.

## Contingency overlap and dispatch issues

- `abort_refresh_state` currently preempts other modes at four RAPIER losses. This must be made capability/phase aware so it does not steal a validated late healthy-NERV ATO. Failed IDs remain sticky, but mode selection must not be a blanket count threshold.
- NERV failure retains priority over RAPIER-loss ATO eligibility, including combined 4RO+NO. However AED's powered-runway procedure is feasible only with a usable RAPIER. At 4RO+NO, select an explicit no-RAPIER emergency return/contingency branch; do not force a nominal AED powered plan merely to preserve priority wording.
- Reuse contingency corridor sampling, emergency site ranking, glide/final/ditch and actual outcome checks as common lower-speed recovery services. Share fuel reserve/engine health helpers once they respect survivor asymmetry limits.
- Do not present existing contingency `powered_entry` as the planned AED predictor. It applies a coarse glide-ratio/energy-height screen, a 15-degree AoA/15-degree bank law and a fixed upstream 10 km height target; it does not solve high-speed drag, terminal excess-energy disposal, RAPIER mode/fuel or a complete route capture.
- Make the recovery executive own phase and commands. `AED -> contingency entry_coast/site_search`, `ATO -> AED`, and late emergency-return -> AED/terminal are explicit transfers with reasons; no parallel executives issue commands on the same loop tick.
- Transfer original source phase, failure IDs/counts, physical surviving-engine map, reserve, provisional lone-NERV cap, fuel dump state, committed runway state and result. Deliberate engine shutdown does not become a failure or erase a real failure.
- Preserve accepted command arbitration: terrain/upset protection above flight mode, mode propulsion policy above terminal energy request, a single final throttle limit owner. General `reset_sys` calls must not reactivate failed/blocked engines or release the safety cap.
- All-RAPIER contingency currently offers orbit insertion from healthy NERVs; this overlaps late NERV-only ATO. Prefer one shared orbital-feasibility/monitoring implementation with two named outcomes/routes rather than independently tuned laws. Current contingency eligibility requires NERVs already active on entry; preserve original activation/health state through intentional shutdowns.
- Low-speed emergency fallback should not blindly inherit current full-NERV recovery commands after one NERV has failed; the user-supplied .2 cap or shutdown policy must apply there too.

## Telemetry and validation

- Transition events: AED selected/source phase/failure IDs, runway candidates and rejection reasons, target commit/change/lock, propulsion mode changes, powered-assist start/stop, energy substate changes, predictor validity/failure/duration, TEAM handoff gates, fallback reason, final outcome.
- Samples from cached decisions: current/capture energy height, predicted remaining loss, clean/braked range envelopes, excess/deficit margins, target distance and cross-track, AoA/bank demanded and actual, dynamic pressure/Mach/flight-path angle, engine usable thrust, fuel reserves, active throttle cap, assist fuel/time budget and gate timers.
- Keep logger out of prediction. Existing flight_log_tick low/medium/high cadence should observe cached executive state; no new terrain/FAR/predictor calls in logging.
- Unit tests execute real .ks: dispatch matrix including combined failures; ahead preference only among feasible candidates; reciprocal runway geometry; ascending crossing vs already-below-interface; excessive-speed rejection; shortage/excess work budgets; command bounds and braking/thrust exclusion; propulsion reserve/mode hysteresis; stable handoff; failed IDs survive handoff; new failure escalation; search deadline/yields and explicit outcome.
- Independent full source scenarios at 2000 IPU and .02 s physics: 1NO/2NO in 20-23 km assist; 2RO/3RO with healthy NERVs; 1NO/2NO across closed-cycle envelope; near/far/off-track runway; ascending and descending cases; limited oxidizer; target becomes unreachable; loss of last RAPIER; terrain/upset override. Save traces/events locally and inspect accepted commands, first failure, phase changes, energy margins, fuel and terminal velocities.
- KSP/FAR must establish actual high-speed turn/drag authority, engine asymmetry, thermal/dynamic-pressure margins, runway intake and failed-engine landing behavior. Current independent fixtures do not reproduce aerodynamic moments, gimbal, flex or gear/wheel dynamics. Avoid production tuning around omissions.
- Run tools/test-pos audit after every .ks edit, targeted tests during development and tools/test-pos all before handoff. This design-only artifact needs no source audit by itself.

## Acronym

AED: **Abort to Energy-managed Diversion**. It communicates that runway choice and energy capture are the distinguishing behavior. Alternative shorter name: **AER — Abort to Energy-managed Runway**; AED better distinguishes the abort mode from normal atmospheric entry guidance (EG).
