# EDR — Emergency Deorbit and Return (design only)

## Selection and objective

After the intentional nominal RAPIER cutoff, any new NERV failure selects EDR. This covers apoapsis build, circularization planning/coast and the insertion burn. Maintain an explicit `rapier_cutoff_latched` rather than inferring cutoff from altitude, engine ignition or only a phase name. The event must persist through ATO and reentry handoffs. Earlier NERV failures in assist/closed cycle use the atmospheric runway-return mode; late closed-cycle RAPIER losses with both NERVs healthy can request ATO before count-based contingency. EDR abandons orbital completion as its objective.

EDR does not necessarily execute a retrograde deorbit burn: if the live trajectory already intersects the atmosphere, it manages that suborbital return and uses only justified footprint corrections. If a safe bound orbit already exists, plan a targeted finite-duration deorbit. If there is no controllable thrust to leave a safe orbit, report orbit held / deorbit unavailable and preserve the vehicle for pilot/rescue; do not treat it as imminent forced landing.

## Proposed subphases

1. `secure`: zero warp, cancel the ascent/insertion owner, remove only its owned node, stop dumping, latch failed UIDs and command histories, immediately impose the single-NERV cap, establish a controllable attitude.
2. `trajectory_assessment`: classify safe bound orbit, atmospheric-intersecting suborbit, imminent atmospheric descent or escape. Observe actual thrust/fuel and remaining time before entry; freeze the shared LF/Ox reserves once.
3. `propulsion_configuration`: with 1NO, surviving NERV limited provisionally to 20% of full engine thrust; with 2NO, NERVs off. Restart only known healthy selected RAPIERs in closed cycle if accessible LF and Ox budgets support a useful maneuver. Opposite-side two RAPIERs are accepted as controllable per user assumption. Same-side two never run together: shut at least one down; a singleton needs its own validated authority/throttle policy, otherwise shut both down. Do not silently assume singleton safety from the opposite-side-pair assumption.
4. `target_search`: use the live ballistic/entry footprint, body rotation, finite burn authority, thermal/pressure limits and terminal reserves to screen runway entry points. Prefer ahead and low crossrange when margins are comparable. No fixed Kola target; reject unsupported/unreachable targets explicitly. At low time-to-entry, bound the search and commit to the current safe corridor.
5. `deorbit_plan` (safe-orbit branch): solve a targeted finite-burn return under the capped engine configuration. Check duration, alignment time, accessible propellant and per-engine mixture consumption; select another reachable runway/pass if useful. Do not blindly use nominal node timing or full thrust. Do not wait indefinitely for an attractive runway.
6. `deorbit_burn` / `footprint_correction`: incremental monitored commands, no staging, no unbounded blocking executor. Stop on desired live entry corridor; stop/replan on loss, fuel reserve, alignment departure, angular-rate growth or absent useful trajectory response. Already-suborbital vehicles skip deorbit and may skip all powered correction.
7. `entry_coast`: burn off, hold entry attitude, monitor live footprint and deteriorating target margin.
8. `entry_guidance`: use normal-like EG only when the state fits its predictor and controls. EG bank/AoA guidance is applicable to the returning descending vehicle; retain EDR's engine restrictions and reserve policy. Revalidate against live flight drag/lift; hand off to the atmospheric return controller if still outside the normal entry solution envelope.
9. `terminal_handoff`: TEAM only after a feasible capture state is established (energy, speed, altitude, crossrange, bank, route geometry and control authority gates with hysteresis). Carry engine subset, throttle limits, no-go-around status if relevant and shared reserves.
10. `verify_outcome`: stopped ground contact, water contact (not guaranteed structural survival), pilot handoff, or safe orbital hold awaiting deorbit/rescue. Reentry completion must propagate to EDR result.

## Thrust and fuel contract

Cap the surviving NERV itself, not global throttle, so emergency RAPIER thrust remains available. kOS Engine:THRUSTLIMIT is writable in percent: the provisional 0.2 cap corresponds to `THRUSTLIMIT = 20`. Never raise a preexisting lower limiter: use the lower of its stored limiter and the recovery cap. Budget acceleration with limiter-aware AVAILABLETHRUST or POSSIBLETHRUST for inactive candidates, not untweaked MAXTHRUST. The 20% value is a user-suggested initial setting requiring KSP validation, not a proven control boundary. Angular-rate/alignment monitoring can reduce it further or turn the NERV off. Engine-limit enforcement must persist through DAP setup/update, direct maneuver execution, contingency, end/reset and handoff. Preserve limiters at pilot handoff until a deliberate pilot release; do not restore full thrust just because an abort owner exits.

Maintain per-UID states: failed; healthy available; intentionally off for symmetry; commanded on; expected to deliver thrust. Existing global `rapiers`/`nervs` booleans are insufficient for selective shutdown: otherwise a healthy engine intentionally shut for balance will be latched as failed, and rapierson() will reactivate it. Preserve failure UIDs through every handoff. Do not infer NERV health from a bulk thrust threshold. Check ignition/flameout and expected delivered thrust separately so throttled-off or fuel-starved engines are not misclassified.

Protect a single LF reserve that includes planned deorbit/correction, atmospheric recovery and terminal/go-around needs as applicable; protect Ox needed for the selected closed-cycle maneuver. Resource accounting must use the installed engines' CONSUMEDRESOURCES ratios and accessible resources, with mass conversion, not treat Ox and LF as interchangeable delta-v. No reserve ratcheting on controller transitions, no routine fuel dump during this mode. If an unavoidable return requires spending a reserve, that must be an explicit logged decision with the resulting terminal capability.

## Existing integration conflicts

- `ask_abort_modes` and `abort_refresh_state` currently force >=4RO contingency before capability decisions. A shared dispatcher must allow late healthy-NERV ATO and post-cutoff EDR; continuing losses update the active plan rather than unconditionally replacing it.
- `contingency_update` unconditionally calls rapiersoff(), then activates healthy NERVs and can request full throttle. That invalidates EDR's selected closed-cycle RAPIER maneuver and can drive an asymmetric surviving NERV too hard. Apply the common per-engine policy before every owner; use contingency as a terminal fallback, not a simultaneous executive.
- Contingency's orbit eligibility uses whether NERVs were active at the originating event; EDR must explicitly disable orbit-first recovery even if the surviving NERV is currently on. `stable_orbit_requires_deorbit_plan` is currently a manual handoff rather than automatic targeted deorbit.
- Both modes use `abort_state`. Retain a single active owner and common UIDs, cutoff latch, start time and reserve state; clear target/predictor state deliberately on transfer. Do not initialize fresh fuel reserves or erase limits when switching.
- Orbit_Main's `circ` branch lacks check_abort(), invokes blocking execute_node(), and marks orbit complete after it returns without verifying the achieved orbit. Add continuous failure observation and cancellable insertion, and verify actual orbit. This is needed to detect EDR's trigger during coast/burn.
- execute_node() directly locks throttle and stages if no thrust. Use an EDR-aware incremental executor or add explicit callback/cancel/no-stage/limiter-aware timing to the common executor. Global DAP throttle caps alone do not protect this path.
- DAP throttle locks use max(command, envelope min_throttle); terrain/upset floors can raise throttle to 1. Per-NERV thrust limiting protects the asymmetry cap; engine shutdown/phase authority still must prevent inappropriate coast burns. Contingency-specific envelope exceptions need to become capability/owner policies rather than string checks.
- Reentry currently accepts only force/Location/Runway, ignoring extra context. setup_reentry_script infers NERV state from maxThrust >110, calls reset_sys(), and resets engine mode globals. reset_sys can activate engines at low altitude and NERVs in orbit. Make recovery setup/end policy-aware and import the shared EDR context before any reset.

## Telemetry and validation

Review logger in same implementation: log EDR trigger/source/cutoff event, failed and intentionally disabled UIDs, owner transfer, selected engine subset and limiters, actual delivered thrust, desired/actual attitude and angular rates, burn/correction margins and reserves, live apoapsis/periapsis, time-to-entry, target rejection/selection, entry/TEAM gates and final outcome. Preserve logger's low/medium/high sampling model and exclude logging from all predictor calls.

Real-.ks tests: 1NO and 2NO before/after cutoff, any RO/NO combination; healthy intentionally off engines; surviving NERV cap under global throttle=1, DAP floors, direct executor, reentry/reset and contingency transfer; opposite-side pair and same-side rejection; LF-only / Ox-only / insufficient accessible propellant; safe orbit with no deorbit thrust; already-suborbital no retroburn; first/second NERV loss during coast and insertion; reachable/unreachable target; bounded search; further loss during handoff; no orbit retry after EDR commitment. Standard 2000 IPU/0.02 tick and source audit/all checks. Independent physics stays separate from onboard predictor. KSP/FAR must validate single-NERV authority, gimbal/singleton behavior, finite-burn targeting, atmospheric guidance and terminal margins because offline physics does not model those moments.

## Sources

- Script/Libraries/Poseidon_SSTO/craft_Poseidon_SSTO.ks:1 reset_sys; :198 check_abort; :365 ask_abort_modes; :398 abort_refresh_state.
- Script/Libraries/Poseidon_SSTO/contingency.ks:192 nerv power; :282 orbit executive; :470 recovery executive.
- Script/Poseidon_SSTO/Poseidon_SSTO_Orbit_Main.ks:356 closed-cycle cutoff path; :378 apoapsis build; :406 circ; :651 end/reset.
- Script/Poseidon_SSTO/Poseidon_SSTO_Reentry.ks:22 input; :88 refresh/contingency handoff; :825 end policy.
- Script/Libraries/Poseidon_SSTO/gui.ks:248 setup_reentry_script.
- Script/Libraries/Poseidon_SSTO/control.ks:133/790 throttle floors; :869 engine failure blocking; :878/922 bulk activation helpers.
- Script/Libraries/lib_orbital_nodes.ks:2198 execute_node.
- Official kOS engine suffix reference: https://ksp-kos.github.io/KOS/structures/vessels/engine.html#engine-thrustlimit ; THRUSTLIMIT Get/Set percent, AVAILABLETHRUST limiter-aware, POSSIBLETHRUST inactive candidate support.
