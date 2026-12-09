# Tests

Standard-library `unittest`. Run from the repository root:

```sh
python3 -m unittest tests.test_approach_speed -v   # one file
python3 tools/test-pos tests                        # everything
```

- `test_*.py`: tests that execute the real `.ks` functions where possible.
- `fixtures/`: recorded inputs and expected data.
- `legacy/`: older tests recovered from worktrees; unverified, not part of the run.

The full suite has known failures; see
[docs/offline-testing.md](../docs/offline-testing.md).
