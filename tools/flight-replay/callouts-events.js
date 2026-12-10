// Radio exchanges triggered by POS decision events (events.csv). Each handler
// gets the parsed detail and `say`. Viewer-invented phraseology, modelled on
// real flight-control habits: report, acknowledge, read back.
import { humanize } from './replay-analysis.js';

export const eventDetail = detail => Object.fromEntries(String(detail || '').split('|').filter(Boolean)
  .map(part => { const at = part.indexOf('='); return at < 0 ? ['value', part] : [part.slice(0, at), part.slice(at + 1)]; }));

const num = value => value === undefined || value === '' ? NaN : Number(value);
const yes = value => /^(true|1)$/i.test(String(value ?? ''));
const words = value => humanize(value || 'unknown').toLowerCase();
const runwayName = text => String(text || '').replace(/_/g, ' runway ').replace(/-/g, ' ');
const distance = metres => metres >= 2000 ? `${Math.round(metres / 1000)} kilometres` : `${Math.round(metres)} metres`;
const orbit = d => `${Math.round(num(d.apoapsis) / 1000)} by ${Math.round(num(d.periapsis) / 1000)} kilometres`;
const ABORT_NAMES = {
  runway_abort: 'runway abort', rtls: 'return to launch site', atr: 'abort to runway', ato: 'abort to orbit',
  aed: 'abort with early deorbit', edr: 'emergency deorbit and return', ati: 'abort to island', contingency_abort: 'contingency abort',
};
const abortName = mode => ABORT_NAMES[String(mode).toLowerCase()] || words(mode);
const sentence = text => text.charAt(0).toUpperCase() + text.slice(1);
// Engines out from the scenario text, e.g. "4RO; 2NO;".
const enginesOut = scenario => [[/(\d)RO/, 'RAPIER'], [/(\d)NO/, 'NERV']]
  .map(([pattern, name]) => { const found = String(scenario || '').match(pattern); return found ? `${found[1]} ${name}${found[1] > 1 ? 's' : ''} out` : ''; })
  .filter(Boolean).join(', ');

// Countdown and closing-range marks, spoken when a sample first passes one.
const BURN_MARKS = [600, 300, 120, 60, 30, 10];
const DOCK_MARKS = [100, 50, 20, 10, 5, 2, 1];
function crossed(state, key, value, marks) {
  const before = state.get(key);
  state.set(key, value);
  return Number.isFinite(before) ? marks.filter(mark => before > mark && value <= mark).at(-1) : undefined;
}

export const EVENT_CALLS = {
  // ------------------------------------------------------------ takeoff
  takeoff_preflight_policy: (d, { say }) => say('TOWER', 'Poseidon, Tower, preflight checks in work. Hold position.'),
  departure_takeoff_held: (d, { say }) => say([['FIDO', `Flight, FIDO, hold, hold, hold. Departure is ${words(d.reason)}.`], ['FLIGHT', 'Copy, we are holding.']], { priority: 'caution' }),
  takeoff_spool_state: (d, { say }) => d.status === 'waiting' && say('PROP', 'Engines spooling.', { cooldown: 120 }),
  takeoff_brake_release: (d, { say }) => say([['PROP', 'Thrust stable, all engines.'], ['CREW', 'Brake release. Rolling.']], { cooldown: 60 }),
  v1: (d, { say }) => say('FIDO', 'V one. Committed.'),
  takeoff_screen_height: (d, { say }) => say('FIDO', 'Positive climb.', { cooldown: 60 }),
  // A departure can have dozens of waypoints: say the route and its end.
  departure_waypoint: (d, { say, state }) => {
    if (!state.has('route')) say('FIDO', `Departure route, ${d.count} waypoints.`);
    else if (num(d.index) === num(d.count) - 1) say('FIDO', 'Last departure waypoint.');
    state.set('route', true);
  },

  // ------------------------------------------------------------ ascent and aborts
  orbit_target: (d, { say }) => say('FIDO', `Target orbit ${orbit(d)}, inclination ${d.inclination}.`),
  abort_detected: (d, { say }) => say([
    ['PROP', `Flight, PROP, engine failure. ${enginesOut(d.scenario) || 'Thrust lost'}.`],
    ['FIDO', `Flight, FIDO, recommend ${abortName(d.mode)}.`],
    ['FLIGHT', `All stations, abort, abort. ${sentence(abortName(d.mode))}.`],
    ['CAPCOM', `Poseidon, Control, ${abortName(d.mode)}.`],
    ['CREW', `Poseidon copies, ${abortName(d.mode)}.`],
  ], { priority: 'warning', key: 'abort', cooldown: 30 }),
  recovery_engine_failure: (d, { say }) => say('PROP', `${String(d.kind).toUpperCase()} failure.`, { priority: 'warning', key: `engine:${d.kind}`, cooldown: 20 }),
  recovery_engine_isolation: (d, { say }) => say('PROP', `Failed ${String(d.kind).toUpperCase()} isolated.`),
  recovery_engine_limit: (d, { say }) => say('PROP', `${String(d.kind).toUpperCase()} limited to ${d.limit} percent for symmetric thrust.`),
  recovery_mode: (d, { say }) => say([['FIDO', `Flight, FIDO, ${abortName(d.from)} no longer holds, ${words(d.reason)}.`], ['FLIGHT', `New mode, ${abortName(d.to)}.`]], { priority: 'caution' }),
  recovery_fallback: (d, { say }) => say('FLIGHT', `Falling back to ${abortName(d.to)}, ${words(d.reason)}.`, { priority: 'warning' }),
  contingency_escalation: (d, { say }) => say('FLIGHT', 'All stations, we are in a contingency.', { priority: 'warning' }),
  rtls_phase: (d, { say }) => d.to && say('FIDO', { takeoff_escape: 'Escaping the departure end.', turnback: 'Turning back for the launch site.', handoff: 'Return handoff to the terminal area.', complete: 'Return to launch site complete.' }[d.to] || `Return, ${words(d.to)}.`, { key: `rtls:${d.to}`, cooldown: 60 }),
  recovery_phase: (d, { say }) => d.to && d.mode !== 'rtls' && say('FIDO', `${sentence(abortName(d.mode))}: ${words(d.to)}.`, { key: `recovery:${d.mode}:${d.to}`, cooldown: 60 }),
  recovery_return_verified: (d, { say }) => say('FIDO', `Return orbit verified, periapsis ${Math.round(num(d.periapsis) / 1000)} kilometres.`),
  atr_runway_selected: (d, { say }) => say([['FIDO', `Abort runway ${d.location} ${d.runway}, ${distance(num(d.distance_m))}.`], ['CAPCOM', `Poseidon, your runway is ${d.location} ${d.runway}.`], ['CREW', `${d.location} ${d.runway}, Poseidon.`]]),
  recovery_handoff_received: (d, { say }) => say([['FLIGHT', `All stations, we are still in ${abortName(d.mode)}.`], ['FIDO', 'Copy, recovery targets carried over.']], { priority: 'caution', key: 'handoff', cooldown: 60 }),
  recovery_outcome: (d, { say }) => say('FLIGHT', yes(d.success) ? 'Abort recovery complete. Good work, everyone.' : 'Abort recovery has failed.', { priority: yes(d.success) ? 'info' : 'warning' }),
  contingency_phase: (d, { say }) => d.to && say('FIDO', `Contingency: ${words(d.to)}.`, { priority: /ditch|emergency/.test(d.to) ? 'warning' : 'info', key: `contingency:${d.to}`, cooldown: 180 }),
  contingency_degraded: (d, { say }) => say('FIDO', `Flight, FIDO, ${words(d.reason)}.`, { priority: 'warning', cooldown: 120 }),

  // ------------------------------------------------------------ maneuvers
  maneuver_plan_requested: (d, { say }) => say('FIDO', `Planning ${words(d.command)}, ${words(d.mode)}.`),
  maneuver_execute_requested: (d, { say }) => say([['FIDO', `Maneuver loaded, delta V ${num(d.dv).toFixed(1)} metres per second.`], ['CAPCOM', 'Poseidon, you are go for the burn.'], ['CREW', 'Go for the burn, Poseidon.']], { cooldown: 30 }),
  maneuver_phase: (d, { say }) => {
    // Alignment and coast alternate while the autopilot settles; say them rarely.
    const call = { aligning: ['GNC', 'Maneuvering to burn attitude.'], coasting: ['GNC', 'Burn attitude. Holding.'], burning: ['PROP', 'Ignition. Good burn.'] }[d.to];
    if (call) say(call[0], call[1], { key: `maneuver:${d.to}`, cooldown: d.to === 'burning' ? 10 : 600 });
  },
  maneuver_sample: (d, { say, state }) => {
    if (d.phase === 'burning') return;
    const mark = crossed(state, 'tig', num(d.eta), BURN_MARKS);
    if (mark) say('FIDO', `T I G minus ${mark >= 120 ? `${mark / 60} minutes` : `${mark} seconds`}.`, { key: `tig:${mark}` });
  },
  maneuver_execution_returned: (d, { say }) => say([['PROP', 'Cutoff.'], ['GNC', `Burn residual ${num(d.last_remaining_dv).toFixed(2)} metres per second.`], ['FIDO', `New orbit ${orbit(d)}.`]], { cooldown: 10 }),

  // ------------------------------------------------------------ deorbit
  deorbit_plan_started: (d, { say }) => say('FIDO', `Computing deorbit for ${runwayName(d.target)}.`),
  deorbit_plan_ready: (d, { say, goPoll }) => {
    say('FIDO', `Flight, FIDO, deorbit solution ready, delta V ${num(d.dv).toFixed(0)}.`, { cooldown: 30 });
    goPoll('deorbit burn');
  },
  deorbit_rejected: (d, { say }) => say('FIDO', `Flight, FIDO, no go for deorbit: ${words(d.reason)}.`, { priority: 'caution', cooldown: 10 }),
  deorbit_execute_start: (d, { say }) => say([['CAPCOM', `Poseidon, deorbit burn, ${num(d.duration_s).toFixed(0)} seconds, ${num(d.dv).toFixed(0)} metres per second.`], ['CREW', 'Copy, burn is in work.']], { cooldown: 30 }),
  deorbit_execution_result: (d, { say }) => yes(d.success)
    ? say([['PROP', 'Deorbit burn complete.'], ['FIDO', `Good burn. Periapsis ${Math.round(num(d.achieved_pe) / 1000)} kilometres.`], ['CAPCOM', 'Poseidon, no trim required.']], { key: 'deorbit-result' })
    : say('FIDO', `Deorbit burn not completed: ${words(d.reason)}.`, { priority: 'warning', key: 'deorbit-result' }),

  // ------------------------------------------------------------ entry
  entry_target: (d, { say }) => say('FIDO', 'Entry target loaded.', { cooldown: 300 }),
  entry_guidance_mode: (d, { say }) => d.to === 'basic'
    ? say('GNC', `Flight, GNC, predictive guidance unavailable, ${words(d.reason)}. We are on basic.`, { priority: 'caution', cooldown: 60 })
    : say('GNC', 'Predictive entry guidance engaged.', { cooldown: 60 }),
  entry_turn_side: (d, { say }) => d.to && (d.from
    ? say([['GNC', `Roll reversal, ${d.from} to ${d.to}.`], ['FIDO', 'Copy the reversal.']], { key: `reversal:${d.to}`, cooldown: 20 })
    : say('GNC', `First roll command, ${d.to}.`, { key: 'first-roll', cooldown: 300 })),
  entry_prediction_freeze: (d, { say }) => yes(d.active) && say('GNC', `Bank frozen at ${Math.abs(num(d.held_bank)).toFixed(0)} degrees.`, { key: 'freeze', cooldown: 120 }),
  entry_upset_pullup: (d, { say }) => say('GNC', 'Flight, GNC, upset recovery in progress.', { priority: 'warning', cooldown: 15 }),
  upset_recovered: (d, { say }) => say('GNC', 'Upset recovered, back in control.', { cooldown: 15 }),
  entry_automatic_target: (d, { say }) => say('FIDO', `Guidance is picking ${runwayName(d.runway)}.`, { cooldown: 60 }),
  runway_selected: (d, { say }) => say([['CAPCOM', `Poseidon, landing site ${d.location}, runway ${d.runway}.`], ['CREW', `${d.location} ${d.runway}, Poseidon copies.`]], { key: `runway:${d.location}:${d.runway}`, cooldown: 600 }),
  aerobrake_armed: (d, { say }) => say('FIDO', `Aerobrake armed, periapsis ${Math.round(num(d.periapsis) / 1000)} kilometres.`),
  aerobrake_atmosphere_entry: (d, { say }) => say('FIDO', 'Aerobrake pass, we are in the atmosphere.'),

  // ------------------------------------------------------------ terminal area and landing
  team_handoff: (d, { say, goPoll }) => {
    say('FIDO', Number.isFinite(num(d.distance)) ? `Terminal area interface, ${distance(num(d.distance))} to go.` : 'Terminal area interface.', { key: 'team', cooldown: 120 });
    goPoll('landing');
  },
  terminal_energy_assist: (d, { say }) => {
    const text = { route_deficit: 'short on energy for the route, adding thrust', descent_recovery: 'recovering the descent', speed_floor: 'holding the speed floor', go_around: 'go around power' }[d.to];
    if (text) say('PROP', `Powered assist, ${text}.`, { key: `assist:${d.to}`, cooldown: 60 });
  },
  terminal_fuel_dump: (d, { say }) => say('PROP', yes(d.active) ? 'Fuel dump open.' : 'Fuel dump closed.', { key: `dump:${d.active}`, cooldown: 60 }),
  // The event repeats, and the brake can cycle quickly. Report a position that
  // differs from the last one reported, at most every 30 seconds.
  approach_brake: (d, { say, state, heard }) => {
    const out = yes(d.command);
    if (out === (state.get('brake') ?? false) || heard('speedbrake', 30)) return;
    state.set('brake', out);
    say('GNC', out ? 'Speed brake out.' : 'Speed brake in.', { key: 'speedbrake', cooldown: 30 });
  },
  terminal_pitch_saturation: (d, { say }) => yes(d.active) && say('GNC', 'Flight, GNC, pitch command is saturated.', { priority: 'caution', key: 'saturated', cooldown: 60 }),
  landing_gate_ready: (d, { say }) => say('GNC', 'Landing gate ready.', { key: 'gate', cooldown: 60 }),
  landing_handoff: (d, { say }) => say([['GNC', 'Autoland engaged.'], ['TOWER', 'Poseidon, runway is clear, you are cleared to land.'], ['CREW', 'Cleared to land, Poseidon.']], { key: 'cleared', cooldown: 60 }),
  landing_pullup_start: (d, { say }) => say('CREW', 'Preflare.', { cooldown: 30 }),
  landing_flare_start: (d, { say }) => say('CREW', 'Flare.', { cooldown: 30 }),
  landing_commit_rejected: (d, { say }) => say('GNC', 'Landing gate refused, not stable.', { priority: 'caution' }),
  landing_contact_state: (d, { say }) => /bounce|recontact/.test(d.state) && say('TOWER', d.state === 'bounce' ? 'Bounce.' : 'Back on the runway.', { priority: d.state === 'bounce' ? 'caution' : 'info', cooldown: 4 }),
  landing_outcome: (d, { say, heard, mark }) => yes(d.success)
    ? say([...(heard('stop') ? [] : [['CREW', 'Control, Poseidon, wheels stop.']]), ['CAPCOM', 'Copy wheels stop, Poseidon. Welcome home.'], ['FLIGHT', 'All stations, begin safing.'], ['PROP', 'Engines safe.'], ['EECOM', 'Systems safe.'], ['INCO', 'Recorder stays on.']], { key: 'outcome', cooldown: 60 }, mark('stop'))
    : say([['TOWER', `Poseidon, ${words(d.reason)}. Emergency crews rolling.`], ['FLIGHT', 'All stations, lock the doors. Save your data.']], { priority: 'warning', key: 'outcome', cooldown: 60 }),
  runway_parked: (d, { say }) => say('CREW', 'Parked. Brakes set, autopilot off.'),

  // ------------------------------------------------------------ powered descent
  landing_admission: (d, { say }) => say('FIDO', yes(d.valid) ? `Landing method ${words(d.method)}, approved.` : `Flight, FIDO, landing not accepted: ${words(d.reason)}.`, { priority: yes(d.valid) ? 'info' : 'caution', key: `admission:${d.valid}`, cooldown: 60 }),
  duna_landing_phase: (d, { say }) => say('GNC', { pitch_prep: 'Preparing to pitch up.', pitch_up: 'Pitching up.', brake: 'Braking burn.', pitch_over: 'Pitching over.', settle: 'Settling onto the wheels.' }[d.phase] || `${words(d.phase)}.`, { key: `duna:${d.phase}`, cooldown: 60 }),
  duna_brake_commit: (d, { say }) => say([['FIDO', `Brake gate, ${distance(num(d.clearance_m))} above ground.`], ['FLIGHT', 'Go for powered descent.']], { key: 'brake-gate', cooldown: 120 }),

  // ------------------------------------------------------------ rendezvous and docking
  rendezvous_target: (d, { say }) => say('FIDO', `Rendezvous target ${d.name}, range ${distance(num(d.distance_m))}.`),
  rendezvous_plan_ready: (d, { say }) => say('FIDO', `Rendezvous plan ready, ${d.nodes} burns.`),
  rendezvous_state: (d, { say }) => say('FIDO', `Rendezvous: ${words(d.phase)}.`, { priority: d.phase === 'failed' ? 'caution' : 'info', key: `rendezvous:${d.phase}`, cooldown: 60 }),
  docking_state: (d, { say }) => yes(d.paused)
    ? say([['GNC', 'Station keeping.'], ['FLIGHT', 'Hold position.']], { priority: 'caution', key: 'dock-hold', cooldown: 20 })
    : say([['GNC', `Docking, ${words(d.phase)}.`], ...(d.phase === 'final' ? [['CAPCOM', 'Poseidon, you are go for docking.'], ['CREW', 'Go for docking.']] : [])], { key: `dock:${d.phase}`, cooldown: 30 }),
  docking_sample: (d, { say, state }) => {
    const mark = crossed(state, 'dock', num(d.axial_m), DOCK_MARKS);
    if (mark) say('CREW', `${mark} metre${mark > 1 ? 's' : ''}.`, { key: `range:${mark}`, cooldown: 30 });
  },
  docking_end: (d, { say }) => d.result === 'docked' || d.value === 'docked'
    ? say([['CREW', 'Capture. We have hard dock.'], ['CAPCOM', 'Copy hard dock, nice flying.']])
    : say('GNC', `Docking ended: ${String(d.result || d.value || 'stopped').split(';')[0]}.`, { priority: 'caution' }),
};
