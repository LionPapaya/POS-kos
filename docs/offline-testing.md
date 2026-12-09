# Offline testing

Run these before trying anything in KSP. KSP remains the final authority.

## Every KerboScript change

1. `python3 tools/check-kos-bindings`: reserved names and protected bindings.
   The pre-commit hook runs it and fails only on errors that are new since HEAD.
2. The focused `tests/test_*.py` for the code you touched:
   `python3 -m unittest tests.test_approach_speed -v`
3. A simulator run when behavior changes (below).

## Simulator

`Simulator/` is the current flight simulator and has its own README and worklog.

```sh
python3 Simulator/sim.py audit
python3 Simulator/sim.py run --project-root "$PWD" --output <new directory>
```

On Windows use `py -3 -X utf8`. Commit simulator changes inside `Simulator/`.

## Older framework

`tools/pos_sim/` with `tools/test-pos` is the earlier framework
([README](../tools/pos_sim/README.md)). The tests and gates still use it:
`test-pos audit`, `logs`, `pdi`, `pos5`, `gui`. The GUI workbench is
experimental and is not a KSP renderer.

- Keep the independent physics model separate from the onboard predictor.
- Standard contract: 2,000 IPU and a 0.02 s physics tick. Do not remove
  scheduler yields or replace real source execution with Python rewrites to
  make a scenario pass.
- Not modelled: aerodynamic moments, engine gimbal, flex, RCS authority, slopes,
  gear suspension, bounce, wheel friction. Do not tune flight law to compensate.

## Known failures (2026-12-09)

Do not report these as caused by your change, and do not assume a failure is
old without checking it against the commit you started from.

- `check-kos-bindings`: two errors in `Script/Libraries/lib_landing_sites.ks`
  (lines 524 and 546, `DEFINED` on a function) and one warning in
  `Script/Checks/POS_Atmosphere_Checks.ks`.
- Full suite on the MacBook: 635 tests, 111 failures, 134 errors. Common causes
  are outdated test hosts (`skin`, `terrainheight`, `install_virtual_module`).
- `test_builtin*.py`: 2 of 24 fail (a stale expected name in `lib_math.ks`, and
  the fresh-checkout helper check).
- The GitHub workflow `kos-bindings.yml` fails on every push until these and
  the `lib_landing_sites.ks` errors are fixed.
- `tests/legacy/` holds older tests rescued from worktrees. They are unverified.
