# Departure hold guard validation

- `tools/test-pos audit`: PASS — 59 KerboScript files, 0 errors, 2 existing missing-static-RUNPATH warnings.
- `python3 -m unittest discover -s tests -p 'test_terrain_navigation.py' -v`: PASS — 24 tests.
- New regressions execute the actual startup hold and `if running` engine-init source. Held route: `running` becomes false, the launch step remains unchanged, no engine registration/activation calls occur, and `departure_takeoff_held` records the route reason. The production `until running = false` predicate skips its sentinel body. Valid route: registration and activation both run.
- `tools/test-pos all`: FAIL — 456 tests, 1 failure and 26 errors. All failures are in the pre-existing `test_source_fingerprint` suite: its expected source-preflight functions are absent from the orbit main script; this is the known unrelated suite issue. Audit, historical logs, PDI, and the other tests passed.
- Logger review: `flight_log_begin("ascent")` occurs before the route check. The existing `departure_takeoff_held` event remains sufficient at enabled log levels (1–3); the event writer is gated below level 1 or without a session. The fix does not change flight-sample cadence or logger modes. Concurrent logger edits were left untouched.

The full `tools/test-pos all` JSON report is in `departure_hold_validation.json` beside this summary. No production file or commit was changed by this validation task.
