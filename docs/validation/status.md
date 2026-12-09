# Validation status

What each POS flow has been checked against. Update this table in the same
change that flies, calibrates, or alters a flow.

| Status | Meaning |
| --- | --- |
| **Flown** | Completed in KSP 1.12.5 with FAR; the flight numbers are in the code or logs. |
| **Fitted** | Model parameters fitted to logged flights, but the closed-loop flow is not re-flown after the latest change. |
| **Partly flown** | Some phases flown in KSP; the rest are estimates or simulator-only. |
| **Estimate** | Hand-set or analytic numbers. Not flown and not fitted. |
| **To confirm** | No flight evidence recorded in the repository yet; set the status from your flight records. |

The local simulator executes the real `.ks` files on an identified Poseidon
model. A simulator pass shows the script runs and branches correctly. It is
not evidence of KSP/FAR flight parity and never upgrades a status here.

## Kerbin

| Flow | Status | Evidence / open items |
| --- | --- | --- |
| Takeoff roll, V1 and rotation | Fitted | Shared roll fit from flights 369/373/374/375/433/434, checked on 376/380/381/435. Runway factors: KSC/09 504/537, Area-15/31 381, Dununda/21 437/439/441 (`craft_Poseidon_SSTO.ks`). Fit valid for 72–3956 m field altitude and 38.2–72.3 t. |
| Atmospheric climb, mode switch, circularization | Flown | Ascent logs behind the takeoff and climb fits (e.g. flights 405, 504/537). |
| Runway abort (rejected takeoff) | To confirm | Stop-distance estimate shares the takeoff roll model. |
| RTLS / AED departure climb | Estimate | Climb gradient derated from flight 405. The terrain recovery envelope is marked unvalidated (`craft_Poseidon_SSTO.ks`, `recovery_delays`). |
| ATO / EDR contingency | Estimate | `contingency.ks`: initial atmospheric margins need KSP/FAR flight calibration. |
| Deorbit, entry, TEAM, flare, rollout | Flown | Entry charts and TEAM turn model calibrated against FAR; terminal route tuned on flights 407, 436, 491, 493, 495, 500. |
| Terrain protection (GPWS) | To confirm | GPWS state is logged in flight; the recovery envelope is still an estimate. |

## Other atmospheric bodies

| Flow | Status | Evidence / open items |
| --- | --- | --- |
| Laythe deorbit and wheeled landing | To confirm | Integrated in PR #17. The per-body circuit refinements (`wheeled_circuit` in `lib_body_env.ks`) need more flights. |
| Laythe survey (`POS_Laythe_Survey.ks`) | Estimate | Simulator only. Strip geometry needs checking against real terrain. |
| Duna glide and powered landing | Estimate | Profile and fuel reserve based on manual flight 556; the automated approach has not been flown in KSP. |
| Duna auto site | Estimate | Simulator only. |
| Wheel braking off Kerbin | Estimate | `brake_mu` 0.4 is an unvalidated estimate (`lib_landing_sites.ks`, `atm_powered_landing.ks`; asserted by `tools/check_pos.py`). |
| Takeoff from a non-Kerbin field | Estimate | The takeoff model reports `unvalidated_atmosphere` off Kerbin. |
| Bodies other than Kerbin, Laythe and Duna | Estimate | Generic path driven by live atmosphere data; no body-specific tuning. |

## Orbital and airless-body flight

| Flow | Status | Evidence / open items |
| --- | --- | --- |
| Orbital maneuvers (Ap/Pe/inclination/circularize/node) | To confirm | |
| RSVP interplanetary transfer | To confirm | Third-party library. |
| Same-body rendezvous | To confirm | |
| Docking | To confirm | |
| Aerobraking, single pass | To confirm | |
| Aerocapture | Estimate | Simulator only (Kerbin, Laythe, Duna, Eve). The simulator uses one aero model for prediction and flight, so its accuracy is not representative of FAR. Shallow Eve arrivals saturate the bank. No heating model. |
| Multi-pass aerobraking campaign | Estimate | Simulator only (Kerbin 500 → 100 km in 3 passes). The per-pass apoapsis drop limit is the only heating guard; the periapsis trim path has not run. |
| Undock and depart | Estimate | Simulator only for the stand-off and separation burn; the simulator cannot release a docking port, so `port:undock()` has never run. |
| Delta-v budget page | Estimate | Read-only display. Deorbit and airless landing reserves are rough estimates. |
| Vacuum powered landing (PDI) | Partly flown | Flight 59 (residual deorbit impulse → 670 m miss) and flight 63 (hover-floor reserve use) drove the current logic. |
| Vacuum ascent | To confirm | |

## Recording a new result

1. Fly with `global POS_LOGGING_MODE is "medium".` (or `"high"` for control
   work) and keep the `flight.csv` and `events.csv` from `0:/POS_logs/`.
2. Note the flight number next to the constant it supports, in the code
   comment and in this table.
3. Move the row's status up only with KSP evidence; a simulator run alone keeps
   the status where it is.
