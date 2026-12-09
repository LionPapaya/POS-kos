"""Summarize completed passive KSP benchmark sessions (local artifacts only)."""
from pathlib import Path
import statistics
import json
import html

ROOT=Path(__file__).resolve().parents[1]
LOG=Path('C:/Users/Leon/Documents/stock_/Ships/Script/pos_function_bench_20261106.log')
DEST=ROOT/'tools/pos_sim/results/function_perf_20261106'

def sessions():
    result=[]
    for line in LOG.read_text().splitlines():
        parts=line.split('|')
        if parts[0]=='START': result.append(dict(checks={},times={},mutations={},done=False))
        elif parts[0]=='DONE': result[-1]['done']=True
        elif parts[0]=='CHECK': result[-1]['checks'][parts[1]]=[int(v) for v in parts[2:]]
        elif parts[0]=='TIME': result[-1]['times'].setdefault(parts[1],{}).setdefault(parts[2],[]).append(float(parts[5]))
        elif parts[0]=='MUTATION': result[-1]['mutations'][parts[1]]=parts[2:]
    return result

def main():
    runs=sessions()
    assert all(r['done'] for r in runs),'Run not finished'
    for variant in ['original','production']:
        assert runs[-1]['mutations'][variant]==['True','4001','1'],runs[-1]['mutations']
    latest=next(r for r in reversed(runs) if len(r['checks'])==8)
    assert all(v[1:]==[0,0] for v in latest['checks'].values()),latest['checks']
    # Subsequent focused confirmations replace timings only for their functions.
    for run in runs[runs.index(latest)+1:]:
        assert all(v[1:]==[0,0] for v in run['checks'].values()),run['checks']
        for name,variants in run['times'].items():
            if 'production' in variants:
                latest['times'][name]=variants
    DEST.mkdir(parents=True,exist_ok=True)
    (DEST/'benchmark.log').write_bytes(LOG.read_bytes())
    (DEST/'verification.ks').write_bytes((ROOT/'Script/POS_FUNCTION_BENCH.ks').read_bytes())
    (DEST/'originals_and_candidates.json').write_bytes((ROOT/'tools/perf_candidates.json').read_bytes())
    rows=[]
    for name,variants in latest['times'].items():
        assert len(variants['original'])==len(variants['production'])==3,name
        old=statistics.median(variants['original'])
        new=statistics.median(variants['production'])
        rows.append(dict(name=name,original=round(old,4),production=round(new,4),reduction=round(100*(1-new/old),1),cases=latest['checks'][name][0]))
    (DEST/'summary.json').write_text(json.dumps(dict(sessions=len(runs),cases=sum(v['cases'] for v in rows),functions=rows),indent=2))
    note='''### Additional function optimization pass — 2026-11-06

Eighteen candidates were measured with kOS 1.4.0.0 in KSP at 2,000 IPU. Seven
function bodies changed; `calculate_distance_from_alt` also benefits through
its call to the optimized altitude helper. The final run executes the actual
edited libraries against snapshots of their original bodies, with varied
synthetic inputs prepared outside timing. Three rounds alternate execution
order. The table reports median simulated seconds per complete batch, including
identical harness/call overhead; it does not measure CPU wall time or a flight.

| Function | Calls / batch | Original (s) | Updated (s) | Less elapsed time |
| --- | ---: | ---: | ---: | ---: |
'''
    counts={'positive_difference':2000,'vecYZ':2000,'avg':2000,'calculate_glideslope_profile':1000,'calculate_glideslope_alt':1000,'calculate_distance_from_alt':100,'calc_vvdot':2000,'compass_and_pitch_for':1000}
    for r in rows: note+=f'| `{r["name"]}` | {counts[r["name"]]} | {r["original"]:.2f} | {r["production"]:.2f} | {r["reduction"]:.1f}% |\n'
    note+=f'''
The full verification's {sum(r['cases'] for r in rows)} input cases reported no candidate or production
output mismatches. A further 67 cases rechecked the final average change. In
two additional 4,000-element average tests, a timed callback appended an element
during execution: original and updated functions both retained the original
sample denominator and returned 1. This covers finite synthetic inputs, not every possible
argument or a complete flight. The full profile compares altitude, gradient,
and region; vector/list results compare components. Glide cases include exact
boundaries, the Hermite interior, steep/shallow regions, and varied profiles.

Keep altitude-only queries scalar when a full profile record is unused. The
scalar helper deliberately retains the full profile's formula order and branch
boundaries; maintain both together and compare their altitude outputs after
future edits. Reusing `t^2` and `t^3` helps the full profile without reassociating
its expressions. Hoisting the weight-mode branch out of `avg` avoids repeated
dispatch; its existing exclusive RANGE endpoint and resulting sample set are
preserved. Its unweighted denominator captures the iteration bound before the
loop, preserving the count even if another callback appends while it yields;
that final adjustment also received a focused KSP verification and remeasurement.
Single-return temporaries in `positive_difference`, `vecYZ`, and
`calc_vvdot` were removable. The smallest gains remain close to tick resolution.

`compass_and_pitch_for` captures north/up once per invocation and computes east
directly, avoiding a helper call and duplicate suffix reads. Never cache this
frame across calls or physics ticks. Captured synthetic frames establish math
agreement, not dynamic flight equivalence at scheduler boundaries.

The other measured candidates were left unchanged: `time_to_alt`,
`get_geoposition_along_heading`, `heading_between`, `compass_for`,
`compass_for_prograde`, `pitch_for`, `pitch_for_prograde`, `calc_turn_radius`,
and alternate-branch `rodrigues` offered little or inconsistent improvement.
The `time_to_pos` early return saved work for zero speed but changes evaluation
order and leaves moving-case performance unestablished, so it was not adopted.

Flight logger review: the existing flight-start event identifies
`glideslope_alt=scalar_profile`, `glideslope_powers=cached`, and
`navball_frame=local_axes`. Existing terminal telemetry already records profile
commands and transitions. CSV schema, low/medium/high cadence, and trajectory
simulation logging remain unchanged; no logger call was added to a math helper.
The modified logger loads in KSP as part of final verification; its event payload
was source-reviewed, not exercised in a new full flight.

`POS.ks` currently routes to `POS_FUNCTION_BENCH.ks` before any flight imports
and idles after completion. Remove the temporary call and idle loop together
and reboot to restore normal startup. The benchmark requires a fresh idle CPU.
The normal guidance was stopped before its deorbit burn; no quicksave was loaded.
Changed libraries and launcher are also present in the running KSP archive.

Local evidence: `tools/pos_sim/results/function_perf_20261106/benchmark.log`
and `summary.json` (generated, not committed). The required offline audit,
full suite, and portable binding gate remain unavailable because this checkout
lacks `tools/test-pos`, the runtime, and `tools/check-kos-bindings`. Real kOS
loaded and ran the final imported sources; that does not replace those gates.
The existing GUI harness's old startup assertion is obsolete for the requested
benchmark route, and another test relies on pre-extraction HEAD function bodies.
'''
    (DEST/'report.md').write_text(note,encoding='utf-8')
    chart_rows=[]
    for r in rows:
        chart_rows.append(f'<div class="row"><code>{html.escape(r["name"])}</code><div class="track"><div class="bar" style="width:{max(0,r["reduction"])*2.4}%"></div></div><strong>{r["reduction"]:.1f}%</strong></div>')
    chart='''<!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1"><style>
body{margin:0;color:var(--foreground);font-family:var(--font-sans)} .row{display:grid;grid-template-columns:minmax(190px,1.2fr) 1fr 48px;align-items:center;gap:12px;margin:14px 0}code{font-size:12px;overflow-wrap:anywhere}.track{height:16px;background:var(--secondary);border-radius:4px}.bar{height:16px;background:var(--chart-1);border-radius:4px}strong{font-size:13px;text-align:right}p{font-size:13px;color:var(--muted-foreground);line-height:1.5}@media(max-width:480px){.row{grid-template-columns:minmax(150px,1.5fr) 1fr 42px;gap:6px}code{font-size:11px}}
</style></head><body><p>Reduction in elapsed KSP time per benchmark batch · median of three rounds</p>'''+''.join(chart_rows)+'''<p>2,000 IPU · varied synthetic inputs · 0.02-second scheduler resolution. Helper measurements include harness overhead and do not establish a full-flight speedup.</p></body></html>'''
    (DEST/'chart.html').write_text(chart)
    print(json.dumps(rows,indent=2))

if __name__=='__main__': main()
