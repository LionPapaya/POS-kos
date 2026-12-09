# KerboScript built-in protection

Run `python3 tools/check-kos-bindings` before handing off a script change.
It checks every `.ks` file under `Script`, including uppercase extensions,
without KSP or third-party Python packages. GitHub Actions runs this gate
and the focused collision regressions on pushes and pull requests.

Enable the local commit check after cloning:

```sh
git config --local core.hooksPath .githooks
```

The hook checks the exact staged scripts, so an unstaged correction cannot
hide a collision in a commit. CI checks the committed tree independently.
Missing static runpaths are warnings; protected bindings and read-only writes
are errors. The gate fails if it discovers no scripts.

`tools/pos_sim/builtin_catalog.py` contains the versioned function, variable,
alias and stock-body catalog, its upstream source revision, and legal write
exceptions. Additional installed-game bodies or bindings can be supplied as:

```sh
python3 tools/check-kos-bindings --body-name CustomPlanet --body-name CustomBinding
```

The Python `Runtime` and `ScriptRuntime` constructors also accept `body_names`
for extra names. Both validate the complete source before installing or
executing functions, including functions no scenario calls. Trusted Python
host fixtures can still provide KSP values and built-in delegates directly.
Validation does not consume simulated IPU, advance physics, or add telemetry
to trajectory calculations.

All names are case-insensitive. Use descriptive identifiers such as
`craft_mass`, `target_site`, `orbit_note`, and `terrain_path_state`. Include
actual aliases (`ALT`, `OBT`, `V`, `R`, `Q`), not arbitrary abbreviations.
`SET TARGET` and `LOCK THROTTLE` remain legitimate control operations;
declaring a local variable called `target` or `throttle` is rejected.

When updating the catalog, compare the pinned upstream kOS function
registrations, binding registrations, ship shortcut aliases and system locks.
Run `python3 tools/verify-kos-catalog` to download that revision and check its
static registrations, or pass `--archive /path/to/source.tar.gz` for an offline
check. This maintenance check does not run on every commit or simulation.
Keep historical failures and independently specified alias/body examples in
the tests, as well as generated coverage across all catalog names and binding
forms. A generated test cannot discover a name missing from its own catalog.

This is a conservative source check, not a complete kOS compiler. Mod-added
names require the installed-game inventory. Real kOS compilation in a safe
KSP session remains the final check against the installed language version.
Do not disable `CLOBBERBUILTINS` to make validation pass.
