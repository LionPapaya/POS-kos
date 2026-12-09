# Entry log review

Source: `/Users/leonlackas/Downloads/flight_145`

## Dataset accounting

- 267 unique `flight_*` directories (`flight_1` through `flight_267`).
- Two additional ZIP files duplicate `flight_262` and `flight_265`; they are not separate sessions.
- 97 sessions identify `program=reentry` in `flight.csv` or `events.csv`.
- 76 reentry sessions contain sampled flight rows.
- 21 reentry sessions are event-only and have an empty `flight.csv`.
- 62 sampled reentry sessions reached `step=TEAM`.

Event-only reentry sessions: `flight_2`, `flight_3`, `flight_4`, `flight_71`,
`flight_72`, `flight_105`, `flight_146`, `flight_202`, `flight_204`,
`flight_205`, `flight_206`, `flight_208`, `flight_221`, `flight_226`,
`flight_227`, `flight_243`, `flight_245`, `flight_246`, `flight_255`,
`flight_264`, `flight_267`.

## Stable landings

Thirty reentry sessions contain a `LANDED` sample with
`terminal_landing_stable=True`:

`flight_1`, `flight_8`, `flight_15`, `flight_19`, `flight_35`, `flight_37`,
`flight_73`, `flight_74`, `flight_76`, `flight_106`, `flight_147`,
`flight_210`, `flight_229`, `flight_233`, `flight_234`, `flight_235`,
`flight_236`, `flight_240`, `flight_241`, `flight_242`, `flight_244`,
`flight_247`, `flight_248`, `flight_252`, `flight_253`, `flight_254`,
`flight_256`, `flight_260`, `flight_262`, `flight_265`.

`flight_230` reached `LANDED` but was not counted as safe: its terminal stable
flag stayed false and its final runway-heading error was about 141 degrees.

## Truncated but promising TEAM cases

- `flight_231` stopped about 10 m radar altitude above the runway, gear down,
  at 11.3 m/s and 7.3 m cross-track. It was not yet stable and may have been
  bouncing, so this is probable rather than confirmed.
- `flight_250` stopped just after entering an aligned high-energy final: about
  202 km remaining, 10 m cross-track, 2.3 degrees heading error, and a modest
  -23.3 m/s vertical speed at 25 km altitude. This is a good TEAM arrival, but
  the log is too short to prove touchdown.

The current 5 km TEAM gate is explicitly recorded in `flight_253`,
`flight_254`, `flight_256`, `flight_260`, and `flight_265`; all five later
record a stable landing or stable rollout.

## Reference-corridor selection

The regenerated corridor uses the nine recent, complete `reentry_low`
trajectories that also record stable landings:

`flight_244`, `flight_247`, `flight_248`, `flight_252`, `flight_253`,
`flight_254`, `flight_256`, `flight_260`, `flight_265`.

Older successful flights and truncated TEAM runs remain part of the outcome
review but are not mixed into the reference curve because they use older
controller/handoff behavior or do not prove the rest of the approach.
