// Flight comparison: line up other flights with the loaded one by time, event,
// phase or distance to the runway, and resample them onto the loaded clock.
// Pure functions; node --test covers them.
import { raw, segments } from './replay-analysis.js';
import { intervalAt } from './replay-timing.js';
import { findAnomalies } from './replay-anomalies.js';

const airborne = row => /^(flying|sub_orbital|orbiting|escaping)$/i.test(String(row?.vessel_status || ''));
const surface = row => /^(landed|splashed|prelaunch)$/i.test(String(row?.vessel_status || ''));
const RADII = { moho: 250000, eve: 700000, gilly: 13000, kerbin: 600000, mun: 200000, minmus: 60000, duna: 320000, ike: 130000,
  dres: 138000, jool: 6000000, laythe: 500000, vall: 300000, tylo: 600000, bop: 65000, pol: 44000, eeloo: 210000 };
const radius = row => RADII[String(row?.body || 'kerbin').toLowerCase()] || 600000;

export function touchdownIndex(rows) {
  for (let i = rows.length - 1; i > 0; i--) if (airborne(rows[i - 1]) && surface(rows[i])) return i;
  return -1;
}
function liftoffIndex(rows) {
  for (let i = 1; i < rows.length; i++) if (surface(rows[i - 1]) && airborne(rows[i])) return i;
  return -1;
}

// Great-circle metres from a sample to the runway start logged in `reference`.
export function runwayDistance(row, reference) {
  const target = [raw(reference, 'runway_start_latitude'), raw(reference, 'runway_start_longitude')];
  const here = [raw(row, 'latitude'), raw(row, 'longitude')];
  if (![...target, ...here].every(Number.isFinite) || (!target[0] && !target[1])) return NaN;
  const rad = Math.PI / 180, [a, b] = here, [c, d] = target;
  const h = Math.sin((c - a) * rad / 2) ** 2 + Math.cos(a * rad) * Math.cos(c * rad) * Math.sin((d - b) * rad / 2) ** 2;
  return 2 * radius(row) * Math.asin(Math.min(1, Math.sqrt(h)));
}
export const runwayReference = rows => rows.find(row => Number.isFinite(raw(row, 'runway_start_latitude')) && (raw(row, 'runway_start_latitude') || raw(row, 'runway_start_longitude')));

// The final approach: from the last point farther than `from` metres out to the
// touchdown (or end), where distance to the runway mostly decreases.
function approach(rows, reference, from = 60000) {
  const end = touchdownIndex(rows) >= 0 ? touchdownIndex(rows) : rows.length - 1;
  let start = end;
  while (start > 0 && runwayDistance(rows[start - 1], reference) <= from) start--;
  return [start, end];
}

export const ALIGNMENTS = [
  ['touchdown', 'Touchdown'], ['runway', 'Distance to runway'], ['phase', 'Phase start'], ['liftoff', 'Liftoff'], ['start', 'Log start'],
];

// Returns { map: main time -> other time (NaN where there is nothing to
// compare), note } for the chosen alignment.
export function alignFlight(main, other, mode, phase = '') {
  const shift = (mainTime, otherTime, note) => {
    const offset = otherTime - mainTime;
    return { offset, note, map: time => { const t = time + offset; return t >= -.001 && t <= other.clock.at(-1) + .001 ? t : NaN; } };
  };
  const missing = note => ({ note, map: () => NaN });
  if (mode === 'touchdown' || mode === 'liftoff') {
    const find = mode === 'touchdown' ? touchdownIndex : liftoffIndex;
    const a = find(main.rows), b = find(other.rows);
    return a < 0 || b < 0 ? missing(`no ${mode} in ${a < 0 ? 'this flight' : 'the other flight'}`) : shift(main.clock[a], other.clock[b], `aligned at ${mode}`);
  }
  if (mode === 'phase') {
    const find = flight => segments(flight.rows, flight.clock).find(s => s.label === phase);
    const a = find(main), b = find(other);
    return !a || !b ? missing(`phase ${phase || '?'} is not in both flights`) : shift(a.start, b.start, `aligned at the start of ${phase}`);
  }
  if (mode === 'runway') {
    const reference = runwayReference(main.rows);
    const theirs = runwayReference(other.rows);
    if (!reference || !theirs) return missing('no runway in both flights');
    const [a0, a1] = approach(main.rows, reference), [b0, b1] = approach(other.rows, theirs);
    // A monotonically decreasing distance table keeps the lookup unambiguous
    // through holding turns: only new closest points are kept.
    const table = [];
    let closest = Infinity;
    for (let i = b0; i <= b1; i++) {
      const d = runwayDistance(other.rows[i], theirs);
      if (d < closest) { closest = d; table.push([d, other.clock[i]]); }
    }
    const first = main.clock[a0], last = main.clock[a1];
    return { note: 'aligned by distance to the runway start (final 60 km)', map: time => {
      if (time < first || time > last || !table.length) return NaN;
      const d = runwayDistance(main.rows[intervalAt(main.clock, time)], reference);
      if (!(d <= table[0][0]) || d < table.at(-1)[0]) return NaN;
      let lo = 0, hi = table.length - 1;
      while (hi - lo > 1) { const mid = (lo + hi) >> 1; if (table[mid][0] >= d) lo = mid; else hi = mid; }
      const [d0, t0] = table[lo], [d1, t1] = table[hi];
      return d0 === d1 ? t0 : t0 + (t1 - t0) * (d0 - d) / (d0 - d1);
    } };
  }
  return shift(0, 0, 'aligned at log start');
}

// The other flight's values on the main flight's clock, for the graphs.
export function resample(mainClock, otherClock, values, map) {
  const out = new Float64Array(mainClock.length).fill(NaN);
  for (let i = 0; i < mainClock.length; i++) {
    const t = map(mainClock[i]); if (!Number.isFinite(t)) continue;
    const j = intervalAt(otherClock, t), a = values[j], b = values[j + 1];
    const span = (otherClock[j + 1] ?? otherClock[j]) - otherClock[j];
    out[i] = Number.isFinite(b) && span > 0 ? a + (b - a) * Math.min(1, Math.max(0, (t - otherClock[j]) / span)) : a;
  }
  return out;
}

export function flightStats(rows, clock) {
  const peak = (key, pick = Math.max, filter = airborne) => {
    let best = NaN;
    for (const row of rows) { const v = raw(row, key); if (Number.isFinite(v) && Math.abs(v) < 9e5 && filter(row)) best = Number.isNaN(best) ? v : pick(best, v); }
    return best;
  };
  const touch = touchdownIndex(rows), reference = runwayReference(rows);
  const at = key => touch < 0 ? NaN : raw(rows[touch], key);
  return {
    'Duration s': clock.at(-1),
    'Max altitude m': peak('altitude'),
    'Max q kPa': peak('dynamic_pressure') * 101.325,
    'Touchdown sink m/s': touch < 0 ? NaN : -Math.min(raw(rows[touch], 'vertical_speed'), raw(rows[touch - 1], 'vertical_speed')),
    'Touchdown speed m/s': at('surface_speed'),
    'Touchdown pitch °': at('pitch'),
    'Touchdown bank °': at('roll'),
    'Touchdown from runway start m': touch < 0 || !reference ? NaN : runwayDistance(rows[touch], reference),
    'Final fuel (LF)': raw(rows.at(-1), 'terminal_liquid_fuel'),
    'Anomalies': findAnomalies(rows, clock).filter(a => a.type !== 'gap').length,
  };
}
