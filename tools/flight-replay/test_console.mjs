// Anomaly finder, flight comparison, live tailing and callouts. Synthetic
// samples only; needs no game assets.  node --test tools/flight-replay/test_console.mjs
import test from 'node:test';
import assert from 'node:assert/strict';
import { findAnomalies, oscillations, sustained } from './replay-anomalies.js';
import { alignFlight, resample, flightStats, runwayDistance } from './replay-compare.js';
import { createCsvStream, createTail } from './replay-live.js';
import { createCaller, stationBoard, poll } from './callouts.js';
import { createProcedures } from './procedures.js';

const base = { vessel_status: 'FLYING', steering_mode: 'aoa', dynamic_pressure: '0.1', aoa_actual: '10', aoa_target: '10',
  smooth_aoa: '10', roll: '0', bank_target: '0', smooth_bank: '0', altitude: '5000', radar_altitude: '4900', vertical_speed: '-20',
  surface_speed: '200', body: 'Kerbin', step: 'TEAM', program: 'reentry' };
const flight = (count, sample = () => ({}), dt = 1) => {
  const rows = Array.from({ length: count }, (_, i) => ({ ...base, ...Object.fromEntries(Object.entries(sample(i)).map(([k, v]) => [k, String(v)])) }));
  return { rows, clock: rows.map((_, i) => i * dt) };
};
const types = found => found.map(a => a.type);

test('a steady flight has no anomalies', () => {
  const { rows, clock } = flight(120);
  assert.deepEqual(findAnomalies(rows, clock), []);
});

test('sustained AoA error is reported once with its times; a blip is not', () => {
  const { rows, clock } = flight(100, i => ({ aoa_actual: i >= 20 && i < 30 || i === 60 ? 24 : 10 }));
  const found = findAnomalies(rows, clock).filter(a => a.type === 'aoa-tracking');
  assert.equal(found.length, 1);
  assert.deepEqual([found[0].start, found[0].end, found[0].level], [20, 29, 'warning']);
});

test('bank oscillation needs repeated quick swings, not one reversal', () => {
  const wave = flight(80, i => ({ roll: 15 * Math.sin(i * Math.PI / 5) }));
  assert.ok(types(findAnomalies(wave.rows, wave.clock)).includes('bank-oscillation'));
  const reversal = flight(80, i => ({ roll: i < 40 ? 15 : -15 }));
  assert.ok(!types(findAnomalies(reversal.rows, reversal.clock)).includes('bank-oscillation'));
  assert.equal(oscillations([0, 20, 0, 20], [0, 100, 200, 300], { swing: 10, halfPeriod: 15 }).length, 0);
});

test('a logging gap splits a sustained interval', () => {
  const rows = [1, 1, 1, 1].map(v => ({ v }));
  assert.equal(sustained(rows, [0, 1, 60, 61], row => row.v, 5).length, 0);
});

test('energy shortfall, hard touchdown, bounce and go-around are found', () => {
  const { rows, clock } = flight(60, i => ({ terminal_phase: 'final', terminal_energy_margin: i < 20 ? -1500 : 100,
    terminal_go_around_reason: i >= 30 && i < 35 ? 'flare_clearance' : '', radar_altitude: 800,
    vessel_status: i === 50 || i >= 53 ? 'LANDED' : 'FLYING', vertical_speed: i === 49 ? -9 : -1 }));
  const found = types(findAnomalies(rows, clock));
  for (const type of ['energy-short', 'touchdown', 'bounce', 'go-around']) assert.ok(found.includes(type), type);
});

// An approach due east along the equator, touching down at the runway start.
const approach = (lead, speed = 1) => flight(lead + 40, i => ({
  latitude: 0, longitude: -75 + Math.min(i, lead) / lead * 1.0, altitude: Math.max(70, (lead - i) * 30),
  vessel_status: i >= lead ? 'LANDED' : 'FLYING', runway_start_latitude: 0, runway_start_longitude: -74, runway_end_latitude: 0, runway_end_longitude: -73.8,
}), speed);

test('flights align at touchdown and by distance to the runway', () => {
  const main = approach(100), slow = approach(200);
  const atTouch = alignFlight(main, slow, 'touchdown');
  assert.equal(atTouch.map(main.clock[100]), 200);
  assert.ok(Number.isNaN(atTouch.map(-500)));
  const byRange = alignFlight(main, slow, 'runway');
  assert.ok(Math.abs(byRange.map(50) - 100) < 1.5, `same distance, got ${byRange.map(50)}`);
  const altitude = rows => Float64Array.from(rows, r => Number(r.altitude));
  const ghost = resample(main.clock, slow.clock, altitude(slow.rows), byRange.map);
  assert.ok(Math.abs(ghost[50] - 3000) < 60);
  assert.ok(runwayDistance(main.rows[0], main.rows[0]) > 10000);
  assert.equal(alignFlight(main, flight(5), 'touchdown').note, 'no touchdown in the other flight');
  assert.ok(Number.isFinite(flightStats(main.rows, main.clock)['Touchdown sink m/s']));
});

test('a CSV stream keeps the header and open quoted fields across chunks', () => {
  const stream = createCsvStream();
  assert.deepEqual(stream.push('a,b\n'), []);
  assert.deepEqual(stream.push('1,"two\n'), []);
  assert.deepEqual(stream.push('lines"\n3,4\n'), [{ a: '1', b: 'two\nlines' }, { a: '3', b: '4' }]);
});

test('tailing delivers only new rows and restarts when the file shrinks', async () => {
  const files = { flight: 'ut,altitude\n1,10\n', events: 'ut,event\n' };
  const fetcher = async url => {
    const [, name, offset] = url.match(/\/(flight|events)\?offset=(\d+)/);
    const from = Number(offset) > files[name].length ? 0 : Number(offset);
    const headers = { 'X-Next-Offset': files[name].length, 'X-File-Size': files[name].length, 'X-Age': 0 };
    return { ok: true, headers: { get: key => headers[key] }, text: async () => files[name].slice(from) };
  };
  const seen = [];
  const tail = createTail('flight_1', { fetcher, interval: 5, onData: update => seen.push(update) });
  const wait = () => new Promise(resolve => setTimeout(resolve, 30));
  await wait(); files.flight += '2,20\n'; await wait(); files.flight = 'ut,altitude\n9,90\n'; await wait();
  tail.stop();
  const rows = seen.flatMap(u => u.rows.map(r => r.altitude));
  assert.deepEqual(rows, ['10', '20', '90']);
  assert.ok(seen.some(u => u.reset));
});

test('callouts: radio altitude once each, warnings, touchdown, link loss', () => {
  const caller = createCaller();
  const calls = [];
  let t = 0;
  const feed = sample => calls.push(...caller.feed({ ...base, step: 'landing', ...sample }, t++));
  for (const h of [600, 520, 480, 320, 280, 220, 180, 120, 90, 60, 45, 35, 25, 15, 8]) feed({ radar_altitude: String(h), vertical_speed: '-4', terminal_gear: 'True' });
  feed({ vessel_status: 'LANDED', radar_altitude: '3', vertical_speed: '-1', surface_speed: '60' });
  const text = calls.map(c => c.text);
  for (const expected of ['500.', '100.', '50.', '10.', 'Touchdown.']) assert.equal(text.filter(x => x === expected).length, 1, expected);
  assert.ok(!calls.some(c => c.priority === 'warning'), 'a normal landing raises no warning');
  calls.length = 0;
  feed({ gpws_pullup_active: 'True' }); feed({ radar_altitude: '120', vertical_speed: '-40', terminal_gear: 'False' }); feed({ radar_altitude: '80', vertical_speed: '-40', terminal_gear: 'False' });
  assert.ok(calls.some(c => c.text.startsWith('Pull up') && c.priority === 'warning'));
  assert.ok(calls.some(c => c.text === 'Sink rate.'));
  assert.equal(caller.link(20)[0].station, 'INCO');
  assert.equal(caller.link(30).length, 0);
  assert.equal(caller.link(1)[0].text, 'Acquisition of signal.');
});

test('the station board turns no-go and the poll says so', () => {
  const clean = stationBoard(base);
  assert.equal(clean.FLIGHT.level, 'go');
  const bad = stationBoard({ ...base, envelope_state: 'upset_pullup' }, { live: true, age: 30 });
  assert.equal(bad.GNC.level, 'nogo');
  assert.equal(bad.INCO.level, 'nogo');
  assert.match(poll(bad, 0).at(-1).text, /no go from GNC and INCO/);
  assert.equal(stationBoard(null).PROP.level, 'off');
});

const entry = (event, detail = '') => ({ event, detail });

test('events become radio exchanges with readbacks, polls and countdowns', () => {
  const caller = createCaller();
  caller.feed({ ...base }, 0);
  const abort = caller.event(entry('abort_detected', 'phase=rotate|scenario=1RO; |mode=rtls'), 10);
  assert.deepEqual(abort.map(c => c.station), ['PROP', 'FIDO', 'FLIGHT', 'CAPCOM', 'CREW']);
  assert.match(abort[0].text, /1 RAPIER out/);
  assert.ok(abort.every(c => c.priority === 'warning'));
  const deorbit = caller.event(entry('deorbit_plan_ready', 'dv=100.8'), 20).map(c => c.text);
  assert.ok(deorbit.includes('All stations, go no go for deorbit burn.'));
  assert.ok(deorbit.includes('Go for deorbit burn, Poseidon.'));
  const countdown = [70, 59, 40, 29, 9].flatMap((eta, i) => caller.event(entry('maneuver_sample', `phase=coasting|eta=${eta}`), 30 + i));
  assert.deepEqual(countdown.map(c => c.text), ['T I G minus 60 seconds.', 'T I G minus 30 seconds.', 'T I G minus 10 seconds.']);
  assert.equal(caller.event(entry('team_handoff', ''), 700).some(c => /NaN/.test(c.text)), false);
});

test('essential calls keep warnings and drop chatter; busy adds reports', () => {
  const quiet = createCaller({ chatter: 'essential' });
  quiet.feed({ ...base }, 0);
  assert.equal(quiet.event(entry('deorbit_plan_ready', 'dv=100'), 5).length, 0);
  assert.ok(quiet.event(entry('abort_detected', 'mode=ato'), 6).length > 0);
  const reports = chatter => {
    const caller = createCaller({ chatter });
    let count = 0;
    for (let t = 0; t < 400; t++) count += caller.feed({ ...base, program: 'ascent', step: 'speed_build', thrust: '900', mass: '40', heading: '90' }, t).length;
    return count;
  };
  assert.ok(reports('busy') > reports('standard') && reports('standard') > reports('essential'));
});

test('checklists open from the log and mark what was never seen', () => {
  const procedures = createProcedures();
  assert.deepEqual(procedures.list(), []);
  procedures.feed({ ...base, program: 'ascent', step: 'launch', vessel_status: 'PRELAUNCH', surface_speed: '0' }, 0);
  procedures.event(entry('takeoff_brake_release'), 5);
  procedures.feed({ ...base, program: 'ascent', step: 'rotate' }, 20);
  const takeoff = procedures.list().find(l => l.id === 'takeoff');
  const status = Object.fromEntries(takeoff.steps.map(s => [s.text, s.status]));
  assert.equal(status['Brake release'], 'done');
  assert.equal(status['V1, committed'], 'unseen');
  assert.equal(status['Liftoff'], 'done');
  assert.equal(status['Clear of screen height'], 'next');
  procedures.reset();
  procedures.event(entry('recovery_outcome', 'mode=rtls|success=true'), 1);
  assert.equal(procedures.list()[0].steps.at(-1).status, 'done', 'works with events alone');
});

test('takeoff and entry are announced from the samples POS really logs', () => {
  const takeoff = createCaller().feed({ ...base, program: 'ascent', step: 'launch', vessel_status: 'PRELAUNCH', surface_speed: '0' }, 0);
  assert.ok(takeoff.some(c => c.text === 'All stations, go no go for takeoff.'));
  const caller = createCaller();
  caller.feed({ ...base, step: 'reentry_low', altitude: '70500', vessel_status: 'SUB_ORBITAL' }, 0);
  const entry = caller.feed({ ...base, step: 'reentry_low', altitude: '69800', vessel_status: 'SUB_ORBITAL' }, 5).map(c => c.text);
  assert.ok(entry.includes('Entry interface. All stations, monitor.') && entry.includes('All stations, go no go for entry.'));
});

test('no repeats or false calls: brake, bounce, waypoints, burn, wheels stop, early poll', () => {
  const caller = createCaller();
  const early = caller.event(entry('team_handoff', 'distance=18000'), -1).map(c => c.text);
  assert.ok(!early.some(t => /go no go/.test(t)));
  const said = [...caller.feed({ ...base, step: 'landing' }, 0)];
  assert.ok(said.some(c => c.text === 'All stations, go no go for landing.'), 'the poll waits for the first sample');
  const events = (list, from) => list.flatMap(([name, detail], i) => caller.event(entry(name, detail), from + i * 30)).map(c => c.text);
  assert.deepEqual(events([['approach_brake', 'command=False'], ['approach_brake', 'command=True'], ['approach_brake', 'command=True'], ['approach_brake', 'command=False']], 10),
    ['Speed brake out.', 'Speed brake in.']);
  assert.deepEqual(events([1, 2, 3, 4].map(i => ['departure_waypoint', `index=${i}|count=5`]), 200), ['Departure route, 5 waypoints.', 'Last departure waypoint.']);
  assert.deepEqual(events([['maneuver_phase', 'from=waiting|to=cutoff'], ['maneuver_phase', 'from=cutoff|to=burning']], 400), ['Ignition. Good burn.']);
  const ground = (status, speed) => ({ ...base, step: 'landing', vessel_status: status, surface_speed: String(speed), radar_altitude: '1', vertical_speed: '-1' });
  const roll = [['FLYING', 100], ['LANDED', 100], ['FLYING', 99], ['LANDED', 98], ['LANDED', 0.5]]
    .flatMap(([status, speed], i) => caller.feed(ground(status, speed), 600 + i)).map(c => c.text);
  assert.equal(roll.filter(t => t === 'Touchdown.').length, 1);
  assert.ok(!roll.includes('Liftoff.'));
  const outcome = caller.event(entry('landing_outcome', 'success=True'), 606).map(c => c.text);
  assert.ok(roll.includes('Wheels stop.') && !outcome.some(t => /wheels stop\.$/i.test(t) && !/^Copy/.test(t)));
});
