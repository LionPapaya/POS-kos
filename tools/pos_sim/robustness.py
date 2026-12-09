"""Reproducible POS5 robustness campaigns; all reports are local evidence.

Run ``python3 -m tools.pos_sim.robustness --help``. Each case executes the real
POS5 entrypoint in an isolated process with the normal scheduler and physics.
No production flight law is modified, no model is fitted, and no KSP control
is attempted. A stress-case failure is data, not a failed campaign execution.
"""

from concurrent.futures import ThreadPoolExecutor, as_completed
from collections import Counter
from dataclasses import asdict, dataclass, field, replace
import argparse
import csv
import hashlib
import html
import json
import math
from pathlib import Path
import random
import re
import signal
import subprocess
import sys
import time

from .craft import STOCK_RESOURCE_DENSITIES_T_PER_UNIT
from .pos5_conditions import Pos5Conditions
from .pos5_host import (
    POS5_MINMUS_START_LIQUID_FUEL_UNITS as BASE_FUEL,
    POS5_MINMUS_START_MASS_T as BASE_MASS,
    POS5_MINMUS_START_OXIDIZER_UNITS as BASE_OXIDIZER,
)
from .scenarios import REPOSITORY_ROOT, minmus_pos5

SCHEMA = 1
MODEL_LIMITS = [
    "Offline approximation; KSP remains authoritative for vehicle behavior.",
    "No aerodynamic moments, gimbal, flex, RCS authority, suspension, bounce, or wheel friction.",
    "Synthetic constant terrain elevation has no slopes or real Minmus topography.",
    "Fuel sweeps hold non-LiquidFuel mass constant; payload sweeps add inert mass.",
    "Thrust changes are visible to onboard planning; no hidden engine fault is injected.",
    "Standard contract: 2,000 IPU, 0.02 s physics; opcode costs approximate kOS.",
    "Only flight_log.ks is virtualized as a passive observer; flight laws are real source.",
    "Cases are selected stress probes, not a probability distribution or certified flight envelope.",
    "Campaigns stop unresolved, unpowered ground motion after 60 simulated seconds of contact; this is a model boundary, not a landing success.",
]


@dataclass(frozen=True)
class CampaignCase:
    name: str
    description: str = ""
    orbit_altitude_m: float = 16_750.0
    payload_delta_t: float = 0.0
    fuel_fraction: float = 1.0
    conditions: Pos5Conditions = field(default_factory=lambda: Pos5Conditions(post_contact_observation_s=60))

    def __post_init__(self):
        if not re.fullmatch(r"[a-z0-9][a-z0-9_-]{0,79}", self.name):
            raise ValueError("case name must contain 1–80 lowercase letters, digits, underscores or hyphens")
        for key in ("orbit_altitude_m", "payload_delta_t", "fuel_fraction"):
            value = getattr(self, key)
            if isinstance(value, bool) or not isinstance(value, (int, float)) or not math.isfinite(value):
                raise ValueError(f"{key} must be finite")
        if not isinstance(self.conditions, Pos5Conditions):
            raise TypeError("conditions must be Pos5Conditions")
        if self.orbit_altitude_m <= max(0, self.conditions.terrain_height_m):
            raise ValueError("initial orbit must be above the reference and synthetic surface")
        if not 0 <= self.fuel_fraction <= 1:
            raise ValueError("fuel_fraction must be in [0, 1] of the calibrated starting inventory")
        if self.non_fuel_mass_t <= BASE_OXIDIZER * STOCK_RESOURCE_DENSITIES_T_PER_UNIT['Oxidizer']:
            raise ValueError("payload removes the entire non-fuel vehicle mass")

    @property
    def non_fuel_mass_t(self):
        return BASE_MASS - BASE_FUEL * STOCK_RESOURCE_DENSITIES_T_PER_UNIT['LiquidFuel'] + self.payload_delta_t

    @property
    def mass_t(self):
        return self.non_fuel_mass_t + BASE_FUEL * self.fuel_fraction * STOCK_RESOURCE_DENSITIES_T_PER_UNIT['LiquidFuel']

    def scenario_kwargs(self):
        return dict(ipu=2000, dt=0.02, orbit_altitude_m=self.orbit_altitude_m,
                    mass_t=self.mass_t, dry_mass_t=self.non_fuel_mass_t,
                    liquid_fuel_units=BASE_FUEL * self.fuel_fraction,
                    oxidizer_units=BASE_OXIDIZER, conditions=self.conditions)

    @classmethod
    def from_dict(cls, value):
        value = dict(value)
        value['conditions'] = Pos5Conditions(**value.get('conditions', {}))
        return cls(**value)


def make_cases(preset='standard', random_cases=0, seed=42):
    baseline = CampaignCase('baseline', 'Calibrated Minmus starting inventory and default host.')
    no_fuel = CampaignCase('no-fuel', 'Negative control: no burnable LiquidFuel.', fuel_fraction=0)
    half_thrust = CampaignCase('half-thrust', '50% installed thrust; planner sees the reduced capacity.',
                               conditions=Pos5Conditions(thrust_scale=0.5))
    cases = [baseline, no_fuel, half_thrust]
    if preset == 'standard':
        cases += [
            CampaignCase('low-orbit', '8 km circular orbit.', orbit_altitude_m=8_000),
            CampaignCase('high-orbit', '30 km circular orbit.', orbit_altitude_m=30_000),
            CampaignCase('half-fuel', 'Half starting fuel, with non-fuel vehicle mass held fixed.', fuel_fraction=0.5),
            CampaignCase('heavy-payload', 'Add 10 t inert payload with craft-size inertia recomputed.', payload_delta_t=10),
            CampaignCase('weak-wheels', '25% reaction-wheel torque, unchanged inertia.', conditions=Pos5Conditions(wheel_torque_scale=0.25)),
            CampaignCase('reversed-attitude', 'Initial facing reversed by 180 degrees in the orbit plane.', conditions=Pos5Conditions(initial_attitude_offset_deg=180)),
            CampaignCase('elevated-surface', 'Synthetic radial surface at 2 km; navigation sees the same elevation.', conditions=Pos5Conditions(terrain_height_m=2_000)),
            CampaignCase('inward-motion', 'Start with 10 m/s inward radial velocity.', conditions=Pos5Conditions(radial_velocity_m_s=-10)),
            CampaignCase('combined-stress', 'Extra 5 t payload, 75% fuel/thrust, 50% torque and 90-degree initial offset.',
                         payload_delta_t=5, fuel_fraction=0.75,
                         conditions=Pos5Conditions(thrust_scale=0.75, wheel_torque_scale=0.5, initial_attitude_offset_deg=90)),
        ]
    elif preset != 'smoke':
        raise ValueError('unknown preset')
    rng = random.Random(seed)
    for index in range(random_cases):
        cases.append(CampaignCase(
            f'random-{index:03d}', f'Seed {seed}, draw {index}; deterministic combined stress probe.',
            orbit_altitude_m=round(rng.uniform(8_000, 30_000), 3),
            payload_delta_t=round(rng.uniform(0, 10), 3), fuel_fraction=round(rng.uniform(0.3, 1), 6),
            conditions=Pos5Conditions(thrust_scale=round(rng.uniform(0.5, 1), 6),
                                      wheel_torque_scale=round(rng.uniform(0.25, 1), 6),
                                      initial_attitude_offset_deg=round(rng.uniform(-180, 180), 3),
                                      orbital_speed_scale=round(rng.uniform(0.95, 1.05), 6),
                                      radial_velocity_m_s=round(rng.uniform(-10, 10), 3),
                                      terrain_height_m=round(rng.uniform(0, 2_000), 3))))
    return [replace(case, conditions=replace(case.conditions, post_contact_observation_s=60)) for case in cases]


def clean_json(value):
    """Strict JSON: unavailable/nonfinite numbers are null, never NaN/Infinity."""
    if isinstance(value, float) and not math.isfinite(value):
        return None
    if isinstance(value, dict):
        return {key: clean_json(item) for key, item in value.items()}
    if isinstance(value, (tuple, list)):
        return [clean_json(item) for item in value]
    return value


def write_json(path, value):
    path = Path(path)
    temporary = path.with_suffix(path.suffix + '.tmp')
    temporary.write_text(json.dumps(clean_json(value), indent=2, sort_keys=True, allow_nan=False) + '\n')
    temporary.replace(path)


def provenance():
    paths = sorted(set(REPOSITORY_ROOT.glob('Script/**/*.ks')) |
                   set(REPOSITORY_ROOT.glob('tools/pos_sim/*.py')) |
                   set(REPOSITORY_ROOT.glob('Script/POS_calibration/*.csv')) |
                   {REPOSITORY_ROOT / 'Poseidon SSTO Block 2.craft'})
    hashes = {str(path.relative_to(REPOSITORY_ROOT)): hashlib.sha256(path.read_bytes()).hexdigest() for path in paths}
    return dict(schema=SCHEMA, source_sha256=hashes, python=sys.version,
                fingerprint=hashlib.sha256(json.dumps(hashes, sort_keys=True).encode()).hexdigest())


def read_csv(path):
    if not Path(path).exists():
        return []
    with Path(path).open(newline='') as stream:
        return list(csv.DictReader(stream))


def number(row, key):
    try:
        value = float(row[key])
        return value if math.isfinite(value) else None
    except (KeyError, TypeError, ValueError):
        return None


def detail_fields(event):
    return dict(item.split('=', 1) for item in event.get('detail', '').split('|') if '=' in item)


def summarize(raw, samples, events):
    """Classify observations conservatively; an early warning is not causation."""
    runtime_error = raw.get('runtime_error', '')
    critical = set(raw.get('safety_violations', [])) - {'terrain_contact'}
    if 'ModelBoundaryReached' in runtime_error:
        outcome = 'model_boundary'
    elif 'CampaignWallTimeout' in runtime_error or 'exceeded maximum simulated duration' in runtime_error:
        outcome = 'timeout'
    elif raw.get('crashed'):
        outcome = 'impact' if raw.get('last_contact') else 'dynamics_failure'
    elif runtime_error:
        outcome = 'runtime_error'
    elif critical:
        outcome = 'safety_violation'
    elif raw.get('passed'):
        outcome = 'landed' if raw.get('landed') else 'mission_complete'
    elif raw.get('execution_complete') or any(event['event'] == 'vacuum_landing_complete' and
                                             detail_fields(event).get('success', '').lower() == 'false' for event in events):
        outcome = 'mission_abort'
    else:
        outcome = 'incomplete'

    # Explicit event semantics, not substring guesses ("failure=0" is healthy).
    warning_names = {'pdi_fallback', 'pdi_post_node_rejected', 'pdi_live_reseed',
                     'pdi_suborbital_brake_timeout', 'pdi_convenient_post_node_retarget_unavailable'}
    first_warning = next((event for event in events if event['event'] in warning_names), None)
    def failure(event):
        fields = detail_fields(event)
        return ((event['event'] == 'sim_execution_error' and 'ModelBoundaryReached' not in event.get('detail', '')) or
                (event['event'] == 'sim_safety_violation' and fields.get('violation') != 'terrain_contact') or
                (event['event'] == 'vacuum_landing_complete' and fields.get('success', '').lower() == 'false'))
    first_failure = next((event for event in events if failure(event)), None)
    transitions = [dict(ut=number(event, 'ut'), **detail_fields(event))
                   for event in events if event['event'] == 'pdi_phase']
    def extent(key, method=max, rows=None):
        values = [value for row in (samples if rows is None else rows) if (value := number(row, key)) is not None]
        return method(values) if values else None
    active_pdi_rows = [row for row in samples if row.get('phase') == 'vacuum_pdi']
    command_rows = [row for row in active_pdi_rows if str(row.get('pdi_command_valid', '')).lower() in ('true', 'false')]
    # Repeated 0.5-second samples of cached telemetry are not independent commands.
    health = dict(scope='vacuum_pdi samples only; cached telemetry may repeat',
                  sampled_valid=sum(str(row['pdi_command_valid']).lower() == 'true' for row in command_rows),
                  sampled_invalid=sum(str(row['pdi_command_valid']).lower() == 'false' for row in command_rows),
                  maximum_observed_command_age_s=extent('pdi_command_age_s', rows=active_pdi_rows),
                  maximum_observed_guidance_failures=extent('pdi_guidance_failures', rows=active_pdi_rows),
                  maximum_observed_alignment_error_deg=extent('pdi_alignment_error_deg', rows=active_pdi_rows))
    return dict(outcome=outcome, first_failure=first_failure, first_warning=first_warning,
                phase_transitions=transitions, command_health=health,
                minimum_sampled_clearance_m=extent('clearance_m', min),
                minimum_sampled_fuel_units=extent('liquid_fuel_units', min),
                terminal_sample=samples[-1] if samples else None,
                last_contact=raw.get('last_contact'),
                sample_count=len(samples), event_count=len(events))


class CampaignWallTimeout(Exception):
    pass


def worker(case_path):
    case_path = Path(case_path)
    case = CampaignCase.from_dict(json.loads(case_path.read_text())['case'])
    def terminate(signum, frame):
        # Unwind the runtime so its observer can preserve incomplete evidence.
        signal.signal(signal.SIGTERM, signal.SIG_IGN)
        raise CampaignWallTimeout('case exceeded parent wall-clock deadline')
    signal.signal(signal.SIGTERM, terminate)
    folder = case_path.parent
    started = time.monotonic()
    try:
        raw = minmus_pos5(**case.scenario_kwargs(), trace_path=folder / 'flight.csv', events_path=folder / 'events.csv')
        result = dict(raw=raw, **summarize(raw, read_csv(folder / 'flight.csv'), read_csv(folder / 'events.csv')))
    except Exception as exc:
        # Setup/parser/report errors are harness failures, never flight failures.
        result = dict(outcome='harness_error', error=f'{type(exc).__name__}: {exc}')
    result.update(case=asdict(case), wall_elapsed_s=time.monotonic() - started)
    write_json(folder / 'result.json', result)
    return 0


def run_case(case, output, origin, timeout_s, resume=False):
    folder = Path(output) / case.name
    request = dict(schema=SCHEMA, case=asdict(case), provenance_fingerprint=origin['fingerprint'], timeout_s=timeout_s)
    result_path = folder / 'result.json'
    if folder.exists():
        old_request = folder / 'case.json'
        if not resume:
            raise ValueError(f'{folder} already exists; use --resume or a fresh output directory')
        if not old_request.exists() or json.loads(old_request.read_text()) != request:
            raise ValueError(f'{folder}: inputs, sources or timeout changed; choose a fresh output directory')
        if result_path.exists():
            saved = json.loads(result_path.read_text())
            # Only reuse results with companion evidence; infra failures are retried.
            if saved.get('outcome') not in ('harness_error', 'worker_error') and all(
                (folder / name).exists() for name in ('flight.csv', 'events.csv')
            ):
                return saved
    folder.mkdir(parents=True, exist_ok=True)
    write_json(folder / 'case.json', request)
    if result_path.exists():
        result_path.unlink()
    started = time.monotonic()
    with (folder / 'worker.log').open('w') as stream:
        process = subprocess.Popen([sys.executable, '-m', 'tools.pos_sim.robustness', '--worker',
                                    str(folder / 'case.json')], cwd=REPOSITORY_ROOT, stdout=stream, stderr=stream)
        try:
            process.wait(timeout=timeout_s)
        except subprocess.TimeoutExpired:
            process.terminate()
            try:
                process.wait(timeout=15)
            except subprocess.TimeoutExpired:
                process.kill()
                process.wait()
        except BaseException:
            process.terminate()
            try:
                process.wait(timeout=15)
            except subprocess.TimeoutExpired:
                process.kill()
                process.wait()
            raise
    if result_path.exists():
        return json.loads(result_path.read_text())
    result = dict(case=asdict(case), outcome='worker_error', error=f'worker exited {process.returncode} without result; see worker.log',
                  wall_elapsed_s=time.monotonic() - started)
    write_json(result_path, result)
    return result


def campaign(cases, output, timeout_s=240, jobs=1, resume=False):
    if not cases or len({case.name for case in cases}) != len(cases):
        raise ValueError('campaign requires nonempty, uniquely named cases')
    if jobs < 1 or not math.isfinite(timeout_s) or timeout_s <= 0:
        raise ValueError('jobs and wall timeout must be positive')
    output = Path(output).resolve()
    output.mkdir(parents=True, exist_ok=True)
    origin = provenance()
    manifest = dict(schema=SCHEMA, cases=[asdict(case) for case in cases], provenance=origin,
                    timeout_s=timeout_s, model_limits=MODEL_LIMITS)
    manifest_path = output / 'manifest.json'
    if manifest_path.exists():
        if not resume or json.loads(manifest_path.read_text()) != manifest:
            raise ValueError('output already contains a campaign or its sources/settings changed; use a fresh directory')
    elif any(output.iterdir()):
        raise ValueError('output is not empty; choose a fresh directory')
    write_json(manifest_path, manifest)
    results = {}
    with ThreadPoolExecutor(max_workers=jobs) as pool:
        futures = {pool.submit(run_case, case, output, origin, timeout_s, resume): case for case in cases}
        for future in as_completed(futures):
            case = futures[future]
            results[case.name] = future.result()
            print(f"{case.name}: {results[case.name]['outcome']}", flush=True)
            # Save progress after every finished case, not only at campaign end.
            write_json(output / 'progress.json', [results[item.name] for item in cases if item.name in results])
    ordered = [results[case.name] for case in cases]
    if provenance()['fingerprint'] != origin['fingerprint']:
        raise RuntimeError('source inputs changed during campaign; results cannot be claimed to share one source fingerprint')
    report = dict(schema=SCHEMA, provenance=origin, model_limits=MODEL_LIMITS, results=ordered,
                  outcome_counts=dict(Counter(item['outcome'] for item in ordered)),
                  diagnostic_groups=diagnostic_groups(ordered),
                  harness_complete=all(item['outcome'] not in ('harness_error', 'worker_error') for item in ordered))
    write_json(output / 'campaign.json', report)
    write_report(output, report)
    return report


def diagnostic_groups(results):
    """Group observable endpoints, without asserting a common root cause."""
    groups = {}
    for item in results:
        raw = item.get('raw', {})
        phases = raw.get('phases', [])
        phase = phases[-1] if phases else 'no_phase'
        signature = f"{item['outcome']} / {phase}"
        entry = groups.setdefault(signature, dict(outcome=item['outcome'], terminal_phase=phase, cases=[]))
        entry['cases'].append(item['case']['name'])
    for entry in groups.values():
        entry['followup'] = (
            'Resolve offline execution/setup or extend the observation before drawing a vehicle conclusion.'
            if entry['outcome'] in ('harness_error', 'worker_error', 'runtime_error', 'timeout', 'incomplete') else
            'Compare this phase in KSP using contact speed, accepted-command health, alignment, fuel and clearance telemetry. '
            'The no-fuel case is an offline negative control, not a recommended flight test.'
        )
    return list(groups.values())


def fmt(value):
    if value is None or value == '':
        return '—'
    if isinstance(value, (int, float)):
        return f'{value:,.2f}'
    return html.escape(str(value))


def write_report(output, report):
    rows, cards, markdown = [], [], []
    counts = report['outcome_counts']
    palette = {'landed': 'var(--success, #56c9a1)', 'mission_complete': 'var(--info, #7bb9ec)',
               'model_boundary': 'var(--info, #7bb9ec)',
               'mission_abort': 'var(--warning, #e5ba68)', 'impact': 'var(--destructive, #ed7979)'}
    # Horizontal bars compare simulated duration, not probability of success.
    durations = [item.get('raw', {}).get('final_ut', 0) or 0 for item in report['results']]
    maximum = max([1] + durations)
    bars = []
    for index, item in enumerate(report['results']):
        name = item['case']['name']
        outcome = item['outcome']
        raw = item.get('raw', {})
        color = palette.get(outcome, 'var(--muted-foreground, #9aa8b8)')
        y = 26 + index * 29
        bars.append(f'<text x="0" y="{y+12}">{html.escape(name)}</text><rect x="175" y="{y}" width="{max(2, 390*durations[index]/maximum):.1f}" height="17" rx="3" fill="{color}"><title>{html.escape(outcome)}: {durations[index]:.2f} simulated seconds</title></rect><text x="575" y="{y+12}">{durations[index]:.0f}s</text>')
        reason = raw.get('reason', item.get('error', ''))
        first = item.get('first_failure')
        first_text = f"{first['event']} at {float(first['ut']):.2f}s" if first else 'No recorded failure event'
        rows.append(f'<tr><td><a href="#{name}">{name}</a></td><td>{outcome}</td><td>{fmt(raw.get("final_liquid_fuel_units"))}</td><td>{fmt(raw.get("final_surface_speed_m_s"))}</td><td>{fmt(raw.get("minimum_clearance_m"))}</td></tr>')
        paths = ' · '.join(f'<a href="{name}/{file}">{label}</a>' for file, label in
                           [('case.json', 'Inputs'), ('result.json', 'Result'), ('flight.csv', 'Samples'), ('events.csv', 'Events'), ('worker.log', 'Worker log')])
        evidence = dict(inputs=item['case'], first_failure=first, first_warning=item.get('first_warning'),
                        command_health=item.get('command_health'), phase_transitions=item.get('phase_transitions'),
                        contact_before_velocity_clamp=item.get('last_contact'), terminal_sample=item.get('terminal_sample'))
        cards.append(f'<details id="{name}"><summary>{name} · {outcome}</summary><p>{html.escape(item["case"]["description"])}</p><p>{html.escape(reason)}</p><p>{html.escape(first_text)}</p><p>{paths}</p><pre>{html.escape(json.dumps(clean_json(evidence), indent=2))}</pre></details>')
        markdown.append(f'| {name} | {outcome} | {fmt(raw.get("final_liquid_fuel_units"))} | {fmt(raw.get("final_surface_speed_m_s"))} | {reason.replace(chr(10), " ").replace("|", "/")} |')
    chart_height = 38 + len(durations) * 29
    grouped = ''.join(f'<li><b>{html.escape(group["outcome"])} / {html.escape(group["terminal_phase"])}</b>: '
                      f'{html.escape(", ".join(group["cases"]))}. {html.escape(group["followup"])}</li>'
                      for group in report.get('diagnostic_groups', []))
    document = f'''<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>POS5 robustness campaign</title>
<style>:root{{font-family:var(--font-sans,system-ui);color:var(--foreground,#dce6ed);color-scheme:dark}}body{{margin:0}}p,li{{line-height:1.5}}h1{{font-size:1.4rem}}h2{{font-size:1.1rem}}a{{color:var(--info,#8cc9f5)}}svg{{width:100%;height:{chart_height}px}}svg text{{font-size:12px;fill:currentColor}}table{{width:100%;border-collapse:collapse;font-size:.85rem}}th,td{{text-align:left;padding:9px;border-bottom:1px solid var(--border,#34414d)}}details{{margin:12px 0;padding:16px;background:var(--card,#14202c);border-radius:var(--radius,10px)}}summary{{cursor:pointer}}pre{{white-space:pre-wrap;overflow-wrap:anywhere;font-size:12px}}.table{{overflow:auto}}small{{color:var(--muted-foreground,#a9b7c4)}}</style>
<h1>POS5 robustness campaign</h1><p>Real mission source · 2,000 IPU · 0.02 s physics · Minmus</p>
<p>{html.escape(' · '.join(f'{key}: {value}' for key,value in counts.items()))}</p>
<h2>Simulated duration by case</h2><small>Bar color indicates the recorded outcome. Longer duration does not imply better performance.</small>
<svg viewBox="0 0 650 {chart_height}" role="img" aria-label="Simulated duration and outcome by case">{''.join(bars)}</svg>
<div class="table"><table><thead><tr><th>Case</th><th>Outcome</th><th>Final LF units</th><th>Final speed m/s</th><th>Min clearance m</th></tr></thead><tbody>{''.join(rows)}</tbody></table></div>
<p>Final speeds are after the contact model response. Inspect contact velocities below for impact evidence. Minimum clearance may be negative on the tick that detects contact.</p>
<h2>Observed endpoint groups and follow-up</h2><ul>{grouped}</ul>
<h2>Evidence and diagnostics</h2><p>Warnings mark possible precursors, not proven causes. Command-health counts are samples of cached telemetry, not independent accepted commands. Mission completion without modeled LANDED status is labeled separately.</p>{''.join(cards)}
<h2>Model boundaries</h2><ul>{''.join(f'<li>{html.escape(item)}</li>' for item in report['model_limits'])}</ul><small>Source fingerprint: {report['provenance']['fingerprint']}</small></html>'''
    (output / 'report.html').write_text(document)
    (output / 'report.md').write_text('# POS5 robustness campaign\n\nOffline approximation; KSP remains authoritative.\n\n'
        '| Case | Outcome | Final LF units | Final speed m/s | Reason |\n|---|---|---:|---:|---|\n' + '\n'.join(markdown) + '\n\n'
        + '\n'.join('- '+item for item in MODEL_LIMITS) + '\n')


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--preset', choices=['smoke', 'standard'], default='standard')
    parser.add_argument('--output', type=Path, default=REPOSITORY_ROOT / 'tools/pos_sim/results/robustness')
    parser.add_argument('--random-cases', type=int, default=0)
    parser.add_argument('--seed', type=int, default=42)
    parser.add_argument('--case', action='append', help='select a generated case by name; repeatable')
    parser.add_argument('--replay', type=Path, help='rerun one saved case.json into a fresh output directory')
    parser.add_argument('--jobs', type=int, default=1, help='independent worker processes; each retains the normal physics tick')
    parser.add_argument('--timeout', type=float, default=240, help='wall-clock seconds per case, followed by up to 15 s evidence-flush grace')
    parser.add_argument('--resume', action='store_true', help='reuse matching results; rejects changed inputs, source or deadlines')
    parser.add_argument('--list', action='store_true', help='print cases without executing them')
    parser.add_argument('--worker', type=Path, help=argparse.SUPPRESS)
    args = parser.parse_args(argv)
    if args.worker:
        return worker(args.worker)
    if args.random_cases < 0:
        parser.error('--random-cases must be nonnegative')
    try:
        cases = [CampaignCase.from_dict(json.loads(args.replay.read_text())['case'])] if args.replay else make_cases(args.preset, args.random_cases, args.seed)
        if args.case:
            unknown = set(args.case) - {case.name for case in cases}
            if unknown:
                parser.error('unknown case(s): ' + ', '.join(sorted(unknown)))
            cases = [case for case in cases if case.name in args.case]
        if args.list:
            print(json.dumps([asdict(case) for case in cases], indent=2))
            return 0
        report = campaign(cases, args.output, args.timeout, args.jobs, args.resume)
    except (ValueError, OSError, KeyError, TypeError) as exc:
        parser.error(str(exc))
    print(f'Report: {args.output.resolve() / "report.html"}')
    return 0 if report['harness_complete'] else 2


if __name__ == '__main__':
    raise SystemExit(main())
