// Time-domain interpolation shared by the moving aircraft and the rendered path.
// Shape-preserving Hermite slopes avoid adding altitude extrema between samples.
const value = (row, key) => row?.[key] === '' || row?.[key] == null ? NaN : Number(row[key]);
const angles = new Set(['heading', 'roll', 'longitude', 'bank_target', 'smooth_bank']);
const discrete = new Set(['schema', 'sample', 'session', 'rapiers_active', 'nervs_active', 'rapier_mode']);
const sameBody = (a, b) => String(a?.body || 'Kerbin').toLowerCase() === String(b?.body || 'Kerbin').toLowerCase();
const deltaAngle = (a, b) => ((b - a + 540) % 360 + 360) % 360 - 180;
export function replayClock(rows) {
  if (!rows.length) return [];
  const key = rows.every(row => Number.isFinite(value(row, 'ut'))) ? 'ut' : 'mission_time';
  const first = value(rows[0], key);
  if (!Number.isFinite(first)) throw new Error('This CSV needs numeric UT or mission_time timestamps.');
  const clock = rows.map(row => value(row, key) - first);
  if (clock.some((time, i) => !Number.isFinite(time) || (i && time < clock[i - 1]))) {
    throw new Error('Replay timestamps run backwards. Choose one chronological flight CSV.');
  }
  return clock;
}
export function intervalAt(clock, time) {
  let lo = 0, hi = clock.length;
  while (lo < hi) { const middle = (lo + hi) >>> 1; if (clock[middle] <= time) lo = middle + 1; else hi = middle; }
  return Math.max(0, lo - 1);
}
function tangent(leftSlope, rightSlope, leftSpan, rightSpan) {
  if (leftSlope * rightSlope <= 0) return 0;
  const w1 = 2 * rightSpan + leftSpan, w2 = rightSpan + 2 * leftSpan;
  return (w1 + w2) / (w1 / leftSlope + w2 / rightSlope);
}
export function interpolateRow(rows, clock, index, fraction) {
  const a = rows[index], b = rows[index + 1];
  if (!b || !sameBody(a, b) || clock[index + 1] <= clock[index]) return { ...a };
  const t = Math.max(0, Math.min(1, fraction));
  if (t === 1) return { ...b };
  const result = { ...a }, span = clock[index + 1] - clock[index];
  for (const key of Object.keys(a)) {
    const av = value(a, key), bv = value(b, key);
    if (!Number.isFinite(av) || !Number.isFinite(bv) || discrete.has(key)) continue;
    if (angles.has(key)) { result[key] = av + deltaAngle(av, bv) * t; continue; }
    const slope = (bv - av) / span;
    let ma = slope, mb = slope;
    const previous = rows[index - 1], next = rows[index + 2];
    const previousValue = value(previous, key), nextValue = value(next, key);
    if (previous && sameBody(previous, a) && Number.isFinite(previousValue) && clock[index] > clock[index - 1]) {
      const previousSpan = clock[index] - clock[index - 1];
      ma = tangent((av - previousValue) / previousSpan, slope, previousSpan, span);
    }
    if (next && sameBody(b, next) && Number.isFinite(nextValue) && clock[index + 2] > clock[index + 1]) {
      const nextSpan = clock[index + 2] - clock[index + 1];
      mb = tangent(slope, (nextValue - bv) / nextSpan, span, nextSpan);
    }
    result[key] = (2*t**3 - 3*t*t + 1)*av + (t**3 - 2*t*t + t)*span*ma + (-2*t**3 + 3*t*t)*bv + (t**3 - t*t)*span*mb;
  }
  return result;
}
export function sampleAt(rows, clock, time, smooth = true) {
  const index = intervalAt(clock, time);
  const span = (clock[index + 1] ?? clock[index]) - clock[index];
  const fraction = span > 0 ? (time - clock[index]) / span : 0;
  return { index, fraction, gap: span, row: smooth ? interpolateRow(rows, clock, index, fraction) : rows[index] };
}
