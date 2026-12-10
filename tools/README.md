# Tools

Run from the repository root.

| Tool | Purpose |
| --- | --- |
| `release.py`, `release_manifest.txt` | Publish the flight files ([releasing](../docs/releasing.md)) |
| `deploy.py` | Install into KSP ([KSP testing](../docs/ksp-testing.md)) |
| `check-kos-bindings` | Reserved-name gate for all KerboScript |
| `verify-kos-catalog` | Check the name catalog against an installed kOS |
| `test-pos` | Entry point of the older offline framework |
| `pos_sim/` | Older simulator, interpreters and source audit |
| `check_pos.py` | Check entry charts and Kerbin constants |
| `flight-replay/` | Browser 3D replay, flight logbook, comparison and live Mission Control ([guide](flight-replay/README.md); assets are not in git, see [machines](../docs/machines.md)) |
| `hooks/archive_pos_logs.py` | Agent hook that archives supplied flight logs |
| `build_ascent_gui_assets.py` | Build ascent GUI images |
| `perf_*.py`, `dap_*` | One-off performance benchmarks and their data |
