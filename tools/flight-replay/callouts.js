// Simulated mission control: controller calls, cockpit warnings and the
// station board, all derived from logged telemetry. These are a viewer effect.
// POS neither makes nor hears them, and the thresholds are not flight limits.
// Pure functions; node --test covers them.
import { raw, bankSign, SENTINEL, humanize, SURFACE_GRAVITY } from './replay-analysis.js';
import { aoaError, bankError } from './replay-anomalies.js';
import { runwayDistance } from './replay-compare.js';
import { EVENT_CALLS, eventDetail } from './callouts-events.js';

export const STATIONS = {
  FLIGHT: { name: 'Flight Director', pitch: .85, rate: 1.02 },
  CAPCOM: { name: 'CAPCOM', pitch: 1, rate: 1.05 },
  FIDO: { name: 'Flight Dynamics', pitch: 1.15, rate: 1.1 },
  GNC: { name: 'Guidance & Control', pitch: .95, rate: 1.12 },
  PROP: { name: 'Propulsion', pitch: .75, rate: 1.05 },
  EECOM: { name: 'Systems', pitch: 1.08, rate: 1 },
  INCO: { name: 'Telemetry', pitch: 1.25, rate: 1.05 },
  TOWER: { name: 'Tower', pitch: .9, rate: 1.15 },
  CREW: { name: 'Poseidon', pitch: 1.12, rate: 1.1 },
  GPWS: { name: 'Cockpit warning', pitch: .65, rate: 1.18 },
};

const val = (row, key) => { const v = raw(row, key); return Math.abs(v) >= SENTINEL ? NaN : v; };
const truthy = value => /^(true|1)$/i.test(String(value ?? ''));
const airborne = row => /^(flying|sub_orbital|orbiting|escaping)$/i.test(String(row?.vessel_status || ''));
const surface = row => /^(landed|splashed|prelaunch)$/i.test(String(row?.vessel_status || ''));
const inactive = value => value == null || value === '' || /^(inactive|none|off|0|false)$/i.test(String(value));
const km = metres => metres >= 10000 ? `${Math.round(metres / 1000)} kilometres` : `${(metres / 1000).toFixed(1)} kilometres`;
const gLoad = row => Math.hypot(val(row, 'acceleration_x'), val(row, 'acceleration_y'), val(row, 'acceleration_z')) / 9.80665;
const gearKnownUp = row => row.terminal_gear !== undefined && row.terminal_gear !== '' && !truthy(row.terminal_gear);
const ALTITUDE_CALLS = [2500, 1000, 500, 300, 200, 100, 50, 40, 30, 20, 10];

// What is said when the flight program enters a step: one line or an exchange.
const PHASE_CALLS = {
  launch: [['TOWER', 'Poseidon, Tower, you are cleared for takeoff.'], ['CREW', 'Cleared for takeoff, Poseidon.']],
  rotate: [['FIDO', 'Rotate.']],
  ascent_alignment: [['GNC', 'Turning to the ascent heading.']],
  speed_build: [['FIDO', 'Speed build, trajectory nominal.']],
  high_altitude_climb: [['FIDO', 'High altitude climb.'], ['CAPCOM', 'Poseidon, negative return.'], ['CREW', 'Negative return.']],
  closed_cycle_climb: [['PROP', 'Closed cycle climb, oxidizer flowing.'], ['CAPCOM', 'Poseidon, press to orbit.'], ['CREW', 'Press to orbit.']],
  nerv_assist: [['PROP', 'NERV assist.']],
  apoapsis_build: [['FIDO', 'Building apoapsis.']],
  circ: [['FIDO', 'Circularization next.']],
  rendezvous_window: [['FIDO', 'Waiting for the rendezvous window.']],
  Deorbit: [['FLIGHT', 'All stations, deorbit preparation.']],
  coast_to_atmosphere: [['FIDO', 'Coasting to the atmosphere.']],
  aerobraking: [['FIDO', 'Aerobraking.']],
  // POS names these by the apoapsis the return starts from, not by altitude.
  reentry_low: [['FIDO', 'Entry program running, return from low orbit.']],
  reentry_mid: [['FIDO', 'Entry program running, return from medium orbit.']],
  reentry_high: [['FIDO', 'Entry program running, high energy return.']],
  TEAM: [['CAPCOM', 'Poseidon, terminal area. Energy management is yours.'], ['CREW', 'Terminal area, Poseidon.']],
  ATM_LAND: [['FIDO', 'Powered atmospheric landing sequence.']],
  landing: [['TOWER', 'Poseidon, Tower, runway in sight, continue.']],
  end: [['FLIGHT', 'Sequence complete.']],
  manual_flight: [['CAPCOM', 'Poseidon, manual flight, you have control.'], ['CREW', 'I have control.']],
  vacuum_node_review: [['FIDO', 'Deorbit node ready for review.']],
  vacuum_node_coast: [['FIDO', 'Coasting to the descent burn.']],
  vacuum_node_burn: [['PROP', 'Descent orbit insertion.']],
  vacuum_coast: [['FIDO', 'Coasting to powered descent initiation.']],
  vacuum_pdi: [['FLIGHT', 'All stations, go for powered descent.'], ['CAPCOM', 'Poseidon, you are go for powered descent.'], ['CREW', 'Go for powered descent.']],
  vacuum_pitch_over: [['GNC', 'Pitch over. Landing site in view.']],
  vacuum_translate: [['GNC', 'Translating to the pad.']],
  vacuum_terminal_align: [['GNC', 'Terminal alignment.']],
  vacuum_emergency_brake: [['GNC', 'Flight, GNC, emergency braking.']],
  vacuum_ascent_orient_vertical: [['CREW', 'Liftoff sequence, going vertical.']],
  vacuum_ascent_nerv_climb: [['PROP', 'NERV climb.']],
  vacuum_ascent_circularize: [['FIDO', 'Circularizing.']],
  rtls: [['FIDO', 'Return to launch site in work.']],
  contingency_abort: [['FLIGHT', 'Contingency abort in work.']],
};

// Polls Flight runs on its own before a point of no return.
const MILESTONES = { launch: 'takeoff' };

// A routine station report, from whatever the sample holds for this phase.
function statusReport(row, turn) {
  const step = row.step || '', speed = val(row, 'surface_speed'), alt = val(row, 'altitude'), vs = val(row, 'vertical_speed');
  const aoa = val(row, 'aoa_actual'), range = runwayDistance(row, row);
  const trend = vs > 5 ? `climbing ${Math.round(vs)}` : vs < -5 ? `descending ${Math.round(-vs)}` : 'level';
  const reports = [];
  const add = (station, text) => reports.push([station, text]);
  if (!airborne(row)) return null;
  if (/TEAM|landing/.test(step)) {
    const profile = val(row, 'terminal_profile_altitude'), delta = alt - profile;
    if (profile > 0) add('TOWER', `Poseidon, ${Number.isFinite(range) ? `${km(range)} out, ` : ''}${delta > 150 ? `${Math.round(delta)} metres high` : delta < -150 ? `${Math.round(-delta)} metres low` : 'on profile'}.`);
    if (Number.isFinite(val(row, 'airspeed'))) add('CREW', `${Math.round(val(row, 'airspeed'))} metres per second, ${trend}.`);
    const cross = val(row, 'terminal_cross_track');
    if (/final/i.test(row.terminal_phase || '') && Number.isFinite(cross)) add('GNC', Math.abs(cross) < 20 ? 'On centreline.' : `${Math.round(Math.abs(cross))} metres off centreline.`);
  } else if (/reentry|Deorbit|aerobraking/.test(step) && alt < 70000) {
    const pct = val(row, 'entry_energy_reference') > 0 ? -100 * val(row, 'entry_energy_error') : NaN;
    add('FIDO', `${Number.isFinite(range) ? `Range ${Math.round(range / 1000)}, ` : ''}altitude ${Math.round(alt / 1000)}, speed ${Math.round(speed)}${Number.isFinite(pct) ? Math.abs(pct) < 3 ? ', energy on reference' : `, energy ${Math.abs(pct).toFixed(0)} percent ${pct > 0 ? 'high' : 'low'}` : ''}.`);
    if (Number.isFinite(aoa) && Number.isFinite(val(row, 'roll'))) add('GNC', `Angle of attack ${Math.round(aoa)}, bank ${Math.round(Math.abs(val(row, 'roll')))}, ${Math.abs(aoaError(row)) > 5 ? 'working to the command' : 'tracking'}.`);
    if (Number.isFinite(gLoad(row))) add('EECOM', `Loads ${gLoad(row).toFixed(1)} g.`);
    add('INCO', 'Flight, INCO, data is solid.');
  } else if (row.program === 'ascent') {
    add('FIDO', `Altitude ${(alt / 1000).toFixed(1)}, speed ${Math.round(speed)}, ${trend}.`);
    if (Number.isFinite(val(row, 'thrust'))) add('PROP', `${Math.round(val(row, 'thrust'))} kilonewtons of thrust.`);
    if (Number.isFinite(val(row, 'heading'))) add('GNC', `Guidance is good, heading ${Math.round(val(row, 'heading'))}.`);
    if (Number.isFinite(val(row, 'mass'))) add('EECOM', `Mass ${val(row, 'mass').toFixed(1)} tonnes, systems nominal.`);
  } else if (/orbiting|sub_orbital|escaping/i.test(row.vessel_status || '')) {
    add('FIDO', `Tracking good, altitude ${Math.round(alt / 1000)} kilometres.`);
    add('EECOM', 'Flight, EECOM, systems nominal.');
    add('INCO', 'Flight, INCO, good link.');
    add('GNC', 'Attitude stable.');
  }
  const usable = reports.filter(([, text]) => !text.includes('NaN'));
  return usable.length ? usable[turn % usable.length] : null;
}

// `chatter`: 'essential' keeps only cautions, warnings and cockpit calls,
// 'standard' adds the radio exchanges, 'busy' reports more often.
const REPORT_INTERVAL = { standard: 75, busy: 30 };

export function createCaller({ chatter = 'standard' } = {}) {
  let previous = null, startedAt = 0, ready = false, sign = -1, mode = chatter;
  const last = new Map(), since = new Map(), marks = new Map();
  let lowestCall = Infinity, lastSpoke = 0, turn = 0, calls = [], waitingPolls = [];

  function reset() { previous = null; ready = false; last.clear(); since.clear(); marks.clear(); lowestCall = Infinity; lastSpoke = 0; turn = 0; waitingPolls = []; }

  // `say(station, text, options)` or `say([[station, text], ...], options)`.
  // `key` throttles a repeat: nothing with the same key for `cooldown` seconds.
  const sayAt = time => (station, text, options) => {
    const exchange = Array.isArray(station);
    const lines = exchange ? station : [[station, text]];
    const { priority = 'info', key = `${lines[0][0]}:${lines[0][1]}`, cooldown = 20 } = (exchange ? text : options) || {};
    if (time - (last.get(key) ?? -Infinity) < cooldown) return;
    last.set(key, time);
    if (mode === 'essential' && priority === 'info' && lines[0][0] !== 'GPWS' && lines[0][1] !== 'Touchdown.') return;
    lastSpoke = time;
    // A value the log left empty must never be read out.
    for (const [from, line] of lines) if (!/NaN|undefined/.test(line)) calls.push({ time, station: from, text: line, priority });
  };

  // A go/no-go round before a milestone, once per milestone.
  const goPollAt = time => milestone => {
    if (mode === 'essential' || time - (last.get(`poll:${milestone}`) ?? -Infinity) < 600) return;
    if (!previous) { waitingPolls.push(milestone); return; }
    last.set(`poll:${milestone}`, time);
    lastSpoke = time;
    calls.push(...poll(stationBoard(previous.row, { bankConvention: sign }), time, milestone));
  };

  // One decision event from events.csv.
  function event(entry, time) {
    calls = [];
    EVENT_CALLS[entry.event]?.(eventDetail(entry.detail), {
      say: sayAt(time), goPoll: goPollAt(time), state: marks,
      // Lets an exchange skip a line that was already said another way.
      heard: (key, seconds = 60) => time - (last.get(key) ?? -Infinity) < seconds, mark: key => last.set(key, time),
    });
    return calls;
  }

  function feed(row, time) {
    calls = [];
    const say = sayAt(time);
    // True once a condition has held for `seconds`.
    const held = (key, condition, seconds) => {
      if (!condition) { since.delete(key); return false; }
      if (!since.has(key)) since.set(key, time);
      return time - since.get(key) >= seconds;
    };
    if (previous && time < previous.time) reset();
    const a = previous?.row;
    previous = { row, time };
    if (!ready) {
      ready = true; startedAt = time;
      say('INCO', `Telemetry locked. ${humanize(row.program || 'flight')} program, ${row.body || 'Kerbin'}.`);
      // A takeoff log usually begins already in the launch step.
      if (row.step === 'launch' && surface(row) && val(row, 'surface_speed') < 5) {
        say(PHASE_CALLS.launch, { key: 'step:launch', cooldown: 30 });
        goPollAt(time)(MILESTONES.launch);
      }
      waitingPolls.splice(0).forEach(goPollAt(time));
      return calls;
    }
    const height = val(row, 'radar_altitude'), vs = val(row, 'vertical_speed'), speed = val(row, 'surface_speed');
    const q = val(row, 'dynamic_pressure') * 101.325;
    const flying = airborne(row);
    const atmospheric = q > .5;

    // ------------------------------------------------ transitions
    if (row.step && row.step !== a.step) {
      say(PHASE_CALLS[row.step] || [['FIDO', `${humanize(row.step)}.`]], { key: `step:${row.step}`, cooldown: 30 });
      if (MILESTONES[row.step]) goPollAt(time)(MILESTONES[row.step]);
    }
    if (row.terminal_phase && row.terminal_phase !== a.terminal_phase && !inactive(row.terminal_phase)) {
      if (/go_around/i.test(row.terminal_phase)) say('TOWER', 'Poseidon, go around. I say again, go around.', { priority: 'caution', cooldown: 15 });
      else say('GNC', `${humanize(row.terminal_phase)} leg.`, { key: `team:${row.terminal_phase}` });
    }
    if (row.terminal_go_around_reason && row.terminal_go_around_reason !== a.terminal_go_around_reason && !inactive(row.terminal_go_around_reason)) {
      say('FLIGHT', `Go around, ${humanize(row.terminal_go_around_reason).toLowerCase()}.`, { priority: 'caution' });
    }
    if (row.steering_mode && a.steering_mode && row.steering_mode !== a.steering_mode) say('GNC', `Steering ${row.steering_mode}.`, { key: 'steering', cooldown: 30 });
    if (row.dap_mode && a.dap_mode && row.dap_mode !== a.dap_mode) say('GNC', `Autopilot ${row.dap_mode}.`, { key: 'dap', cooldown: 10 });
    if (row.rapier_mode && a.rapier_mode && row.rapier_mode !== a.rapier_mode) say('PROP', /closed/i.test(row.rapier_mode) ? 'RAPIERs closed cycle.' : 'RAPIERs air breathing.', { key: 'rapier' });
    for (const [key, name] of [['rapiers_active', 'RAPIERs'], ['nervs_active', 'NERVs']]) {
      if (row[key] === undefined || a[key] === undefined || truthy(row[key]) === truthy(a[key])) continue;
      say('PROP', truthy(row[key]) ? `${name} lit.` : `${name} shut down.`, { key, cooldown: 8 });
    }
    if (row.body && a.body && row.body !== a.body) say('FIDO', `Now in the ${row.body} sphere of influence.`);
    if (row.vacuum_phase && row.vacuum_phase !== a.vacuum_phase && !inactive(row.vacuum_phase)) say('GNC', `${humanize(row.vacuum_phase)}.`, { key: `vacuum:${row.vacuum_phase}` });
    const status = String(row.vessel_status || '').toUpperCase();
    if (status === 'ORBITING' && String(a.vessel_status).toUpperCase() !== 'ORBITING') say('FIDO', 'We show a stable orbit.', { cooldown: 120 });
    if (surface(a) && flying && !(time - (last.get('touchdown') ?? -Infinity) < 30)) say([['TOWER', 'Liftoff.'], ['CAPCOM', 'Poseidon, we see you airborne.']], { key: 'liftoff', cooldown: 15 });
    if (airborne(a) && surface(row)) {
      const sink = -Math.min(val(a, 'vertical_speed'), val(row, 'vertical_speed'));
      say('TOWER', sink > 8 ? 'Hard impact on touchdown!' : sink > 4 ? 'Touchdown, that was a firm one.' : 'Touchdown.', { key: 'touchdown', cooldown: 30, priority: sink > 8 ? 'warning' : sink > 4 ? 'caution' : 'info' });
    }
    if (surface(row) && speed < 1 && val(a, 'surface_speed') >= 1 && time - startedAt > 10) say('TOWER', 'Wheels stop.', { key: 'stop', cooldown: 60 });

    // ------------------------------------------------ cockpit warnings
    const descending = flying && vs < -1;
    if (truthy(row.gpws_pullup_active)) say('GPWS', 'Pull up! Pull up!', { priority: 'warning', key: 'pullup', cooldown: 6 });
    else if (/warning|caution/i.test(row.gpws_state || '') && flying) say('GPWS', 'Terrain, terrain.', { priority: 'caution', key: 'terrain', cooldown: 8 });
    if (held('sink', descending && atmospheric && height < 400 && -vs > Math.max(10, height / 6), .6)) say('GPWS', 'Sink rate.', { priority: 'warning', key: 'sink', cooldown: 5 });
    if (held('bank', flying && height < 300 && Math.abs(val(row, 'roll')) > 35, .8)) say('GPWS', 'Bank angle.', { priority: 'caution', key: 'bank', cooldown: 6 });
    if (held('gear', descending && atmospheric && height < 150 && /landing|TEAM/.test(row.step || '') && gearKnownUp(row), 1)) say('GPWS', 'Too low, gear.', { priority: 'warning', key: 'gear', cooldown: 6 });
    if (/upset/i.test(row.envelope_state || '') && !/upset/i.test(a.envelope_state || '')) say('GPWS', 'Upset! Envelope protection.', { priority: 'warning', key: 'upset', cooldown: 8 });
    if (held('g', flying && gLoad(row) > 5, .5)) say('GPWS', `G limit, ${gLoad(row).toFixed(0)} g.`, { priority: 'caution', key: 'g', cooldown: 20 });

    // Radio altitude, only while coming down to land. Re-armed by a climb.
    if (height > Math.max(3000, lowestCall * 1.5)) lowestCall = Infinity;
    if (descending && atmospheric && Number.isFinite(height)) {
      const crossed = ALTITUDE_CALLS.filter(h => val(a, 'radar_altitude') > h && height <= h && h < lowestCall);
      if (crossed.length) { lowestCall = crossed.at(-1); say('GPWS', `${crossed.at(-1)}.`, { key: `radio:${crossed.at(-1)}`, cooldown: 4 }); }
    }

    // ------------------------------------------------ controller watch
    if (time - startedAt > 3) {
      const aoa = aoaError(row);
      if (held('aoa', Math.abs(aoa) > 7, 3)) say('GNC', `Flight, GNC, angle of attack ${Math.abs(aoa).toFixed(0)} degrees off command.`, { priority: 'caution', key: 'aoa', cooldown: 30 });
      const bank = bankError(row, sign);
      if (held('banktrack', Math.abs(bank) > 30, 4)) say('GNC', `Flight, GNC, bank is lagging by ${Math.abs(bank).toFixed(0)} degrees.`, { priority: 'caution', key: 'banktrack', cooldown: 30 });
      const margin = val(row, 'terminal_energy_margin');
      if (held('energy', flying && /base|final/i.test(row.terminal_phase || '') && margin < -300, 6)) say('FIDO', `Flight, FIDO, we are low on energy, ${Math.abs(margin).toFixed(0)} metres short.`, { priority: 'caution', key: 'energy', cooldown: 25 });
      const pct = val(row, 'entry_energy_reference') > 0 && inactive(row.terminal_phase) ? -100 * val(row, 'entry_energy_error') : NaN;
      if (held('entrylow', pct < -4, 15)) say('FIDO', `Energy ${Math.abs(pct).toFixed(0)} percent below the entry reference.`, { priority: 'caution', key: 'entrylow', cooldown: 60 });
      if (held('entryhigh', pct > 6, 20)) say('FIDO', `Energy ${pct.toFixed(0)} percent high, expect more banking.`, { key: 'entryhigh', cooldown: 90 });
      const command = val(row, 'throttle_command'), actual = val(row, 'throttle_actual');
      if (held('throttle', flying && command - actual > .25, 5)) say('PROP', 'Flight, PROP, engines are not following the throttle.', { priority: 'caution', key: 'throttle', cooldown: 45 });
      const fuel = val(row, 'terminal_liquid_fuel'), before = val(a, 'terminal_liquid_fuel');
      for (const limit of [500, 200, 50]) if (before > limit && fuel <= limit) say('PROP', `Liquid fuel below ${limit} units.`, { priority: limit < 200 ? 'caution' : 'info', cooldown: 120 });
    }
    // Max Q: dynamic pressure has clearly turned over after a hard push.
    if (flying && vs > 0 && q > 10) {
      const peak = Math.max(since.get('qpeak') ?? 0, q); since.set('qpeak', peak);
      if (q < peak * .92) say('FIDO', 'Passing max Q.', { cooldown: 600 });
    }
    const mach = val(row, 'mach'), machBefore = val(a, 'mach');
    if (flying && vs < 0 && /reentry|TEAM/.test(row.step || '')) {
      for (const [limit, text] of [[5, 'Mach five.'], [2.5, 'Mach two point five, taking air data.'], [1, 'Subsonic.']]) if (machBefore > limit && mach <= limit) say('CREW', text, { key: `mach:${limit}`, cooldown: 120 });
    } else if (flying && vs > 0 && row.program === 'ascent') {
      for (const limit of [1, 3, 5]) if (machBefore < limit && mach >= limit) say('FIDO', `Mach ${limit}.`, { key: `mach:${limit}`, cooldown: 120 });
    }
    if (flying && truthy(row.terminal_gear) && a.terminal_gear && !truthy(a.terminal_gear)) say([['CREW', 'Gear down.'], ['EECOM', 'Gear indicates down.']], { key: 'gear-down', cooldown: 30 });
    const alt = val(row, 'altitude'), altBefore = val(a, 'altitude');
    if (flying && vs < 0 && row.body === 'Kerbin' && /reentry|Deorbit/.test(row.step || '') && altBefore > 70000 && alt <= 70000) {
      say('FLIGHT', 'Entry interface. All stations, monitor.', { key: 'entry-interface', cooldown: 600 });
      goPollAt(time)('entry');
    }
    for (const level of [10000, 20000, 30000, 50000, 70000]) {
      if (altBefore < level && alt >= level) say('FIDO', `Passing ${km(level)} on the way up.`, { key: `up:${level}`, cooldown: 120 });
      else if (altBefore > level && alt <= level) say('FIDO', `${km(level)}, coming down.`, { key: `down:${level}`, cooldown: 120 });
    }
    // Routine reports fill the quiet stretches, never over the landing itself.
    const quietCoast = q < .001 && /orbiting|sub_orbital|escaping/i.test(row.vessel_status || '') ? 8 : 1;
    if (time - lastSpoke > (REPORT_INTERVAL[mode] ?? Infinity) * quietCoast && !(height < 600 && vs < 0)) {
      const report = statusReport(row, turn++);
      if (report) say(report[0], report[1], { key: 'report', cooldown: 0 });
    }
    return calls;
  }

  // Telemetry link calls, from the seconds since the log was last written.
  let lost = false;
  function link(age, time = 0) {
    if (age > 12 && !lost) { lost = true; return [{ time, station: 'INCO', text: 'Flight, INCO, loss of signal. The log has stopped.', priority: 'caution' }]; }
    if (age <= 3 && lost) { lost = false; return [{ time, station: 'INCO', text: 'Acquisition of signal.', priority: 'info' }]; }
    return [];
  }

  return { feed, event, link, reset, setBankSign: rows => { sign = bankSign(rows); }, setChatter: value => { mode = value; } };
}

// Controller answers to a go/no-go poll, from the current board.
export function poll(board, time, milestone = '') {
  const order = ['FIDO', 'GNC', 'PROP', 'EECOM', 'INCO'];
  const calls = [{ time, station: 'FLIGHT', text: `All stations, go no go${milestone ? ` for ${milestone}` : ''}.`, priority: 'info' }];
  for (const station of order) {
    const state = board[station];
    calls.push({ time, station, priority: state.level === 'nogo' ? 'caution' : 'info', text: state.level === 'nogo' ? `${station} is no go. ${state.text}.` : state.level === 'caution' ? `${station} go, watching ${state.text}.` : `${station} go.` });
  }
  const stop = order.filter(station => board[station].level === 'nogo');
  calls.push({ time, station: 'FLIGHT', priority: stop.length ? 'caution' : 'info', text: stop.length ? `Copy. We have a no go from ${stop.join(' and ')}.` : `Copy, we are go${milestone ? ` for ${milestone}` : ''}.` });
  // CAPCOM passes the answer up and the vehicle reads it back.
  if (milestone && !stop.length) calls.push({ time, station: 'CAPCOM', priority: 'info', text: `Poseidon, Control, you are go for ${milestone}.` }, { time, station: 'CREW', priority: 'info', text: `Go for ${milestone}, Poseidon.` });
  return calls;
}

// Lamp state for each console: level is go, caution, nogo or off.
export function stationBoard(row, { age = 0, live = false, bankConvention = -1 } = {}) {
  const set = (level, text) => ({ level, text });
  if (!row) return Object.fromEntries(['FLIGHT', 'FIDO', 'GNC', 'PROP', 'EECOM', 'INCO'].map(s => [s, set('off', 'No data')]));
  const flying = airborne(row), height = val(row, 'radar_altitude'), vs = val(row, 'vertical_speed');
  const margin = val(row, 'terminal_energy_margin');
  const pct = val(row, 'entry_energy_reference') > 0 && inactive(row.terminal_phase) ? -100 * val(row, 'entry_energy_error') : NaN;
  let fido = set('go', flying ? 'Trajectory' : 'On the surface');
  if (flying && /base|final/i.test(row.terminal_phase || '') && margin < -300) fido = set(margin < -1000 ? 'nogo' : 'caution', 'Energy short');
  else if (Math.abs(pct) > 4) fido = set('caution', pct > 0 ? 'Energy high' : 'Energy low');
  if (flying && height < 400 && -vs > Math.max(15, height / 5)) fido = set('nogo', 'Sink rate');

  const aoa = Math.abs(aoaError(row)), bank = Math.abs(bankError(row, bankConvention));
  let gnc = set('go', row.steering_mode || 'Control');
  if (aoa > 5 || bank > 20) gnc = set('caution', aoa > 5 ? 'AoA tracking' : 'Bank tracking');
  if (/upset/i.test(row.envelope_state || '') || aoa > 15) gnc = set('nogo', /upset/i.test(row.envelope_state || '') ? 'Upset' : 'AoA lost');
  else if (row.envelope_state && !/normal/i.test(row.envelope_state)) gnc = set('caution', humanize(row.envelope_state));

  const fuel = val(row, 'terminal_liquid_fuel'), shortfall = val(row, 'throttle_command') - val(row, 'throttle_actual');
  let prop = set('go', val(row, 'thrust') > .5 ? `${Math.round(val(row, 'thrust'))} kN` : 'Engines idle');
  if (fuel <= 200) prop = set(fuel <= 50 ? 'nogo' : 'caution', 'Low fuel');
  if (shortfall > .25) prop = set('caution', 'Throttle lag');

  const g = gLoad(row), q = val(row, 'dynamic_pressure') * 101.325;
  let eecom = set('go', 'Loads normal');
  if (g > 4 || q > 100) eecom = set('caution', g > 4 ? `${g.toFixed(1)} g` : `${q.toFixed(0)} kPa`);
  if (g > 8) eecom = set('nogo', `${g.toFixed(1)} g`);
  if (truthy(row.gpws_pullup_active)) eecom = set('nogo', 'Terrain pull-up');

  const inco = !live ? set('go', 'Recorded') : age > 12 ? set('nogo', 'Signal lost') : age > 3 ? set('caution', 'Signal stale') : set('go', 'Live signal');

  const levels = [fido, gnc, prop, eecom, inco].map(s => s.level);
  const flight = levels.includes('nogo') ? set('nogo', 'Anomaly') : levels.includes('caution') ? set('caution', 'Monitoring') : set('go', 'Go');
  return { FLIGHT: flight, FIDO: fido, GNC: gnc, PROP: prop, EECOM: eecom, INCO: inco };
}

export const bodyGravity = name => SURFACE_GRAVITY[String(name || 'kerbin').toLowerCase()] ?? 9.81;
