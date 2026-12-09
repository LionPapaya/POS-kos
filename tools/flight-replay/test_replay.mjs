import test from 'node:test';
import assert from 'node:assert/strict';
import * as THREE from './vendor/three.module.js';
import { replayClock, sampleAt, interpolateRow } from './replay-timing.js';
import { minimumSupport, runwayFrame, runwayCoordinates, cockpitRunwaySurface } from './replay-geometry.js';
import { actuatorTrack, actuatorAt, gearCommand, brakeCommand } from './replay-actuators.js';
import { parseCsv } from './replay-csv.js';
import { engineState, atmosphereFraction, createEnginePlumes, plumeStyles } from './replay-engines.js';
import mounts from './assets/replay-engine-mounts.json' with { type: 'json' };

test('CSV parses quoted commas, embedded newlines, and escaped quotes', () => {
  const rows = parseCsv('mission_time,detail,body\n1,"wind, gusty","Kerbin"\n2,"line one\nline two","Mun"\n3,"said ""go""","Duna"');
  assert.deepEqual(rows, [
    {mission_time:'1', detail:'wind, gusty', body:'Kerbin'},
    {mission_time:'2', detail:'line one\nline two', body:'Mun'},
    {mission_time:'3', detail:'said "go"', body:'Duna'},
  ]);
});

test('CSV strips BOM and preserves missing values as empty strings', () => {
  assert.deepEqual(parseCsv('\uFEFFmission_time,ut,altitude\r\n1,100,\r\n2,,20\r\n'), [
    {mission_time:'1', ut:'100', altitude:''},
    {mission_time:'2', ut:'', altitude:'20'},
  ]);
});

test('CSV rejects an unterminated quoted field', () => {
  assert.throws(() => parseCsv('mission_time,detail\n1,"unfinished'), /ends inside a quoted field/);
});

test('irregular timestamps sample on elapsed replay time and preserve endpoint continuity', () => {
  const rows = [
    {ut:'100', altitude:'100', latitude:'0'},
    {ut:'102', altitude:'120', latitude:'2'},
    {ut:'109', altitude:'190', latitude:'9'},
  ];
  const clock = replayClock(rows);
  assert.deepEqual(clock, [0,2,9]);
  const midpoint = sampleAt(rows, clock, 1);
  assert.equal(midpoint.index, 0);
  assert.equal(midpoint.fraction, .5);
  assert.ok(Math.abs(midpoint.row.altitude - 110) < 1e-9);
  assert.equal(sampleAt(rows, clock, 2).row.altitude, 120);
  assert.equal(sampleAt(rows, clock, 9).row.altitude, '190');
});

test('shape-preserving altitude stays monotone and within each sample bracket', () => {
  const rows = [0, 1, 1.3, 8, 9].map((altitude, i) => ({ut:String(i*i+1), altitude:String(altitude)}));
  const clock = replayClock(rows);
  for (let i=0; i<rows.length-1; i++) {
    let prev = Number(rows[i].altitude);
    for (let j=1; j<=100; j++) {
      const h = Number(sampleAt(rows, clock, clock[i] + (clock[i+1]-clock[i])*j/100).row.altitude);
      assert.ok(h >= prev - 1e-9, `altitude reversed in segment ${i}`);
      assert.ok(h >= Number(rows[i].altitude)-1e-9 && h <= Number(rows[i+1].altitude)+1e-9, `overshoot in segment ${i}`);
      prev = h;
    }
  }
});

test('angles take the short path across heading seam and wrapped longitude', () => {
  const rows = [{ut:'0',heading:'359',longitude:'179'}, {ut:'2',heading:'1',longitude:'-179'}];
  const row = sampleAt(rows, replayClock(rows), 1).row;
  assert.equal(row.heading, 360);
  assert.equal(row.longitude, 180);
});

test('missing telemetry remains missing while available fields interpolate', () => {
  const rows = [{ut:'0',altitude:'',heading:'4'}, {ut:'2',altitude:'20',heading:'8'}];
  const row = sampleAt(rows, replayClock(rows), 1).row;
  assert.equal(row.altitude, '');
  assert.equal(row.heading, 6);
});

test('timestamps reject backward motion, tolerate duplicates, and body changes hold prior state', () => {
  assert.throws(() => replayClock([{ut:'2'}, {ut:'1'}]), /run backwards/);
  const rows = [{ut:'0', altitude:'2'}, {ut:'1', altitude:'4'}, {ut:'1', altitude:'8'}, {ut:'2', altitude:'10'}];
  const clock = replayClock(rows);
  assert.equal(sampleAt(rows, clock, 1).row.altitude, 8);
  const bodies = [{ut:'0',body:'Kerbin',altitude:'4'}, {ut:'2',body:'Mun',altitude:'20'}];
  assert.deepEqual(interpolateRow(bodies, [0,2], 0, .5), bodies[0]);
});

test('actuator animation begins at command time, reverses smoothly, and is scrub deterministic', () => {
  const rows = [{}, {gear_actual:'1'}, {gear_actual:'0'}];
  const track = actuatorTrack(rows, [0,2,5], gearCommand, 2);
  assert.equal(actuatorAt(track, 1), null);
  assert.equal(actuatorAt(track, 2), 1);
  assert.equal(actuatorAt(track, 3), 1);
  assert.equal(actuatorAt(track, 5), 1);
  assert.equal(actuatorAt(track, 6), .5);
  assert.equal(actuatorAt(track, 3), 1);
  assert.equal(actuatorAt([], 3), null);
});

test('missing actuator state stays unknown unless grounded fallback applies', () => {
  assert.equal(gearCommand({}), null);
  assert.equal(gearCommand({vessel_status:'Landed'}), 1);
  assert.equal(brakeCommand({}), null);
  assert.equal(brakeCommand({wheel_brakes:'true'}), 1);
});

test('support height accounts for pitched and rolled support-plane normals', () => {
  const q = new THREE.Quaternion().setFromEuler(new THREE.Euler(.4, 0, .7));
  const normal = new THREE.Vector3(0,1,0);
  const points = [0,-2,0, 0,0,0, 0,2,0];
  const support = minimumSupport(points, q, normal, 3);
  const expected = -new THREE.Vector3(0,-2,0).dot(normal.clone().applyQuaternion(q.clone().invert())) * 3;
  assert.ok(Math.abs(support - expected) < 1e-10);
  assert.equal(minimumSupport([], q, normal, 3), 0);
});

test('runway plane stays tangent at cockpit datum and fallback lowers pavement by gear clearance', () => {
  const radius = 600000, scale = .01, altitude = 1200;
  const start = new THREE.Vector3(radius,0,0), end = new THREE.Vector3(radius*Math.cos(.001),radius*Math.sin(.001),0);
  const frame = runwayFrame(start,end,radius,altitude,scale);
  const center = start.clone().add(end).normalize().multiplyScalar((radius+altitude)*scale);
  const coords = runwayCoordinates(center,frame);
  assert.ok(Math.abs(coords.height) < 1e-9);
  assert.ok(Math.abs(frame.origin.length()-(radius+altitude)*scale) < 1e-9);
  const pavement = cockpitRunwaySurface(frame, scale, 3);
  assert.equal(pavement.cockpitAltitude, altitude);
  assert.ok(Math.abs(pavement.altitude - 1197) < 1e-9);
  assert.ok(Math.abs(pavement.altitude - altitude) > 0);
  assert.ok(Math.abs(pavement.origin.clone().sub(frame.origin).dot(frame.normal)+.03)<1e-12);
});

test('grounded contacts refine the pavement plane without mutating logged reference vectors', () => {
  const radius=600000,scale=.01,altitude=72;
  const start=new THREE.Vector3(radius,0,0),end=new THREE.Vector3(radius*Math.cos(.001),radius*Math.sin(.001),0);
  const reference=runwayFrame(start,end,radius,altitude,scale);
  const origin=reference.origin.clone(), normal=reference.normal.clone();
  const point=reference.origin.clone().addScaledVector(reference.normal, 2*scale);
  const surface=cockpitRunwaySurface(reference,scale,3,[{point,clearanceMetres:3}]);
  assert.ok(Math.abs(surface.altitude-71)<1e-9);
  assert.ok(Math.abs(runwayCoordinates(point,surface).height-3*scale)<1e-9);
  assert.deepEqual(reference.origin.toArray(),origin.toArray());
  assert.deepEqual(reference.normal.toArray(),normal.toArray());
});

test('ground contact median rejects an outlier and world scale is converted to metres', () => {
  const radius=600000,scale=.02,altitude=1000;
  const start=new THREE.Vector3(radius,0,0),end=new THREE.Vector3(radius*Math.cos(.001),radius*Math.sin(.001),0);
  const reference=runwayFrame(start,end,radius,altitude,scale);
  const samples=[2,2.1,50].map(h=>({point:reference.origin.clone().addScaledVector(reference.normal,h*scale),clearanceMetres:3}));
  const surface=cockpitRunwaySurface(reference,scale,3,samples);
  assert.ok(Math.abs(surface.altitude-999.1)<1e-9);
  assert.equal(surface.groundedSamples,3);
  assert.ok(surface.altitude < surface.cockpitAltitude);
});

test('engine telemetry gives actual throttle precedence and respects thrust and unknown switches', () => {
  assert.equal(engineState({throttle_actual:'0.2',throttle_command:'1',thrust:'10',rapiers_active:'1',rapier_mode:'air'}).rapierPower,.2);
  assert.equal(engineState({throttle_command:'0.6',thrust:'10',rapiers_active:'1',rapier_mode:'closed'}).rapierPower,.6);
  assert.equal(engineState({throttle_actual:'1',thrust:'0',rapiers_active:'1',rapier_mode:'air'}).rapierPower,0);
  assert.equal(engineState({throttle_actual:'0',thrust:'10',nervs_active:'1'}).nervPower,0);
  assert.equal(engineState({throttle_actual:'1',thrust:'10',rapier_mode:'air'}).rapierPower,0);
  assert.equal(engineState({throttle_actual:'1',thrust:'10'}).nervPower,0);
  assert.equal(engineState({throttle_actual:'1',thrust:'10',rapiers_active:'1',rapier_mode:'air'}).rapierMode,'air');
  assert.equal(engineState({throttle_actual:'1',thrust:'10',rapiers_active:'1',rapier_mode:'closed-cycle'}).rapierMode,'closed');
});

test('atmosphere estimate uses pressure when present and altitude fallback otherwise', () => {
  assert.equal(atmosphereFraction({static_pressure:'50'}),50/101.325);
  assert.equal(atmosphereFraction({static_pressure:'200'}),1);
  assert.ok(Math.abs(atmosphereFraction({body:'Kerbin',altitude:'5600'})-Math.exp(-1))<1e-12);
  assert.equal(atmosphereFraction({body:'Vacuum',altitude:'0'}),0);
});

test('engine plume mounts cover 18 aft-facing nozzles and style/power updates are scrub deterministic', () => {
  const plumes=createEnginePlumes(mounts);
  assert.equal(plumeStyles.join(','),'waterfall,compact,cinematic,off');
  assert.equal(plumes.diagnostics().nozzleCount,18);
  assert.ok(plumes.diagnostics().mounts.every(m=>m.direction[2]>.99 && m.position.every(Number.isFinite)));
  const rapier={throttle_actual:'1',thrust:'100',rapiers_active:'1',nervs_active:'0',rapier_mode:'air',static_pressure:'10'};
  const nerv={...rapier,rapiers_active:'0',nervs_active:'1'};
  assert.equal(plumes.update(rapier,1,'waterfall').rapierPower,1);
  assert.equal(plumes.diagnostics().visibleNozzles,16);
  plumes.update(nerv,2,'compact'); assert.equal(plumes.diagnostics().visibleNozzles,2);
  plumes.update(rapier,3,'off'); assert.equal(plumes.diagnostics().visibleNozzles,0);
  plumes.update(rapier,4,'cinematic'); const saved=plumes.diagnostics();
  plumes.update(nerv,8,'compact'); plumes.update(rapier,4,'cinematic');
  assert.equal(plumes.diagnostics().visibleNozzles,saved.visibleNozzles);
  assert.equal(plumes.diagnostics().time,saved.time);
});


test('numeric engine switches and modes change at their sample boundary, without interpolation', () => {
 const rows=[{ut:'0',rapiers_active:'0',nervs_active:'1',rapier_mode:'AirBreathing'},
             {ut:'2',rapiers_active:'1',nervs_active:'0',rapier_mode:'ClosedCycle'}];
 const clock=replayClock(rows), before=sampleAt(rows,clock,1.99).row;
 assert.equal(before.rapiers_active,'0');assert.equal(before.nervs_active,'1');
 assert.equal(before.rapier_mode,'AirBreathing');
 const after=sampleAt(rows,clock,2).row;
 assert.equal(after.rapiers_active,'1');assert.equal(after.rapier_mode,'ClosedCycle');
});

// ---------------------------------------------------- analysis & graphs ---
import { buildSeries, segments, findMoments, condenseEvents, classifyEvent, parseDetail, assessSituation, bankSign, availablePresets, defaultCharts, unitFor, isBankCommand, BANK_COMMAND_SIGN } from './replay-analysis.js';
import { niceTicks, formatValue } from './replay-charts.js';

const flightRows = (count, fn) => Array.from({length: count}, (_, i) => ({ ut: String(100 + i), mission_time: String(i), program: 'reentry', step: 'cruise', vessel_status: 'FLYING', ...fn(i) }));

test('series drop constants, gap sentinels, and turn modes into state lanes', () => {
  const rows = flightRows(5, i => ({ altitude: String(1000 - i * 10), mass: '30', gpws_clearance_margin: i < 2 ? '999999' : String(100 + i), terminal_phase: i < 3 ? 'inactive' : 'final', wheel_brakes: i > 2 ? 'True' : 'False' }));
  const series = buildSeries(rows);
  assert.equal(series.get('altitude').type, 'numeric');
  assert.equal(series.has('mass'), false, 'constant columns are not graphable');
  const margin = series.get('gpws_clearance_margin').values;
  assert.ok(Number.isNaN(margin[0]) && margin[4] === 104);
  assert.deepEqual(series.get('terminal_phase').labels, ['inactive', 'final']);
  assert.deepEqual(series.get('wheel_brakes').labels, ['off', 'on']);
  assert.equal(unitFor('vertical_speed'), 'm/s'); assert.equal(unitFor('aoa_target'), '°'); assert.equal(unitFor('radar_altitude'), 'm');
});

test('presets keep only present keys and defaults follow the program', () => {
  const rows = flightRows(4, i => ({ altitude: String(i), aoa_actual: String(i), aoa_target: String(i * 2), steering_mode: 'aoa' }));
  const series = buildSeries(rows);
  const aoa = availablePresets(series).find(p => p.id === 'aoa');
  assert.deepEqual(aoa.keys, ['aoa_actual', 'aoa_target']);
  assert.equal(defaultCharts(series, 'reentry')[0].title, 'Altitude & terrain');
  assert.ok(series.has('_aoa_error'));
});

test('bank sign convention is detected from opposite-signed roll', () => {
  const rows = flightRows(20, i => ({ bank_target: String(i % 2 ? 30 : -30), roll: String(i % 2 ? -29 : 29) }));
  assert.equal(bankSign(rows), -1);
  const situation = assessSituation(rows, rows.map((_, i) => i), 5, { ...rows[5], steering_mode: 'aoa', aoa_actual: '10', aoa_target: '10', dynamic_pressure: '.1' }, { bankSign: -1 });
  const bank = situation.items.find(item => item.label === 'Bank tracking');
  assert.equal(bank.level, 'good');
});

test('phase segments and touchdown moment carry sink rate', () => {
  const rows = flightRows(6, i => ({ step: i < 3 ? 'final' : 'rollout', vessel_status: i < 4 ? 'FLYING' : 'LANDED', vertical_speed: i < 4 ? '-3.2' : '0', surface_speed: String(80 - i * 20), radar_altitude: String(Math.max(0, 30 - i * 8)) }));
  const clock = rows.map((_, i) => i);
  assert.deepEqual(segments(rows, clock).map(s => [s.label, s.start, s.end]), [['final', 0, 3], ['rollout', 3, 5]]);
  const moments = findMoments(rows, clock);
  const touchdown = moments.find(m => m.kind === 'touchdown');
  assert.equal(touchdown.time, 4); assert.equal(touchdown.level, 'caution'); assert.match(touchdown.detail, /sink 3\.2 m\/s/);
  assert.ok(moments.some(m => m.kind === 'stop'));
});

test('events are classified, details parsed, and repeats condensed', () => {
  assert.equal(classifyEvent({ event: 'takeoff_sample' }), 'trace');
  assert.equal(classifyEvent({ event: 'terminal_go_around' }), 'warning');
  assert.equal(classifyEvent({ event: 'gpws_state', detail: 'value=pullup|clearance=40' }), 'warning');
  assert.equal(classifyEvent({ event: 'gpws_state', detail: 'value=normal' }), 'mode');
  assert.equal(classifyEvent({ event: 'pdi_thrust_saturation', detail: 'active=False|vertical_margin=2' }), 'mode');
  assert.equal(classifyEvent({ event: 'runway_selected' }), 'decision');
  assert.deepEqual(parseDetail('location=KSC|runway=09'), [{ key: 'location', value: 'KSC' }, { key: 'runway', value: '09' }]);
  const events = [1, 2, 3].map(t => ({ mission_time: String(t), event: 'status', detail: `message=Brakes ON|airspeed=${130 - t}` })).concat([{ mission_time: '4', event: 'step', detail: 'value=landing' }]);
  const condensed = condenseEvents(events, e => Number(e.mission_time));
  assert.equal(condensed.length, 2); assert.equal(condensed[0].count, 3); assert.equal(condensed[0].end, 3);
});

test('situation flags TEAM energy deficit and GPWS pull-up', () => {
  const row = { vessel_status: 'FLYING', altitude: '900', radar_altitude: '300', airspeed: '150', vertical_speed: '-20', terminal_phase: 'final', terminal_energy_margin: '-300',
    gpws_state: 'pullup', gpws_pullup_active: 'True', gpws_worst_clearance: '80', gpws_required_clearance: '150', gpws_clearance_margin: '-70', steering_mode: 'aerostr' };
  const { headline, items } = assessSituation([row], [0], 0, row);
  assert.match(headline, /300 m above ground/);
  assert.equal(items[0].level, 'warning');
  assert.ok(items.some(item => item.label === 'Terrain' && /PULL-UP/.test(item.text)));
  assert.ok(items.some(item => item.label === 'TEAM energy' && item.level === 'warning'));
});

test('graph axis ticks are round and values compact', () => {
  assert.deepEqual(niceTicks(0, 100, 4), [0, 25, 50, 75, 100]);
  assert.deepEqual(niceTicks(-3, 7, 4), [-2.5, 0, 2.5, 5]);
  assert.equal(formatValue(123456), '123k'); assert.equal(formatValue(2.3456, 3), '2.35');
});

test('POS bank commands are expected opposite to roll and tracked against smooth_bank', () => {
  assert.equal(BANK_COMMAND_SIGN, -1);
  assert.equal(bankSign([]), -1, 'logs without bank data keep the POS convention');
  const same = flightRows(80, i => ({ bank_target: String(i % 2 ? 30 : -30), roll: String(i % 2 ? 29 : -29) }));
  assert.equal(bankSign(same), 1, 'a log that clearly uses the same sign is respected');
  for (const key of ['bank_target', 'smooth_bank', 'entry_bank_command', 'aoa_roll_command', 'handback_applied_bank']) assert.ok(isBankCommand(key), key);
  for (const key of ['envelope_max_bank', 'entry_predictive_bank', 'roll']) assert.ok(!isBankCommand(key), key);
  // Target jumped to 60°, the rate-limited command is at 20°, roll follows it.
  const row = { vessel_status: 'FLYING', steering_mode: 'aoa', aoa_actual: '18', aoa_target: '18', dynamic_pressure: '.05', bank_target: '60', smooth_bank: '20', roll: '-19.5' };
  const bank = assessSituation([row], [0], 0, row, { bankSign: -1 }).items.find(item => item.label === 'Bank tracking');
  assert.equal(bank.level, 'good'); assert.match(bank.text, /\+19\.5° flown vs \+20\.0° commanded.*heading to \+60\.0°/);
  const thin = assessSituation([row], [0], 0, { ...row, roll: '0', dynamic_pressure: '.002' }, { bankSign: -1 }).items.find(item => item.label === 'Bank tracking');
  assert.equal(thin.level, 'info'); assert.match(thin.text, /not graded/);
});
