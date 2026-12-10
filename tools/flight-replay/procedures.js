// Flight-control checklists that tick themselves off from the flight log.
// Each step names the console that owns it and how the log shows it done.
// A step the log never showed stays open; nothing here commands the vehicle.
import { eventDetail } from './callouts-events.js';

const num = (row, key) => row?.[key] === undefined || row[key] === '' ? NaN : Number(row[key]);
const yes = value => /^(true|1)$/i.test(String(value ?? ''));
const flying = row => /^(flying|sub_orbital|orbiting|escaping)$/i.test(row?.vessel_status || '');
const down = row => /^(landed|splashed)$/i.test(row?.vessel_status || '');
const step = (...names) => (row, log) => names.some(name => log.steps.has(name));
const event = (name, match = () => true) => (row, log) => (log.events.get(name) || []).some(match);
const sample = test => row => !!row && test(row);
const any = (...tests) => (row, log) => tests.some(test => test(row, log));
const entering = row => /reentry|Deorbit|TEAM/.test(row.step || '');

// `starts` opens the checklist; `steps` are [station, text, done].
export const PROCEDURES = [
  { id: 'takeoff', title: 'Takeoff', starts: step('launch', 'rotate'), steps: [
    ['FLIGHT', 'Preflight go / no-go', any(event('takeoff_preflight_policy'), step('launch'))],
    ['PROP', 'Engines spooled and stable', event('takeoff_brake_release')],
    ['TOWER', 'Brake release', any(event('takeoff_brake_release'), sample(r => r.step === 'launch' && num(r, 'surface_speed') > 5))],
    ['FIDO', 'V1, committed', event('v1')],
    ['FIDO', 'Rotate', any(step('rotate'), event('takeoff_rotation'))],
    ['TOWER', 'Liftoff', any(event('takeoff_liftoff'), sample(r => r.program === 'ascent' && flying(r)))],
    ['FIDO', 'Clear of screen height', any(event('takeoff_screen_height'), step('ascent_alignment', 'speed_build'))],
  ] },
  { id: 'ascent', title: 'Ascent to orbit', starts: step('ascent_alignment', 'speed_build', 'high_altitude_climb'), steps: [
    ['GNC', 'Ascent heading', step('ascent_alignment', 'speed_build')],
    ['FIDO', 'Speed build', step('speed_build')],
    ['FIDO', 'High altitude climb', step('high_altitude_climb')],
    ['PROP', 'RAPIERs to closed cycle', sample(r => r.program === 'ascent' && /closed/i.test(r.rapier_mode || ''))],
    ['PROP', 'NERV assist', sample(r => r.program === 'ascent' && yes(r.nervs_active))],
    ['FIDO', 'Apoapsis build', step('apoapsis_build')],
    ['FIDO', 'Above the atmosphere', sample(r => r.program === 'ascent' && r.body === 'Kerbin' && num(r, 'altitude') > 70000)],
    ['FIDO', 'Stable orbit', sample(r => r.program === 'ascent' && /orbiting/i.test(r.vessel_status || ''))],
  ] },
  { id: 'abort', title: 'Abort', starts: any(event('abort_detected'), event('recovery_engine_failure'), event('recovery_handoff_received'), event('recovery_outcome'), event('rtls_phase')), steps: [
    ['PROP', 'Engine failure confirmed', any(event('recovery_engine_failure'), event('abort_detected'))],
    ['FLIGHT', 'Abort mode selected', event('abort_detected')],
    ['PROP', 'Failed engine isolated', any(event('recovery_engine_isolation'), event('recovery_engine_limit'))],
    ['FIDO', 'Turnback or replan', any(event('rtls_phase'), event('recovery_phase'), event('contingency_phase'))],
    ['PROP', 'Fuel dumped to landing mass', any(event('terminal_fuel_dump'), event('contingency_fuel_dump'))],
    ['FIDO', 'Landing site chosen', any(event('atr_runway_selected'), event('runway_selected'), event('contingency_emergency_target'))],
    ['GNC', 'Terminal area handoff', any(event('rtls_phase', d => d.to === 'handoff'), event('recovery_phase', d => d.to === 'TEAM'), step('TEAM'))],
    ['FLIGHT', 'Recovery outcome', any(event('recovery_outcome'), event('landing_outcome'), event('recovery_phase', d => d.to === 'complete'), event('contingency_phase', d => d.to === 'complete'))],
  ] },
  { id: 'burn', title: 'Orbital burn', starts: any(event('maneuver_phase'), event('maneuver_execute_requested')), steps: [
    ['FIDO', 'Maneuver node loaded', any(event('maneuver_execute_requested'), event('maneuver_phase'))],
    ['GNC', 'Burn attitude', event('maneuver_phase', d => d.to === 'aligning')],
    ['GNC', 'Aligned and holding', event('maneuver_phase', d => d.to === 'coasting' || d.to === 'waiting')],
    ['PROP', 'Ignition', event('maneuver_phase', d => d.to === 'burning')],
    ['PROP', 'Cutoff', any(event('maneuver_execution_returned'), event('deorbit_execution_result'))],
    ['FIDO', 'Residuals and new orbit', any(event('maneuver_execution_returned'), event('deorbit_execution_result'))],
  ] },
  { id: 'rendezvous', title: 'Rendezvous and docking', starts: any(event('rendezvous_state'), event('rendezvous_target'), event('docking_state')), steps: [
    ['FIDO', 'Target set', any(event('rendezvous_target'), event('docking_state'))],
    ['FIDO', 'Burns planned', any(event('rendezvous_plan_ready'), event('docking_state'))],
    ['GNC', 'Velocity matched', event('docking_state', d => d.phase === 'velocity match' || d.phase === 'stand-off')],
    ['GNC', 'Approach gate', event('docking_state', d => d.phase === 'approach gate')],
    ['CAPCOM', 'Go for docking, final approach', event('docking_state', d => d.phase === 'final')],
    ['CREW', 'Capture and hard dock', event('docking_end', d => d.result === 'docked' || d.value === 'docked')],
  ] },
  { id: 'deorbit', title: 'Deorbit', starts: any(step('Deorbit'), event('deorbit_plan_started')), steps: [
    ['FIDO', 'Landing site selected', any(event('runway_selected'), event('deorbit_plan_started'))],
    ['FIDO', 'Burn solution', event('deorbit_plan_ready')],
    ['FLIGHT', 'Go / no-go for the burn', event('deorbit_execute_start')],
    ['GNC', 'Burn attitude', any(event('maneuver_phase', d => d.to === 'aligning'), event('deorbit_execute_start'))],
    ['PROP', 'Deorbit burn', event('deorbit_execute_start')],
    ['FIDO', 'Periapsis verified', event('deorbit_execution_result', d => yes(d.success))],
    ['FLIGHT', 'Entry interface', sample(r => entering(r) && r.body === 'Kerbin' && flying(r) && num(r, 'altitude') < 70000 && num(r, 'vertical_speed') < 0)],
  ] },
  { id: 'entry', title: 'Entry', starts: sample(r => /reentry/.test(r.step || '') && flying(r) && num(r, 'altitude') < 70000), steps: [
    ['GNC', 'Entry attitude established', sample(r => entering(r) && num(r, 'aoa_actual') > 10)],
    ['GNC', 'Entry guidance running', any(event('entry_guidance_mode'), event('entry_bank_prediction'), sample(r => entering(r) && num(r, 'entry_energy_reference') > 0))],
    ['GNC', 'First roll command', any(event('entry_turn_side'), sample(r => entering(r) && Math.abs(num(r, 'roll')) > 20 && num(r, 'altitude') < 60000))],
    ['GNC', 'Roll reversal', event('entry_turn_side', d => d.from && d.to)],
    ['CREW', 'Below Mach 5', sample(r => entering(r) && flying(r) && num(r, 'mach') < 5 && num(r, 'mach') > 0)],
    ['CREW', 'Mach 2.5, air data', sample(r => entering(r) && flying(r) && num(r, 'mach') < 2.5 && num(r, 'mach') > 0)],
    ['FIDO', 'Terminal area handoff', any(event('team_handoff'), step('TEAM'))],
  ] },
  { id: 'approach', title: 'Approach and landing', starts: step('TEAM', 'landing'), steps: [
    ['CAPCOM', 'Runway confirmed', any(event('runway_selected'), sample(r => num(r, 'runway_heading') > 0))],
    ['GNC', 'Base leg', any(event('terminal_phase', d => d.to === 'base'), sample(r => r.terminal_phase === 'base'))],
    ['GNC', 'Final', any(event('terminal_phase', d => d.to === 'final'), sample(r => r.terminal_phase === 'final'))],
    ['CREW', 'Gear down, three green', sample(r => yes(r.terminal_gear))],
    ['TOWER', 'Cleared to land', any(event('landing_handoff'), step('landing'))],
    ['CREW', 'Flare', any(event('landing_flare_start'), event('landing_pullup_start'))],
    ['TOWER', 'Touchdown', sample(r => /TEAM|landing/.test(r.step || '') && down(r))],
    ['CREW', 'Wheels stop', sample(r => /TEAM|landing|end/.test(r.step || '') && down(r) && num(r, 'surface_speed') < 1)],
    ['FLIGHT', 'Safing', any(event('runway_parked'), event('landing_outcome', d => yes(d.success)), event('status', d => /Landing completed/.test(d.message || '')))],
  ] },
  { id: 'descent', title: 'Powered descent', starts: any(step('vacuum_node_review', 'vacuum_node_coast', 'vacuum_coast', 'vacuum_pdi'), event('duna_landing_phase')), steps: [
    ['FIDO', 'Landing admitted', any(event('landing_admission', d => yes(d.valid)), step('vacuum_node_coast', 'vacuum_coast'))],
    ['PROP', 'Descent orbit burn', any(step('vacuum_node_burn'), event('duna_landing_phase'))],
    ['FLIGHT', 'Powered descent initiation', any(step('vacuum_pdi'), event('duna_landing_phase', d => d.phase === 'brake'))],
    ['GNC', 'Pitch over', any(step('vacuum_pitch_over'), event('duna_landing_phase', d => d.phase === 'pitch_over'))],
    ['GNC', 'Over the pad', any(step('vacuum_translate', 'vacuum_terminal_align'), event('duna_landing_phase', d => d.phase === 'settle'))],
    ['CREW', 'Contact', sample(r => /vacuum|ATM_LAND/.test(r.step || '') && down(r))],
    ['FLIGHT', 'Landing outcome', event('landing_outcome')],
  ] },
];

export function createProcedures() {
  let log, state, row;
  function reset() {
    log = { steps: new Set(), events: new Map() };
    state = PROCEDURES.map(procedure => ({ procedure, opened: null, done: procedure.steps.map(() => null) }));
    row = null;
  }
  function check(time) {
    for (const entry of state) {
      if (entry.opened === null && entry.procedure.starts(row, log)) entry.opened = time;
      if (entry.opened === null) continue;
      entry.procedure.steps.forEach(([, , done], i) => { if (entry.done[i] === null && done(row, log)) entry.done[i] = time; });
    }
  }
  function feed(next, time) { row = next; if (next.step) log.steps.add(next.step); check(time); }
  function event(entry, time) {
    // The periodic samples carry no checklist evidence and would pile up.
    if (/_sample$/.test(entry.event)) return;
    const list = log.events.get(entry.event) || [];
    const detail = eventDetail(entry.detail);
    const key = JSON.stringify([detail.to, !!detail.from, detail.phase, detail.success, detail.valid, detail.result, detail.value, detail.message]);
    if (list.some(d => d.key === key)) return;
    list.push({ ...detail, key }); log.events.set(entry.event, list); check(time);
  }
  // Opened checklists, the most recently opened first.
  function list() {
    return state.filter(entry => entry.opened !== null).sort((a, b) => b.opened - a.opened).map(({ procedure, opened, done }) => {
      const latest = done.reduce((at, time, i) => time === null ? at : i, -1);
      const next = done.findIndex((time, i) => time === null && i > latest);
      return {
        id: procedure.id, title: procedure.title, opened, count: done.filter(time => time !== null).length,
        steps: procedure.steps.map(([station, text], i) => ({ station, text, time: done[i], status: done[i] !== null ? 'done' : i === next ? 'next' : i < latest ? 'unseen' : 'open' })),
      };
    });
  }
  reset();
  return { feed, event, list, reset };
}
