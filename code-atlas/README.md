# Poseidon Code Atlas

A self-contained, static 3D explorer for the local POS-kos source tree. No flight scripts or control behavior are modified. Three.js 0.170.0 is vendored with its MIT license; fonts have local fallbacks.

From the repository root:

```sh
python3 code-atlas/build_graph.py
python3 code-atlas/record_probe.py
python3 -m http.server 4387 --directory code-atlas/dist --bind 127.0.0.1
```

Open <http://127.0.0.1:4387>. Files must be served over HTTP because the atlas fetches its JSON snapshot.

## Explore

- Orbit by dragging, scroll to zoom, click a node to inspect it. Use the crosshair to fit the scene.
- Expand subsystem rows to browse files. Double-click a subsystem to isolate it, and double-click again to restore the full map.
- Search with `/` for files, functions, parameters, variables and lexicon fields.
- Architecture shows loads, imports and possible calls. Functions expands the selected file and its resolved callees. Shared state shows cross-file references to uniquely declared globals.
- The inspector lists dependencies, callers, functions, declarations and reference/write positions. Source windows are bounded for large files and support paging, copy and download.
- Play, pause, step, scrub and change playback speed. Open execution details for the call stack and captured values. Playback uses human-readable event pacing; the original capture clock is displayed separately.

## Source analysis

`build_graph.py` reads `.ks`, Python, web source, executable tools, shell scripts and workflow YAML under `Script`, `tools`, `tests`, `support`, `.githooks`, and `.github`, including ignored local code. It excludes generated results, logs, calibration exports, assets, caches and this visualization itself. Python uses `ast`; KerboScript uses comment/string-aware tokenization and balanced function/delegate blocks; HTML/JS uses lexical symbol indexing. Web assets and configuration files remain selectable even where semantic analysis is unavailable.

Static resolution is conservative and incomplete. Built-ins, dynamic delegates, suffix dispatch, ambiguous names and nonliteral loads are left unresolved. Calls are potential relationships rather than a runtime execution order. Variable initializers are source text, not live values. Reference/write positions are capped at 100 per declaration. Shared-state links are associations, not dataflow proof. The UI exposes these limits and the snapshot fingerprint.

## Recorded execution

The bundled probe runs real `pdi_defaults` and `pdi_terminal_command` source in the existing pure KerboScript interpreter, using eight synthetic terminal-guidance inputs. It records actual calls, returns, named arguments and final local scopes. It is not a flight simulation, and does not invoke the flight logger.

`capture_execution.CodeTrace` also observes the repo’s full `ScriptRuntime`. To record a normal POS5 simulator workload, run from the repository root:

```python
import sys
sys.path.insert(0, 'code-atlas')
from capture_execution import CodeTrace
from tools.pos_sim.scenarios import minmus_pos5

with CodeTrace(
    'tools/pos_sim/results/atlas-pos5.json',
    name='POS5 / Minmus / recorded source execution',
    description='Actual interpreter calls during minmus_pos5; source declarations identify functions, not individual statements.',
) as capture:
    report = minmus_pos5(
        trace_path='tools/pos_sim/results/atlas-pos5-flight.csv',
        events_path='tools/pos_sim/results/atlas-pos5-events.csv',
    )
print(report)
```

Then use **Load trace** to open the JSON recording. Imported data stays in browser memory. The atlas does not upload or archive recordings. POS flight/event CSV evidence must still be handled using the repository’s `pos-roll-archive` workflow when supplied to an agent.

The observer does not replace the scheduler, physics, host or flight logger. Standard scenario defaults remain 2,000 IPU and a 0.02-second tick. Python profiling adds wall-clock overhead. The default capture limit is 4,000 events; `truncated`, `error` and `unmappedCalls` are preserved in trace metadata. Ambiguously named functions and unsupported delegate names are counted as unmapped, not guessed. A source rebuild can invalidate old trace locations; imported fingerprint mismatches are reported. Snapshots truncate large objects; no full-vessel serialization is attempted.

Custom recordings use schema 1 with nondecreasing numeric `time` values, `type` (`call`, `return`, `sample`), repository-relative `file`, optional `function`, `line`, `depth`, `vars`, and return `result`. `node` can contain an exact graph function ID; otherwise a unique file-local function name is resolved. The browser limits imports to 25 MB and 100,000 events. See `dist/trace-example.json`.

## Validation

```sh
python3 code-atlas/test_atlas.py
node --check code-atlas/dist/app.js
```

The website is buildless. `dist/` contains the complete deployable artifact. `.openai/hosting.json` preserves its private Sites identity. Generated snapshot files contain repository source; preserve the site’s private access unless explicitly changing its audience.
