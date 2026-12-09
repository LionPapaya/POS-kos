# Departure runway regression validation

- `tools/test-pos audit`: PASS, 59 KerboScript files, 0 errors, 2 existing missing-RUNPATH warnings.
- Targeted terrain suite: PASS, 27 tests. Added regressions exercise actual `find_active_runway` output, actual `assess_takeoff_runway`, the real terrain planner, no-match sentinels, incomplete runway metadata, and missing/invalid liftoff distance. Terrain field is independent and flat; planner scheduler is 2,000 IPU / 0.02 s.
- Navigation, takeoff, ascent GUI, and GUI workbench contracts: PASS, 54 tests.
- `tools/test-pos all`: 467 tests; 1 failure and 26 errors, all in the known source-fingerprint baseline. Audit, historical logs, and PDI sections pass.
- Logger review: existing tests still pass for `departure_plan` reason and `departure_takeoff_held` transition; no logger schema, cadence, or trajectory-simulation changes.
- Separate contract observation: Area-15/31 at 1,371 m yields `model_valid=False` / `unvalidated_atmosphere` with positive `liftoff_distance_m`; the terrain planner accepts it and returns a valid flat-field route. Reported to parent; no production change made here.

Detailed outputs: `terrain_navigation_targeted.log`, `runway_gui_contract_targeted.log`, `departure_runway_test_all.log`, and `departure_runway_test_all.json` in this ignored directory.
