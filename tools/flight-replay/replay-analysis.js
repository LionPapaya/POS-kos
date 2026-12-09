// Flight analysis for the replay: chartable series, phase segments, key
// moments, event classification and a plain-language situation readout.
// Pure functions only (no DOM / Three.js) so node --test covers them.
import { intervalAt } from './replay-timing.js';

// Inactive POS subsystems log 999999 / 1e6 clearance placeholders. Plotting
// them would flatten every real value, so they become gaps.
export const SENTINEL = 9e5;
const G0 = 9.80665;
export const SURFACE_GRAVITY = { moho: 2.7, eve: 16.7, gilly: .049, kerbin: 9.81, mun: 1.63, minmus: .491, duna: 2.94, ike: 1.1,
  dres: 1.13, jool: 7.85, laythe: 7.85, vall: 2.31, tylo: 7.85, bop: .589, pol: .373, eeloo: 1.69 };
const bodyGravity = name => SURFACE_GRAVITY[String(name || 'kerbin').trim().toLowerCase()] ?? 9.81;

export const raw = (row, key) => row?.[key] === '' || row?.[key] == null ? NaN : Number(row[key]);
const val = (row, key) => { const v = raw(row, key); return Math.abs(v) >= SENTINEL ? NaN : v; };
const truthy = value => /^(true|1)$/i.test(String(value ?? ''));
const has = (row, key) => Number.isFinite(val(row, key));
const fmt = (value, digits = 0) => Number.isFinite(value) ? value.toLocaleString(undefined, { maximumFractionDigits: digits, minimumFractionDigits: digits }) : '—';
const signed = (value, digits = 0) => Number.isFinite(value) ? (value > 0 ? '+' : value < 0 ? '−' : '') + fmt(Math.abs(value), digits) : '—';
const distance = metres => !Number.isFinite(metres) ? '—' : Math.abs(metres) >= 10000 ? `${fmt(metres / 1000, 1)} km` : Math.abs(metres) >= 1000 ? `${fmt(metres / 1000, 2)} km` : `${fmt(metres)} m`;
export const humanize = key => String(key ?? '').replace(/^_/, '').replaceAll('_', ' ').replace(/\s+/g, ' ').trim().replace(/^\w/, c => c.toUpperCase());
const isAirborne = row => /^(flying|sub_orbital|orbiting|escaping)$/i.test(String(row?.vessel_status || ''));
const isSurface = row => /^(landed|prelaunch|splashed)$/i.test(String(row?.vessel_status || ''));
const inactive = value => value == null || value === '' || /^(inactive|none|off|0|false)$/i.test(String(value));

// ---------------------------------------------------------------- units ----
const UNITS = [
  [/(^|_)(altitude|clearance|distance|track|range|apoapsis|periapsis|height)(_|$)/, 'm'],
  [/stopping_distance|target_distance|remaining_distance/, 'm'],
  [/(^|_)(speed|vs|airspeed)(_|$)|vertical_speed|velocity_error|relative_speed|_dv$/, 'm/s'],
  [/^acceleration_|_acceleration$|vertical_margin/, 'm/s²'],
  [/(^|_)(aoa|pitch|roll|bank|heading|latitude|longitude|inclination)(_|$)|heading_error|plane_error|alignment_error|attitude_error/, '°'],
  [/(^|_)(tgo|time|timer|age|eta|dt)(_|$)|time_to_interface/, 's'],
  [/^thrust$/, 'kN'], [/^mass$|final_mass/, 't'], [/^dynamic_pressure$/, 'atm'], [/^_g_load$/, 'g'],
  [/^_q_kpa$/, 'kPa'], [/^mach$/, 'M'], [/throttle|fraction|_output$/, ''],
];
export function unitFor(key) {
  for (const [pattern, unit] of UNITS) if (pattern.test(key)) return unit;
  return '';
}

// ------------------------------------------------------- series building ---
const CATEGORICAL_HINT = /^(step|substep|program|body|vessel_status|dap_mode|steering_mode|rapier_mode|envelope_state|envelope_regime|gpws_state|terminal_phase|terminal_side|terminal_profile_region|terminal_go_around_reason|vacuum_phase|vacuum_ascent_phase|rendezvous_phase|entry_turn_side)$/;
const IGNORED = new Set(['schema', 'session', 'ut', 'mission_time', 'sample']);
const BOOLEAN = /^(true|false|True|False)$/;

// Group names make the variable picker scannable on 200-column logs.
export function variableGroup(key) {
  if (key.startsWith('_')) return 'Derived';
  const prefix = key.split('_')[0];
  const known = { terminal: 'Terminal / TEAM', landing: 'Terminal / TEAM', entry: 'Entry', gpws: 'Terrain (GPWS)', envelope: 'Envelope', vacuum: 'Vacuum', pdi: 'Vacuum PDI',
    rendezvous: 'Rendezvous', aerostr: 'Steering', aoa: 'Steering', css: 'Control surfaces', runway: 'Runway', target: 'Target', smooth: 'Steering', base: 'Steering' };
  if (known[prefix]) return known[prefix];
  if (/^(latitude|longitude|altitude|radar_altitude|airspeed|surface_speed|vertical_speed|surface_velocity_|acceleration_|pitch|heading|roll|facing_|mach|dynamic_pressure)/.test(key)) return 'Flight state';
  if (/^(mass|thrust|throttle|rapier|nerv|wheel|rcs|sas)/.test(key)) return 'Propulsion & systems';
  return 'Other';
}

// POS logs every bank command with the opposite sign to the vessel roll.
// Checked on flights 522–543 (reentry + aerobrake): roll ≈ −bank_target,
// −smooth_bank, −entry_bank_command, −aoa_roll_command, −handback_*_bank.
// envelope_max_bank is a limit and entry_predictive_* banks are mixed, so
// they are not commands in the roll frame.
export const BANK_COMMAND_SIGN = -1;
export const isBankCommand = key => (/(^|_)bank(_|$)/.test(key) || key === 'aoa_roll_command') && !/^envelope_max_bank$|^entry_predictive_/.test(key);
// The rate-limited smooth_bank is what the DAP actually flies; bank_target
// is where it is heading. Fall back to bank_target on logs without it.
export const activeBankCommand = row => { const smooth = val(row, 'smooth_bank'); return Number.isFinite(smooth) && smooth !== 0 ? smooth : val(row, 'bank_target'); };
// Expect the POS convention; only a log that clearly uses the same sign
// for roll and command (older/foreign logs) switches it.
export function bankSign(rows) {
  let agree = 0, oppose = 0;
  for (const row of rows) {
    const target = activeBankCommand(row), roll = val(row, 'roll');
    if (!(Math.abs(target) > 5 && Math.abs(roll) > 3)) continue;
    if (Math.sign(target) === Math.sign(roll)) agree++; else oppose++;
  }
  return agree > 50 && agree > oppose * 3 ? -BANK_COMMAND_SIGN : BANK_COMMAND_SIGN;
}

const DERIVED = {
  _g_load: { label: 'G-load (|acceleration|)', unit: 'g', needs: ['acceleration_x'], fn: row => Math.hypot(val(row, 'acceleration_x'), val(row, 'acceleration_y'), val(row, 'acceleration_z')) / G0 },
  _q_kpa: { label: 'Dynamic pressure', unit: 'kPa', needs: ['dynamic_pressure'], fn: row => val(row, 'dynamic_pressure') * 101.325 },
  _aoa_error: { label: 'AoA error (actual − target)', unit: '°', needs: ['aoa_actual', 'aoa_target'],
    fn: row => /aoa/i.test(row.steering_mode || '') || val(row, 'aoa_target') !== 0 ? val(row, 'aoa_actual') - val(row, 'aoa_target') : NaN },
  _bank_flown: { label: 'Bank flown (roll in command sign)', unit: '°', needs: ['roll', 'bank_target'], fn: (row, ctx) => ctx.bankSign * val(row, 'roll') },
  _bank_error: { label: 'Bank error (flown − smooth command)', unit: '°', needs: ['roll', 'bank_target'], fn: (row, ctx) => {
    const command = activeBankCommand(row); if (!/aoa/i.test(row.steering_mode || '') && !command) return NaN;
    return ((ctx.bankSign * val(row, 'roll') - command + 540) % 360) - 180; } },
  _throttle_gap: { label: 'Throttle actual − command', unit: '', needs: ['throttle_actual', 'throttle_command'], fn: row => val(row, 'throttle_actual') - val(row, 'throttle_command') },
  _twr: { label: 'Thrust-to-weight (local g)', unit: '', needs: ['thrust', 'mass'], fn: row => val(row, 'thrust') / (val(row, 'mass') * bodyGravity(row.body)) },
  _vs_error: { label: 'Vertical speed − target', unit: 'm/s', needs: ['vertical_speed'], fn: row => {
    const target = ['landing_target_vs', 'terminal_target_vs', 'vacuum_target_vertical_speed'].map(key => val(row, key)).find(v => Number.isFinite(v) && v !== 0);
    return Number.isFinite(target) ? val(row, 'vertical_speed') - target : NaN; } },
  _altitude_error: { label: 'Altitude − TEAM target', unit: 'm', needs: ['terminal_target_altitude'], fn: row => inactive(row.terminal_phase) ? NaN : val(row, 'altitude') - val(row, 'terminal_target_altitude') },
  _entry_energy_pct: { label: 'Entry energy vs reference', unit: '%', needs: ['entry_energy_error'], fn: row => val(row, 'entry_energy_reference') ? -100 * val(row, 'entry_energy_error') : NaN },
  _time_to_ground: { label: 'Time to ground at current sink', unit: 's', needs: ['radar_altitude', 'vertical_speed'], fn: row => {
    const vs = val(row, 'vertical_speed'), h = val(row, 'radar_altitude');
    return isAirborne(row) && vs < -0.5 && h > 0 && h < 20000 ? Math.min(600, h / -vs) : NaN; } },
};

// Build every chartable series once per loaded log. Numeric columns that
// never change are dropped; text columns with a few states become lanes.
export function buildSeries(rows) {
  const series = new Map();
  if (!rows.length) return series;
  const keys = Object.keys(rows[0]);
  const ctx = { bankSign: bankSign(rows) };
  for (const key of keys) {
    if (IGNORED.has(key)) continue;
    const sample = rows.find(row => row[key] !== '' && row[key] != null)?.[key];
    if (sample == null) continue;
    const isBoolean = rows.every(row => row[key] === '' || BOOLEAN.test(row[key]));
    const allNumeric = !isBoolean && rows.every(row => row[key] === '' || row[key] == null || Number.isFinite(Number(row[key])));
    if (allNumeric && !CATEGORICAL_HINT.test(key)) {
      const values = new Float64Array(rows.length);
      let min = Infinity, max = -Infinity, numeric = 0;
      for (let i = 0; i < rows.length; i++) {
        const v = val(rows[i], key); values[i] = v;
        if (Number.isFinite(v)) { numeric++; if (v < min) min = v; if (v > max) max = v; }
      }
      if (!numeric) continue;
      if (max - min <= 1e-12) continue;
      series.set(key, { key, type: 'numeric', label: humanize(key), unit: unitFor(key), group: variableGroup(key), values, min, max });
    } else {
      const labels = [], codes = new Int16Array(rows.length);
      for (let i = 0; i < rows.length; i++) {
        let value = String(rows[i][key] ?? '');
        if (isBoolean) value = truthy(value) ? 'on' : value === '' ? '' : 'off';
        let code = labels.indexOf(value); if (code < 0) { code = labels.length; labels.push(value); }
        codes[i] = code;
      }
      if (labels.length < 2 || labels.length > 60) continue;
      series.set(key, { key, type: 'state', label: humanize(key), unit: '', group: variableGroup(key), codes, labels });
    }
  }
  for (const [key, spec] of Object.entries(DERIVED)) {
    if (!spec.needs.every(need => keys.includes(need))) continue;
    const values = new Float64Array(rows.length); let min = Infinity, max = -Infinity, count = 0;
    for (let i = 0; i < rows.length; i++) {
      const v = spec.fn(rows[i], ctx); values[i] = Number.isFinite(v) ? v : NaN;
      if (Number.isFinite(v)) { count++; if (v < min) min = v; if (v > max) max = v; }
    }
    if (count > 1 && max - min > 1e-12) series.set(key, { key, type: 'numeric', label: spec.label, unit: spec.unit, group: 'Derived', values, min, max, derived: true });
  }
  return series;
}

// ------------------------------------------------------------ presets ----
// A preset is one chart. Only the series a log actually contains are used.
export const CHART_PRESETS = [
  { id: 'altitude', title: 'Altitude & terrain', keys: ['altitude', 'radar_altitude', 'terminal_target_altitude', 'terminal_profile_altitude'] },
  { id: 'speed', title: 'Speed', keys: ['airspeed', 'surface_speed', 'entry_reference_speed'] },
  { id: 'vs', title: 'Vertical speed vs target', keys: ['vertical_speed', 'landing_target_vs', 'terminal_target_vs', 'vacuum_target_vertical_speed', 'terminal_profile_feedforward_vs'] },
  { id: 'aoa', title: 'Angle of attack tracking', keys: ['aoa_actual', 'aoa_target', 'smooth_aoa', 'envelope_max_aoa'] },
  { id: 'bank', title: 'Bank tracking', keys: ['roll', 'smooth_bank', 'bank_target', 'entry_bank_command'] },
  { id: 'pitch', title: 'Pitch', keys: ['pitch', 'base_pitch', 'aerostr_target_pitch', 'vacuum_ascent_target_pitch'] },
  { id: 'throttle', title: 'Throttle', keys: ['throttle_command', 'throttle_actual', 'terminal_throttle', 'vacuum_throttle', 'envelope_min_throttle'] },
  { id: 'propulsion', title: 'Thrust & TWR', keys: ['thrust', '_twr'] },
  { id: 'loads', title: 'Loads', keys: ['_q_kpa', 'mach', '_g_load'] },
  { id: 'gpws', title: 'Terrain clearance (GPWS)', keys: ['gpws_worst_clearance', 'gpws_required_clearance', 'gpws_clearance_margin'] },
  { id: 'entry-energy', title: 'Entry energy vs reference', keys: ['_entry_energy_pct'] },
  { id: 'entry-guidance', title: 'Entry guidance', keys: ['entry_heading_error', 'entry_bank_command', 'entry_lift_to_drag'] },
  { id: 'team-energy', title: 'TEAM energy', keys: ['terminal_energy_margin', 'terminal_profile_error'] },
  { id: 'team-geometry', title: 'Approach geometry', keys: ['terminal_cross_track', 'terminal_runway_heading_error', 'terminal_remaining_distance'] },
  { id: 'tracking-errors', title: 'Tracking errors', keys: ['_aoa_error', '_bank_error', '_vs_error'] },
  { id: 'surfaces', title: 'Control surface outputs', keys: ['css_pitch_output', 'css_yaw_output', 'css_roll_output'] },
  { id: 'vacuum', title: 'Vacuum landing', keys: ['vacuum_surface_clearance', 'vacuum_target_distance', 'vacuum_stopping_distance'] },
  { id: 'pdi', title: 'PDI solution', keys: ['pdi_tgo', 'pdi_position_error', 'pdi_velocity_error', 'pdi_vertical_margin'] },
  { id: 'vacuum-ascent', title: 'Vacuum ascent', keys: ['vacuum_ascent_predicted_apoapsis', 'vacuum_ascent_predicted_periapsis', 'vacuum_ascent_target_altitude'] },
  { id: 'rendezvous', title: 'Rendezvous', keys: ['rendezvous_target_distance', 'rendezvous_relative_speed'] },
  { id: 'modes', title: 'Modes & states', keys: ['step', 'terminal_phase', 'envelope_state', 'gpws_state', 'steering_mode', 'rapier_mode'] },
  { id: 'mass', title: 'Mass', keys: ['mass'] },
];
export function availablePresets(series) {
  return CHART_PRESETS.map(preset => ({ ...preset, keys: preset.keys.filter(key => series.has(key)) })).filter(preset => preset.keys.length);
}
const DEFAULT_PRESETS = {
  reentry: ['altitude', 'aoa', 'entry-energy', 'team-energy', 'vs'],
  aerobrake: ['altitude', 'aoa', 'bank', 'loads'],
  ascent: ['altitude', 'throttle', 'loads', 'pitch'],
  vacuum_landing: ['vacuum', 'vs', 'pdi', 'throttle'],
  vacuum_ascent: ['altitude', 'vacuum-ascent', 'pitch', 'throttle'],
};
export function defaultCharts(series, program = '') {
  const available = availablePresets(series);
  const wanted = DEFAULT_PRESETS[String(program).toLowerCase()] || ['altitude', 'speed', 'aoa', 'throttle'];
  const picked = wanted.map(id => available.find(preset => preset.id === id)).filter(Boolean).slice(0, 3);
  for (const preset of available) { if (picked.length >= 3) break; if (!picked.includes(preset)) picked.push(preset); }
  return picked.map(preset => ({ title: preset.title, keys: preset.keys.slice() }));
}

// ------------------------------------------------------- phase segments ---
export function segments(rows, clock, key = 'step') {
  const result = [];
  for (let i = 0; i < rows.length; i++) {
    const label = String(rows[i][key] || '');
    const last = result.at(-1);
    if (last && last.label === label) { last.end = clock[i + 1] ?? clock[i]; last.endIndex = i; continue; }
    if (last) last.end = clock[i];
    result.push({ label, start: clock[i], end: clock[i + 1] ?? clock[i], startIndex: i, endIndex: i });
  }
  return result;
}

// ------------------------------------------------------------- events -----
export function parseDetail(detail) {
  const text = String(detail ?? '');
  if (!text.includes('=')) return text ? [{ key: '', value: text }] : [];
  return text.split('|').map(part => { const at = part.indexOf('='); return at < 0 ? { key: '', value: part } : { key: part.slice(0, at), value: part.slice(at + 1) }; });
}
const TRACE = /(_sample|_prediction|_estimate|_refresh|_update|_model|_display_.*|_display|^status|_candidate)$|^substep$|^return_display|^entry_display|^ascent_display|^departure_plan_waypoint|^terminal_turn_far_sample|^aerobrake_prediction/;
const WARNING = /go_around|abort|fail|upset|pullup|escape|reject|warn|emergency|contingency|recovery_engine|saturation|overspeed|stall|terrain|collision|crash|flameout|dump|divert/;
const MODE = /^(dap_mode|steering_mode|envelope_state|gpws_state|terminal_phase|terminal_profile_region|terminal_propulsion_mode|step|maneuver_phase|pdi_phase|vacuum_ascent_phase|deorbit_mode_start|entry_display_mode)$|_phase$/;
export function classifyEvent(event) {
  const name = String(event?.event || '').toLowerCase();
  const detail = String(event?.detail || '').toLowerCase();
  if (name === 'gpws_state') return /value=(pullup|warning|caution)/.test(detail) ? 'warning' : 'mode';
  if (name === 'envelope_state') return /value=normal/.test(detail) ? 'mode' : 'warning';
  if (/(^|\|)active=(false|0)(\||$)/.test(detail)) return 'mode';
  if (WARNING.test(name) && !/_sample$/.test(name)) return 'warning';
  if (TRACE.test(name) || !name) return 'trace';
  if (MODE.test(name)) return 'mode';
  return 'decision';
}
// Merge consecutive repeats (e.g. 200 identical "status" lines) into one
// entry that remembers its first and last time and count.
export function condenseEvents(events, clockOf) {
  const out = [];
  for (const event of events) {
    const category = classifyEvent(event);
    const signature = `${event.event}|${category === 'trace' ? '' : String(event.detail || '').replace(/-?\d+(\.\d+)?(e[-+]?\d+)?/gi, '#')}`;
    const time = clockOf(event), last = out.at(-1);
    if (last && last.signature === signature) { last.count++; last.end = time; last.last = event; continue; }
    out.push({ event, last: event, signature, category, count: 1, time, end: time });
  }
  return out;
}

// ------------------------------------------------------- key moments ------
export function findMoments(rows, clock, events = [], clockOf = () => NaN) {
  const moments = [];
  const add = (index, kind, level, label, detail = '') => moments.push({ time: clock[index], index, kind, level, label, detail });
  const extreme = (key, pick, label, unit, digits, filter = () => true) => {
    let best = -1, bestValue = pick === 'max' ? -Infinity : Infinity;
    for (let i = 0; i < rows.length; i++) {
      const v = val(rows[i], key); if (!Number.isFinite(v) || !filter(rows[i])) continue;
      if (pick === 'max' ? v > bestValue : v < bestValue) { bestValue = v; best = i; }
    }
    if (best >= 0) add(best, 'extreme', 'info', label, `${fmt(bestValue, digits)} ${unit}`.trim());
    return best;
  };
  for (let i = 1; i < rows.length; i++) {
    const a = rows[i - 1], b = rows[i];
    if (isSurface(a) && isAirborne(b)) add(i, 'liftoff', 'good', 'Liftoff', `${fmt(val(b, 'surface_speed'))} m/s ground speed · pitch ${fmt(val(b, 'pitch'), 1)}°`);
    if (isAirborne(a) && isSurface(b)) {
      const sink = Math.min(val(a, 'vertical_speed'), val(b, 'vertical_speed'));
      const level = sink < -4 ? 'warning' : sink < -2.5 ? 'caution' : 'good';
      add(i, 'touchdown', level, 'Touchdown', `sink ${fmt(-sink, 1)} m/s · ${fmt(val(b, 'surface_speed'))} m/s ground speed · pitch ${fmt(val(b, 'pitch'), 1)}° · bank ${fmt(Math.abs(val(b, 'roll')), 1)}°`);
    }
    if (String(a.rapier_mode || '') && String(b.rapier_mode || '') && a.rapier_mode !== b.rapier_mode) add(i, 'engine', 'info', `RAPIER → ${humanize(b.rapier_mode)}`);
    if (a.nervs_active !== undefined && truthy(a.nervs_active) !== truthy(b.nervs_active)) add(i, 'engine', 'info', `NERVs ${truthy(b.nervs_active) ? 'on' : 'off'}`);
    if (truthy(b.gpws_pullup_active) && !truthy(a.gpws_pullup_active)) add(i, 'gpws', 'warning', 'GPWS pull-up', `clearance ${distance(val(b, 'gpws_worst_clearance'))} vs ${distance(val(b, 'gpws_required_clearance'))} required`);
    if (b.envelope_state && a.envelope_state !== b.envelope_state && !/normal/i.test(b.envelope_state)) add(i, 'envelope', /upset|pullup/i.test(b.envelope_state) ? 'warning' : 'caution', `Envelope: ${humanize(b.envelope_state)}`, b.envelope_regime ? `regime ${humanize(b.envelope_regime)}` : '');
    if (b.terminal_go_around_reason && b.terminal_go_around_reason !== a.terminal_go_around_reason && !inactive(b.terminal_go_around_reason)) add(i, 'go-around', 'warning', 'Go-around', humanize(b.terminal_go_around_reason));
    if (b.terminal_phase && a.terminal_phase !== b.terminal_phase && !inactive(b.terminal_phase)) add(i, 'phase', 'info', `TEAM ${humanize(b.terminal_phase)}`);
  }
  // Wheels stopped after the last touchdown.
  const lastTouch = moments.filter(m => m.kind === 'touchdown').at(-1);
  if (lastTouch) for (let i = lastTouch.index; i < rows.length; i++) if (isSurface(rows[i]) && val(rows[i], 'surface_speed') < 1) {
    add(i, 'stop', 'good', 'Stopped', `${fmt(clock[i] - lastTouch.time)} s after touchdown`); break;
  }
  const atmosphere = rows.some(row => val(row, 'dynamic_pressure') > .001);
  if (atmosphere) {
    extreme('dynamic_pressure', 'max', 'Max dynamic pressure', 'atm', 3, row => isAirborne(row));
    if (moments.at(-1)?.label === 'Max dynamic pressure') { const m = moments.at(-1); m.detail = `${fmt(val(rows[m.index], 'dynamic_pressure') * 101.325, 1)} kPa · Mach ${fmt(val(rows[m.index], 'mach'), 2)}`; }
    extreme('mach', 'max', 'Max Mach', '', 2, row => isAirborne(row) && val(row, 'dynamic_pressure') > .001);
  }
  let gBest = -1, gValue = 0;
  for (let i = 0; i < rows.length; i++) { const g = Math.hypot(val(rows[i], 'acceleration_x'), val(rows[i], 'acceleration_y'), val(rows[i], 'acceleration_z')) / G0; if (g > gValue && isAirborne(rows[i])) { gValue = g; gBest = i; } }
  if (gBest >= 0 && gValue > .5) add(gBest, 'extreme', gValue > 5 ? 'caution' : 'info', 'Peak acceleration', `${fmt(gValue, 2)} g`);
  extreme('gpws_clearance_margin', 'min', 'Lowest terrain margin', 'm', 0, row => !/inhibited/i.test(row.gpws_state || '') && isAirborne(row));
  const sinkIndex = extreme('vertical_speed', 'min', 'Max sink near ground', 'm/s', 1, row => isAirborne(row) && val(row, 'radar_altitude') < 300);
  if (sinkIndex >= 0) {
    const m = moments.at(-1), sink = -val(rows[sinkIndex], 'vertical_speed');
    if (sink < 1) moments.pop(); else m.detail = `${fmt(sink, 1)} m/s at ${fmt(val(rows[sinkIndex], 'radar_altitude'))} m above ground`;
  }
  // Phase changes (step) give the outline of the flight.
  for (const segment of segments(rows, clock).slice(1)) add(segment.startIndex, 'phase', 'info', humanize(segment.label || 'flight'));
  for (const event of events) {
    const category = classifyEvent(event);
    if (category !== 'warning' && !/touchdown|team_handoff|landing_admission|entry_interface|liftoff|flight_end|program_end/i.test(event.event || '')) continue;
    const time = clockOf(event); if (!Number.isFinite(time)) continue;
    if (moments.some(m => m.kind === 'event' && m.label === humanize(event.event) && Math.abs(m.time - time) < 30)) continue;
    const index = intervalAt(clock, time);
    moments.push({ time, index, kind: 'event', level: category === 'warning' ? 'caution' : 'info', label: humanize(event.event), detail: parseDetail(event.detail).slice(0, 3).map(p => p.key ? `${p.key} ${p.value}` : p.value).join(' · ') });
  }
  return moments.sort((a, b) => a.time - b.time);
}

// --------------------------------------------------------- situation ------
function lookback(rows, clock, index, seconds) {
  const target = clock[index] - seconds;
  let i = index; while (i > 0 && clock[i - 1] >= target) i--;
  return i;
}
function rate(rows, clock, index, key, seconds = 5) {
  const start = lookback(rows, clock, index, seconds);
  const dt = clock[index] - clock[start];
  if (dt < .5) return NaN;
  return (val(rows[index], key) - val(rows[start], key)) / dt;
}
const level = (value, caution, warning) => !Number.isFinite(value) ? 'info' : Math.abs(value) >= warning ? 'warning' : Math.abs(value) >= caution ? 'caution' : 'good';

// Turn the current sample into a short narrative plus checks that matter in
// this phase of flight. `row` may be interpolated; trends use recorded rows.
export function assessSituation(rows, clock, index, row, context = {}) {
  const items = [];
  const push = (lvl, label, text) => items.push({ level: lvl, label, text });
  const status = String(row.vessel_status || '').toUpperCase();
  const alt = val(row, 'altitude'), radar = val(row, 'radar_altitude'), vs = val(row, 'vertical_speed');
  const speed = has(row, 'airspeed') ? val(row, 'airspeed') : val(row, 'surface_speed');
  const surfaceSpeed = val(row, 'surface_speed');
  const thrust = val(row, 'thrust'), mass = val(row, 'mass');
  const atmospheric = val(row, 'dynamic_pressure') > .0005;
  const terminal = !inactive(row.terminal_phase);
  const vacuum = !inactive(row.vacuum_phase) && row.vacuum_phase;
  const accel = rate(rows, clock, index, has(row, 'airspeed') ? 'airspeed' : 'surface_speed');

  // Headline: what the aircraft is physically doing.
  let headline;
  const vsText = Math.abs(vs) < 1 ? 'level' : vs > 0 ? `climbing ${fmt(vs, 0)} m/s` : `sinking ${fmt(-vs, 0)} m/s`;
  if (/LANDED|PRELAUNCH|SPLASHED/.test(status)) {
    headline = surfaceSpeed > 1 ? `Rolling at ${fmt(surfaceSpeed)} m/s${accel < -.3 ? `, decelerating ${fmt(-accel, 1)} m/s²` : accel > .3 ? `, accelerating ${fmt(accel, 1)} m/s²` : ''}` : status === 'PRELAUNCH' ? 'On the ground, ready for launch' : 'Stopped on the surface';
  } else if (/ORBITING|ESCAPING/.test(status) || (!atmospheric && status === 'SUB_ORBITAL' && radar > 5000)) {
    headline = `${status === 'ORBITING' ? 'In orbit' : status === 'ESCAPING' ? 'Escape trajectory' : 'Suborbital coast'} at ${distance(alt)}${thrust > .5 ? `, burning ${fmt(thrust)} kN` : ', engines off'}`;
  } else {
    headline = `${has(row, 'radar_altitude') && radar < 3000 ? `${fmt(radar)} m above ground` : `${distance(alt)} altitude`}, ${fmt(speed)} m/s${has(row, 'mach') && val(row, 'mach') > .3 ? ` (Mach ${fmt(val(row, 'mach'), 2)})` : ''}, ${vsText}`;
  }

  // Attitude tracking: AoA and bank against their commands.
  const aoaActive = /aoa/i.test(row.steering_mode || '') && has(row, 'aoa_target') && val(row, 'aoa_target') !== 0;
  if (aoaActive && atmospheric) {
    // Below ~1 kPa the surfaces have little authority; show, don't grade.
    const graded = val(row, 'dynamic_pressure') * 101.325 >= 1;
    const grade = (value, caution, warning) => graded ? level(value, caution, warning) : 'info';
    const thin = graded ? '' : ' · thin air, not graded';
    const smoothAoa = val(row, 'smooth_aoa'), aoaCommand = Number.isFinite(smoothAoa) && smoothAoa !== 0 ? smoothAoa : val(row, 'aoa_target');
    const error = val(row, 'aoa_actual') - aoaCommand;
    push(grade(error, 2, 5), 'AoA tracking', `${fmt(val(row, 'aoa_actual'), 1)}° vs ${fmt(aoaCommand, 1)}° commanded (${signed(error, 1)}°)${Math.abs(aoaCommand - val(row, 'aoa_target')) > .05 ? ` · heading to ${fmt(val(row, 'aoa_target'), 1)}°` : ''}${thin}`);
    if (has(row, 'bank_target')) {
      const sign = context.bankSign ?? BANK_COMMAND_SIGN, command = activeBankCommand(row), target = val(row, 'bank_target');
      const flown = sign * val(row, 'roll');
      const bankError = ((flown - command + 540) % 360) - 180;
      push(grade(bankError, 5, 15), 'Bank tracking', `${signed(flown, 1)}° flown vs ${signed(command, 1)}° commanded (${signed(bankError, 1)}°)${Math.abs(command - target) > .05 ? ` · heading to ${signed(target, 1)}°` : ''}${thin}`);
    }
  }

  // Energy management: entry reference and TEAM energy height.
  if (has(row, 'entry_energy_reference') && val(row, 'entry_energy_reference') > 0 && !terminal && isAirborne(row)) {
    const pct = -100 * val(row, 'entry_energy_error');
    const trend = -100 * rate(rows, clock, index, 'entry_energy_error', 10);
    push(level(pct, 1.5, 4), 'Entry energy', `${fmt(Math.abs(pct), 1)}% ${pct >= 0 ? 'above' : 'below'} reference${Number.isFinite(trend) && Math.abs(trend) > .02 ? `, ${trend * pct > 0 ? 'diverging' : 'converging'} ${fmt(Math.abs(trend), 2)}%/s` : ''}`);
  }
  if (terminal && has(row, 'terminal_energy_margin')) {
    const margin = val(row, 'terminal_energy_margin'), trend = rate(rows, clock, index, 'terminal_energy_margin', 5);
    push(margin < -150 ? 'warning' : margin < 0 ? 'caution' : 'good', 'TEAM energy',
      `${margin >= 0 ? 'Surplus' : 'Deficit'} ${fmt(Math.abs(margin))} m energy height${Number.isFinite(trend) && Math.abs(trend) > 1 ? ` · ${trend > 0 ? 'gaining' : 'bleeding'} ${fmt(Math.abs(trend))} m/s` : ''}`);
  }
  if (terminal) {
    const parts = [`phase ${humanize(row.terminal_phase)}`];
    if (has(row, 'terminal_remaining_distance')) parts.push(`${distance(val(row, 'terminal_remaining_distance'))} to go`);
    if (has(row, 'terminal_target_altitude') && val(row, 'terminal_target_altitude')) parts.push(`${signed(alt - val(row, 'terminal_target_altitude'))} m vs target altitude`);
    const cross = val(row, 'terminal_cross_track'), headingError = val(row, 'terminal_runway_heading_error');
    const lateral = Math.max(20, val(row, 'terminal_remaining_distance') * .01 || 0);
    const lvl = /final/i.test(row.terminal_phase) ? level(Math.max(Math.abs(cross) / lateral, Math.abs(headingError) / 3), 1, 3) : 'info';
    if (/final/i.test(row.terminal_phase) && Number.isFinite(cross)) parts.push(`${signed(cross)} m cross-track`);
    if (/final/i.test(row.terminal_phase) && Number.isFinite(headingError)) parts.push(`heading error ${signed(headingError, 1)}°`);
    push(lvl, 'Approach', parts.join(' · '));
  }

  // Vertical speed against whatever guidance asks for.
  const vsTarget = ['landing_target_vs', 'terminal_target_vs', 'vacuum_target_vertical_speed'].map(key => val(row, key)).find(v => Number.isFinite(v) && v !== 0);
  if (Number.isFinite(vsTarget) && isAirborne(row)) {
    const error = vs - vsTarget;
    const tolerance = Math.max(3, Math.abs(vsTarget) * .2);
    // In AoA steering the VS reference is advisory; it is not being flown.
    const tracked = !/aoa/i.test(row.steering_mode || '');
    push(tracked ? level(error / tolerance, 1, 2.5) : 'info', tracked ? 'Sink rate' : 'Sink vs reference', `${fmt(vs, 1)} m/s vs ${fmt(vsTarget, 1)} m/s target (${error > 0 ? 'shallower' : 'steeper'} by ${fmt(Math.abs(error), 1)})`);
  }

  // Terrain: GPWS and time to ground.
  if (row.gpws_state && !/inhibited/i.test(row.gpws_state) && has(row, 'gpws_clearance_margin')) {
    const margin = val(row, 'gpws_clearance_margin');
    const lvl = truthy(row.gpws_pullup_active) || margin < 0 ? 'warning' : margin < Math.max(50, val(row, 'gpws_required_clearance') * .5) ? 'caution' : 'good';
    push(lvl, 'Terrain', `${truthy(row.gpws_pullup_active) ? 'PULL-UP ACTIVE · ' : ''}clearance ${distance(val(row, 'gpws_worst_clearance'))}, needs ${distance(val(row, 'gpws_required_clearance'))} (${signed(margin)} m margin)`);
  } else if (isAirborne(row) && vs < -1 && radar > 0 && radar < 5000) {
    const seconds = radar / -vs;
    push(seconds < 8 && !terminal && !vacuum ? 'caution' : 'info', 'Time to ground', `${fmt(seconds, seconds < 20 ? 1 : 0)} s at the current sink rate`);
  }

  // Envelope protection.
  if (row.envelope_state && !/normal/i.test(row.envelope_state)) {
    push(/upset|pullup/i.test(row.envelope_state) ? 'warning' : 'caution', 'Envelope protection', `${humanize(row.envelope_state)}${row.envelope_regime ? ` · regime ${humanize(row.envelope_regime)}` : ''}`);
  }

  // Propulsion: throttle response, thrust-to-weight, engine mode.
  if (has(row, 'throttle_command') && has(row, 'throttle_actual')) {
    const cmd = val(row, 'throttle_command'), act = val(row, 'throttle_actual');
    if (Math.abs(cmd - act) > .1) push('caution', 'Throttle', `actual ${fmt(act * 100)}% lags command ${fmt(cmd * 100)}% (spool-up or limiter)`);
    else if (thrust > .5) {
      const twr = thrust / (mass * bodyGravity(row.body));
      const mode = row.rapier_mode && truthy(row.rapiers_active) ? `RAPIER ${/air/i.test(row.rapier_mode) ? 'air-breathing' : 'closed-cycle'}` : '';
      const engines = [mode, truthy(row.nervs_active) ? 'NERV' : ''].filter(Boolean).join(' + ') || 'engines';
      push('info', 'Propulsion', `${engines} at ${fmt(act * 100)}% · ${fmt(thrust)} kN · TWR ${fmt(twr, 2)}`);
    }
  }

  // Ground roll: stopping distance from measured deceleration.
  if (/LANDED|SPLASHED/.test(status) && surfaceSpeed > 2 && context.runwayRemaining != null) {
    const decel = -accel;
    const needed = decel > .2 ? surfaceSpeed * surfaceSpeed / (2 * decel) : NaN;
    const remaining = context.runwayRemaining;
    push(!Number.isFinite(needed) ? 'caution' : needed > remaining ? 'warning' : needed > remaining * .7 ? 'caution' : 'good', 'Stopping',
      `${Number.isFinite(needed) ? `needs ~${distance(needed)} at ${fmt(decel, 1)} m/s²` : 'no measurable deceleration'} · ${distance(remaining)} runway left${context.runwayOffset != null ? ` · ${fmt(context.runwayOffset, 1)} m off centreline` : ''}`);
  }

  // Loads: only interesting when they are high.
  const q = val(row, 'dynamic_pressure') * 101.325;
  const g = Math.hypot(val(row, 'acceleration_x'), val(row, 'acceleration_y'), val(row, 'acceleration_z')) / G0;
  if (q > 15 || g > 2.5) push(g > 5 ? 'caution' : 'info', 'Loads', `${fmt(q, 1)} kPa dynamic pressure · ${fmt(g, 1)} g`);

  // Vacuum landing / PDI summary.
  if (vacuum) {
    const parts = [humanize(row.vacuum_phase)];
    if (has(row, 'vacuum_target_distance')) parts.push(`${distance(val(row, 'vacuum_target_distance'))} to target`);
    if (has(row, 'vacuum_surface_clearance')) parts.push(`${distance(val(row, 'vacuum_surface_clearance'))} clearance`);
    if (has(row, 'vacuum_stopping_distance') && has(row, 'vacuum_surface_clearance') && val(row, 'vacuum_stopping_distance') > 0) {
      const ratio = val(row, 'vacuum_stopping_distance') / Math.max(1, val(row, 'vacuum_surface_clearance'));
      parts.push(`stopping needs ${fmt(ratio * 100)}% of clearance`);
      push(ratio > .9 ? 'warning' : ratio > .7 ? 'caution' : 'good', 'Vacuum descent', parts.join(' · '));
    } else push('info', 'Vacuum descent', parts.join(' · '));
  }

  // Rendezvous.
  if (has(row, 'rendezvous_target_distance') && val(row, 'rendezvous_target_distance') > 0 && !inactive(row.rendezvous_phase)) {
    push('info', 'Rendezvous', `${distance(val(row, 'rendezvous_target_distance'))} to target · ${fmt(val(row, 'rendezvous_relative_speed'), 1)} m/s relative${truthy(row.rendezvous_docking_ready) ? ' · docking ready' : ''}`);
  }

  // Speed trend when nothing else explains it.
  if (Number.isFinite(accel) && Math.abs(accel) > .5 && isAirborne(row) && items.length < 3) {
    push('info', 'Speed trend', `${accel > 0 ? 'accelerating' : 'decelerating'} ${fmt(Math.abs(accel), 1)} m/s² over the last 5 s`);
  }
  const rank = { warning: 0, caution: 1, good: 2, info: 3 };
  items.sort((a, b) => rank[a.level] - rank[b.level]);
  return { headline, items };
}
