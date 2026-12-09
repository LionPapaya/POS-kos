"""Archive completed KSP DAP microbenchmarks; reports stay local."""
from pathlib import Path
import json,statistics,html

ROOT=Path(__file__).resolve().parents[1]
GAME=Path('C:/Users/Leon/Documents/stock_/Ships/Script')
DEST=ROOT/'tools/pos_sim/results/dap_perf_20261106'

def parse(path):
    runs=[]
    for line in path.read_text().splitlines():
        p=line.split('|')
        if p[0]=='START': runs.append(dict(checks={},times={},counts={},done=False))
        elif p[0]=='DONE': runs[-1]['done']=True
        elif p[0]=='CHECK': runs[-1]['checks'][p[1]]=[int(v) for v in p[2:]]
        elif p[0]=='TIME':
            runs[-1]['counts'][p[1]]=int(p[4])
            runs[-1]['times'].setdefault(p[1],{}).setdefault(p[2],[]).append(float(p[5]))
        elif p[0] in ['TRACE','KNOTS']: runs[-1][p[0].lower()]=p[1:]
    return runs

def main():
    runs=parse(GAME/'pos_dap_final_20261106.log')
    r=runs[-1]
    assert r['done'],'Final DAP run incomplete'
    assert len(r['checks'])==9,r['checks']
    assert all(v[1:]==[0,0] for v in r['checks'].values()),r['checks']
    assert r['trace']==['auto_aoa','200','0','0'],r['trace']
    assert r['knots']==['178','0','0'],r['knots']
    rows=[]
    for name,v in r['times'].items():
        assert len(v['original'])==len(v['production'])==3,name
        old=statistics.median(v['original']); new=statistics.median(v['production'])
        rows.append(dict(name=name,calls=r['counts'][name],cases=r['checks'][name][0],original=round(old,3),production=round(new,3),reduction=round(100*(1-new/old),1)))
    DEST.mkdir(parents=True,exist_ok=True)
    for filename in ['pos_dap_bench_20261106.log','pos_dap_inline_20261106.log','pos_dap_final_20261106.log']:
        (DEST/filename).write_bytes((GAME/filename).read_bytes())
    (DEST/'verification.ks').write_bytes((ROOT/'Script/POS_DAP_BENCH.ks').read_bytes())
    (DEST/'originals_and_candidates.json').write_bytes((ROOT/'tools/dap_chosen.json').read_bytes())
    (DEST/'summary.json').write_text(json.dumps(dict(functions=rows,fixture_cases=sum(x['cases'] for x in rows),stateful_steps=200,lookup_edges=178),indent=2))
    note='''### DAP command-math optimization pass — 2026-11-06

This pass changes six DAP math helpers (`changeRate`, `checksrt_inputs`,
`aerostr`, `aoa_bank_management`, and both envelope-apply helpers), plus the
nominal entry-range lookup. It preserves the previous optimization pass.

The benchmark runs real current `.ks` function bodies in kOS 1.4.0.0 in KSP,
at 2,000 IPU. Synthetic lexicons and deterministic pose getters isolate command
math from the live vehicle. Original snapshots redirect helper dependencies to
their original snapshots, so the reference does not inherit the candidate gain.
Three alternating-order rounds time 1,000–4,000 calls per batch. Setup, field
comparison, and logging are outside timing. Values below are median simulated
seconds per batch, including the same wrapper and fixture-provider overhead.

| Function or composed command segment | Calls / batch | Original (s) | Updated (s) | Less elapsed time |
| --- | ---: | ---: | ---: | ---: |
'''
    labels={'dap_auto_aerostr_commands':'DAP auto/aerostr command segment (composed)', 'dap_auto_aoa_commands':'DAP auto/AoA command segment (composed)'}
    for x in rows:
        label=labels.get(x['name'],'`'+x['name']+'`')
        note+=f'| {label} | {x["calls"]} | {x["original"]:.2f} | {x["production"]:.2f} | {x["reduction"]:.1f}% |\n'
    note+=f'''
All {sum(x['cases'] for x in rows)} final fixture cases matched the original outputs. Comparisons cover
every command field written by these helpers, smoothing/base-pitch state, and
pose-getter call counts. Exact clamps, heading wrap, zero/equal targets,
negative/zero timestep, overshoot, both CSS/AoA output maps, and varied commands
are represented. A further 200-step AoA sequence changes targets, bank limits,
timestep, altitude regime, and base-pitch consumption; it also matched exactly.
The lookup matched another 178 cases around every production knot and on
one/two-element and duplicate-knot sorted tables.

The composed segments are source-extracted command blocks from `dap:update`,
executed against the actual helpers. The AoA fixture rebinds its live altitude
read to a synthetic scalar. These are **not full DAP-loop timings**: they exclude
live pose collection, protection/terrain scans, recovery/mode ownership,
actuators, steering-manager work, flight logging and vehicle physics. Synthetic
pose-provider costs differ from the real providers, so the percentages must
not be extrapolated to complete DAP updates or flights. Timing repeatedly uses
an initialized workload; the wider correctness matrix runs separately. Short
differences remain quantized by the 0.02-second scheduler clock.

Per-call command-map aliases reduce repeated nested lexicon indexing without
retaining maps across invocations. Pose getter calls remain at their original
sites and in their original order; the changing-getter fixture checks this.
Direct slew returns avoid local reassignment with identical branch and clamp
expressions. The envelope helpers inline the exact existing
`max(lower,min(value,upper))` expression, with a per-call bank bound. Alias-only
clamps were measured first; eliminating their pure wrapper calls performed
better. Future changes must keep the inlined clamp and `envelope_clamp` aligned.
No rates, limits, timers, mode transitions, recovery gates, or explicit yields
were removed or retuned.

The nominal lookup uses a lower-bound binary search over ascending generated
energies, retaining the first matching upper knot and the same interpolation
order. No production call site was found for this helper, so its isolated gain
does not establish a current flight improvement.

Logger review: existing medium/high samples already include `dap_dt`, target
and smoothed AoA/bank, base pitch, aerostr/AoA/CSS outputs, envelope limits and
recovery timers; existing low-level events record DAP/steering transitions.
The flight-start event now adds `dap_commands=local_maps`,
`dap_clamp=inline_bounds`, `slew=direct_return`, and
`nominal_lookup=lower_bound`. Cadence/schema and trajectory simulation logging
are unchanged. The updated logger loads in the final KSP check; event emission
and full vehicle behavior remain to be validated in a flight.

`POS.ks` now routes to `POS_DAP_BENCH.ks` and idles after completion. It must
start on a fresh idle CPU. It never invokes DAP setup/update, engine helpers,
actuator commands, or protection scans. Remove the temporary call and following
idle loop together, then reboot, to restore normal POS startup. The same edited
files are present in the game archive. No quicksave was loaded.

Raw logs, source snapshots and `summary.json` are local generated artifacts in
`tools/pos_sim/results/dap_perf_20261106/`; they are not committed. The offline
audit, full suite and portable binding gate are still unavailable because
`tools/test-pos`, the offline runtime and `tools/check-kos-bindings` are missing.
Real kOS compilation and execution do not replace those gates. kOS rejected a
reserved name in the initial test harness; it was renamed before the first
completed benchmark, with built-in clobber protection left enabled.
'''
    (DEST/'report.md').write_text(note,encoding='utf-8')
    dap_rows=[x for x in rows if x['name']!='entry_nominal_range_at_energy']
    top=max(x['reduction'] for x in dap_rows)
    bars=''.join(f'<div class="row"><span>{html.escape(labels.get(x["name"],x["name"]))}</span><div class="track"><div class="bar" style="width:{max(0,x["reduction"])/top*100:.2f}%"></div></div><b>{x["reduction"]:.1f}%</b></div>' for x in dap_rows)
    chart='''<!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1"><style>
body{margin:0;font-family:var(--font-sans);color:var(--foreground)}p{font-size:13px;line-height:1.5;color:var(--muted-foreground)}.row{display:grid;grid-template-columns:minmax(200px,1.3fr) 1fr 48px;gap:12px;align-items:center;margin:14px 0;font-size:12px}.row span{overflow-wrap:anywhere}.track{height:16px;background:var(--secondary);border-radius:4px}.bar{height:16px;background:var(--chart-1);border-radius:4px}b{text-align:right}@media(max-width:480px){.row{grid-template-columns:minmax(155px,1.4fr) 1fr 42px;gap:6px;font-size:11px}}
</style></head><body><p>Reduction in elapsed time · synthetic DAP command math · median of three batches</p>'''+bars+'''<p>2,000 IPU. Pose getters and inputs are synthetic. Composed segments exclude live collection, protection scans and actuators; these are not full DAP-loop or flight speedups.</p></body></html>'''
    (DEST/'chart.html').write_text(chart,encoding='utf-8')
    print(json.dumps(rows,indent=2))

if __name__=='__main__': main()
