# POS-kos

- `Simulator/` never goes into POS-kos: the pre-push hook refuses any POS-kos push whose history touches it. `Simulator/` is its own nested git repo; commit and push simulator changes there, to the private `LionPapaya/POS-kos-simulator` (also cloned on the GamingPC).
- Simulator: `python3 /Users/leonlackas/Documents/GitHub/POS-kos/Simulator/sim.py run --project-root "$PWD" --output <new dir>` (see `--help`). A clean exit is not KSP/FAR flight parity, so simulator results alone never justify a flight-guidance change.
- Gates: `python3 tools/check-kos-bindings` (also the pre-commit hook) and the focused `tests/test_*.py` for the code you touch; the full suite has known pre-existing failures.
