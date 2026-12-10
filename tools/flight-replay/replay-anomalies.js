// Anomaly finder: scan a flight log for sustained control, energy, saturation
// and ground-contact problems. Pure functions; node --test covers them.
// The thresholds are review aids, not flight limits.
import { raw, activeBankCommand, bankSign, SENTINEL, humanize } from './replay-analysis.js';

const val = (row, key) => { const v = raw(row, key); return Math.abs(v) >= SENTINEL ? NaN : v; };
const truthy = value => /^(true|1)$/i.test(String(value ?? ''));
const airborne = row => /^(flying|sub_orbital|orbiting|escaping)$/i.test(String(row?.vessel_status || ''));
const surface = row => /^(landed|splashed|prelaunch)$/i.test(String(row?.vessel_status || ''));
const aoaSteering = row => /aoa/i.test(row.steering_mode || '');
const flyingInAir = row => airborne(row) && val(row, 'dynamic_pressure') * 101.325 >= 1;
const wrap = angle => ((angle + 540) % 360) - 180;
const aoaCommand = row => { const smooth = val(row, 'smooth_aoa'); return Number.isFinite(smooth) && smooth !== 0 ? smooth : val(row, 'aoa_target'); };
export const aoaError = row => flyingInAir(row) && aoaSteering(row) && val(row, 'aoa_target') !== 0 ? val(row, 'aoa_actual') - aoaCommand(row) : NaN;
export const bankError = (row, sign) => flyingInAir(row) && aoaSteering(row) ? wrap(sign * val(row, 'roll') - activeBankCommand(row)) : NaN;

// Intervals where `test` keeps returning a finite severity for at least
// `seconds`. Drop-outs shorter than `merge` do not split an interval.
export function sustained(rows, clock, test, seconds, merge = 1.5) {
  const found = [];
  let open = null;
  const close = () => {
    if (open && clock[open.last] - clock[open.first] >= seconds) found.push(open);
    open = null;
  };
  for (let i = 0; i < rows.length; i++) {
    const value = test(rows[i], i);
    // A long logging gap ends an interval: nothing is known inside it.
    if (open && clock[i] - clock[open.last] > Math.max(merge, 3)) close();
    if (!Number.isFinite(value)) continue;
    if (!open) open = { first: i, last: i, peak: value, peakIndex: i };
    open.last = i;
    if (Math.abs(value) > Math.abs(open.peak)) { open.peak = value; open.peakIndex = i; }
  }
  close();
  return found;
}

// Repeated swings: at least `halves` consecutive reversals, each at least
// `swing` units and no longer than `halfPeriod` seconds.
export function oscillations(values, clock, { swing, halfPeriod, halves = 4 }) {
  const turns = [];
  let direction = 0, low = -1, high = -1;
  for (let i = 0; i < values.length; i++) {
    const v = values[i];
    if (!Number.isFinite(v)) { direction = 0; low = high = -1; if (turns.at(-1) !== null) turns.push(null); continue; }
    if (low < 0) { low = high = i; continue; }
    if (v > values[high]) high = i;
    if (v < values[low]) low = i;
    if (direction >= 0 && values[high] - v >= swing) { turns.push(high); direction = -1; low = i; }
    else if (direction <= 0 && v - values[low] >= swing) { turns.push(low); direction = 1; high = i; }
  }
  turns.push(null);
  const found = [];
  let run = [];
  const flush = () => {
    if (run.length > halves) {
      const amplitudes = run.slice(1).map((index, n) => Math.abs(values[index] - values[run[n]]));
      found.push({ first: run[0], last: run.at(-1), peak: Math.max(...amplitudes), halves: run.length - 1 });
    }
    run = [];
  };
  for (const turn of turns) {
    if (turn === null) { flush(); continue; }
    const previous = run.at(-1);
    if (previous !== undefined && (clock[turn] - clock[previous] > halfPeriod || Math.abs(values[turn] - values[previous]) < swing)) flush();
    run.push(turn);
  }
  return found;
}

export const ANOMALY_TYPES = {
  'aoa-tracking': 'AoA tracking loss', 'bank-tracking': 'Bank tracking loss', 'bank-oscillation': 'Bank oscillation',
  'aoa-oscillation': 'AoA oscillation', 'energy-short': 'Energy shortfall', 'energy-high': 'Energy surplus',
  saturation: 'Steering saturation', sink: 'High sink near ground', terrain: 'Terrain pull-up', envelope: 'Envelope upset',
  touchdown: 'Hard touchdown', bounce: 'Bounce', 'go-around': 'Go-around', gap: 'Telemetry gap',
};

export function findAnomalies(rows, clock) {
  const found = [];
  if (rows.length < 2) return found;
  const sign = bankSign(rows);
  const add = (type, level, first, last, detail) => found.push({ type, level, label: ANOMALY_TYPES[type], start: clock[first], end: clock[last], index: first, detail });
  const spans = (type, test, seconds, level, detail, merge) => {
    for (const s of sustained(rows, clock, test, seconds, merge)) add(type, typeof level === 'function' ? level(s) : level, s.first, s.last, detail(s, clock[s.last] - clock[s.first]));
  };
  const above = (value, limit) => Math.abs(value) > limit ? value : NaN;

  spans('aoa-tracking', row => above(aoaError(row), 5), 3, s => Math.abs(s.peak) > 12 ? 'warning' : 'caution',
    (s, t) => `up to ${Math.abs(s.peak).toFixed(1)}° off command for ${t.toFixed(0)} s`);
  spans('bank-tracking', row => above(bankError(row, sign), 20), 4, s => Math.abs(s.peak) > 45 ? 'warning' : 'caution',
    (s, t) => `up to ${Math.abs(s.peak).toFixed(0)}° off command for ${t.toFixed(0)} s`);

  for (const [type, values, options] of [
    ['bank-oscillation', rows.map(row => bankError(row, sign)), { swing: 10, halfPeriod: 15 }],
    ['aoa-oscillation', rows.map(aoaError), { swing: 4, halfPeriod: 8 }],
  ]) for (const s of oscillations(values, clock, options)) add(type, s.peak > options.swing * 3 ? 'warning' : 'caution', s.first, s.last, `${s.halves} swings, up to ${s.peak.toFixed(0)}° peak to peak`);

  const terminalLate = row => airborne(row) && /base|final/i.test(row.terminal_phase || '');
  spans('energy-short', row => { const m = val(row, 'terminal_energy_margin'); return terminalLate(row) && m < -300 ? m : NaN; }, 8,
    s => s.peak < -1000 ? 'warning' : 'caution', s => `TEAM energy margin down to ${s.peak.toFixed(0)} m`);
  const entryPct = row => airborne(row) && val(row, 'entry_energy_reference') > 0 && !/base|final|downwind|intercept|reposition/i.test(row.terminal_phase || '') ? -100 * val(row, 'entry_energy_error') : NaN;
  spans('energy-short', row => { const p = entryPct(row); return p < -4 ? p : NaN; }, 20, 'caution', s => `entry energy ${Math.abs(s.peak).toFixed(1)}% below reference`);
  spans('energy-high', row => { const p = entryPct(row); return p > 6 ? p : NaN; }, 30, 'caution', s => `entry energy ${s.peak.toFixed(1)}% above reference`);

  const flag = key => row => airborne(row) && truthy(row[key]) ? 1 : NaN;
  spans('saturation', flag('terminal_pitch_saturated'), 3, 'caution', (s, t) => `terminal pitch command saturated for ${t.toFixed(0)} s`);
  spans('saturation', flag('pdi_saturated'), 3, 'caution', (s, t) => `PDI thrust solution saturated for ${t.toFixed(0)} s`);
  spans('saturation', row => {
    const limit = val(row, 'envelope_max_aoa'), target = val(row, 'aoa_target');
    return flyingInAir(row) && aoaSteering(row) && limit > 0 && target >= limit - .05 ? target : NaN;
  }, 6, 'caution', (s, t) => `AoA command held at the ${s.peak.toFixed(0)}° limit for ${t.toFixed(0)} s`);
  spans('saturation', row => {
    const command = val(row, 'throttle_command'), actual = val(row, 'throttle_actual');
    return airborne(row) && command - actual > .25 ? command - actual : NaN;
  }, 5, 'caution', (s, t) => `throttle ${(s.peak * 100).toFixed(0)}% short of command for ${t.toFixed(0)} s`);

  spans('sink', row => {
    const height = val(row, 'radar_altitude'), sink = -val(row, 'vertical_speed');
    return airborne(row) && height < 150 && sink > Math.max(8, height / 8) ? sink : NaN;
  }, 1, 'warning', s => `${s.peak.toFixed(0)} m/s sink at ${val(rows[s.peakIndex], 'radar_altitude').toFixed(0)} m above ground`);
  spans('terrain', row => truthy(row.gpws_pullup_active) ? 1 : NaN, 0, 'warning', (s, t) => `GPWS pull-up for ${t.toFixed(1)} s`);
  spans('envelope', row => /upset/i.test(row.envelope_state || '') ? 1 : NaN, 0, 'warning', (s, t) => `${humanize(rows[s.first].envelope_state)} for ${t.toFixed(1)} s`);

  let lastTouch = -Infinity, reason = '';
  for (let i = 1; i < rows.length; i++) {
    const a = rows[i - 1], b = rows[i];
    if (airborne(a) && surface(b)) {
      const sink = -Math.min(val(a, 'vertical_speed'), val(b, 'vertical_speed'));
      if (sink > 4) add('touchdown', sink > 8 ? 'warning' : 'caution', i, i, `${sink.toFixed(1)} m/s sink`);
      lastTouch = i;
    }
    if (surface(a) && airborne(b) && lastTouch >= 0 && clock[i] - clock[lastTouch] < 10) add('bounce', 'caution', lastTouch, i, `airborne again for contact at ${clock[lastTouch].toFixed(0)} s`);
    const next = String(b.terminal_go_around_reason || '');
    if (next && next !== reason && !/^(none|inactive|0|false)$/i.test(next)) add('go-around', 'warning', i, i, humanize(next));
    reason = next;
    if (clock[i] - clock[i - 1] > 8 && flyingInAir(a) && flyingInAir(b) && val(a, 'altitude') < 30000) add('gap', 'caution', i - 1, i, `${(clock[i] - clock[i - 1]).toFixed(0)} s without a sample (warp, stall or low logging)`);
  }
  return found.sort((a, b) => a.start - b.start);
}
