// The replay page's connections to the log server: opening a flight by name,
// following the log being written, comparing flights and being embedded in
// Mission Control. replay.js supplies the scene through `host`.
import { parseCsv } from './replay-csv.js';
import { replayClock, intervalAt } from './replay-timing.js';
import { buildSeries, segments, humanize, raw } from './replay-analysis.js';
import { createTail, fetchLog, liveStatus } from './replay-live.js';
import { alignFlight, resample, flightStats, runwayDistance, runwayReference, ALIGNMENTS } from './replay-compare.js';

const $ = id => document.getElementById(id);
const esc = value => String(value ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
const COLORS = ['#e883c6', '#4ad7a3', '#ff8a3d'];
const DASHES = [[6, 3], [2, 3], [9, 3, 2, 3]];
const number = value => Number.isFinite(value) ? value.toLocaleString(undefined, { maximumFractionDigits: Math.abs(value) >= 100 ? 0 : 1 }) : '—';
const signed = (value, digits = 0) => `${value >= 0 ? '+' : '−'}${Math.abs(value).toFixed(digits)}`;
const usable = rows => rows.filter(row => ['latitude', 'longitude', 'altitude'].every(key => row[key] !== '' && Number.isFinite(Number(row[key]))));

export function createExtras(host) {
  const params = new URLSearchParams(location.search);
  const embedded = params.get('embed') === '1';
  let tail = null, watcher = null, liveId = '', following = false, wanted = false;
  let compared = [], statsOfMain = null, alignmentChosen = false;
  document.body.classList.toggle('embed', embedded);

  // ------------------------------------------------------------ live ----
  function setFollowing(value) {
    following = value;
    const button = $('live');
    button.setAttribute('aria-pressed', String(wanted && following));
    button.textContent = !wanted ? '● Go live' : following ? '● LIVE' : '● Back to live';
  }
  function stopLive() { tail?.stop(); tail = null; clearInterval(watcher); wanted = false; liveId = ''; setFollowing(false); }

  function follow(id) {
    tail?.stop(); liveId = id;
    let pending = { rows: [], events: [] }, opened = false;
    tail = createTail(id, {
      onData: ({ rows, events, reset, caughtUp }) => {
        if (reset) { opened = false; pending = { rows: [], events: [] }; }
        if (!opened) {
          pending.rows.push(...rows); pending.events.push(...events);
          if (!caughtUp || usable(pending.rows).length < 2) { host.fail(`${id}: waiting for telemetry (needs medium or high logging)…`); return; }
          try { host.open(pending.rows, pending.events, `${id} · live`); } catch (error) { host.fail(error.message); return; }
          opened = true; pending = { rows: [], events: [] };
          liveId = id; wanted = true; setFollowing(true); host.pause(); host.refresh(true); host.seek(host.clock.at(-1));
          return;
        }
        if (rows.length || events.length) { host.append(rows, events); host.refresh(); }
      },
      onError: error => host.fail(error.message),
    });
  }

  // Follow the named flight, or whichever one kOS is writing right now. In
  // auto mode a newly started flight takes over.
  async function goLive(id = 'auto') {
    stopLive(); wanted = true; setFollowing(true);
    await host.ready();
    if (id !== 'auto') { follow(id); return; }
    const check = async () => {
      try {
        const { active, flights } = await liveStatus();
        if (active && active !== liveId) follow(active);
        else if (!liveId) host.fail(`Waiting for a log to be written… newest is ${flights[0]?.id || 'none'}. Start POS with medium or high logging.`);
      } catch (error) { host.fail(error.message); }
    };
    await check();
    watcher = setInterval(check, 3000);
  }

  $('live').onclick = () => {
    if (wanted && !following) { setFollowing(true); return; }
    if (wanted) { stopLive(); return; }
    goLive();
  };

  // Opening anything else by hand ends live following.
  for (const id of ['demo', 'engine-demo', 'load', 'sample-return']) $(id)?.addEventListener('click', stopLive);

  // --------------------------------------------------------- compare ----
  $('compare-align').innerHTML = ALIGNMENTS.map(([value, label]) => `<option value="${value}">${label}</option>`).join('');
  function phaseOptions() {
    if (!host.rows.length) return;
    const names = [...new Set(segments(host.rows, host.clock).map(s => s.label).filter(Boolean))];
    const chosen = $('compare-phase').value;
    $('compare-phase').innerHTML = names.map(name => `<option value="${esc(name)}">${esc(humanize(name))}</option>`).join('');
    if (names.includes(chosen)) $('compare-phase').value = chosen;
    else if (names.includes('TEAM')) $('compare-phase').value = 'TEAM';
  }

  function realign() {
    const mode = $('compare-align').value;
    $('compare-phase').hidden = mode !== 'phase';
    const main = { rows: host.rows, clock: host.clock };
    const ghosts = compared.map((flight, n) => {
      const { map, note } = alignFlight(main, flight, mode, $('compare-phase').value);
      flight.map = map; flight.note = note;
      const cache = new Map();
      return { label: flight.label, rows: flight.rows, clock: flight.clock, map, color: COLORS[n], dash: DASHES[n],
        values: key => {
          if (!cache.has(key)) {
            const spec = flight.series.get(key);
            cache.set(key, spec?.values ? resample(main.clock, flight.clock, spec.values, map) : null);
          }
          return cache.get(key);
        } };
    });
    host.setGhosts(ghosts);
    renderCompare();
  }

  function renderCompare() {
    $('compare-list').innerHTML = compared.map((flight, n) => `<div><i style="background:${COLORS[n]}"></i><span>${esc(flight.label)} <small class="hint">${esc(flight.note || '')}</small></span><button type="button" data-remove="${n}" aria-label="Remove ${esc(flight.label)}">×</button></div>`).join('');
    if (!compared.length) { $('compare-stats').innerHTML = ''; $('compare-delta').textContent = ''; return; }
    statsOfMain ||= flightStats(host.rows, host.clock);
    $('compare-stats').innerHTML = `<tr><th></th><th>This</th>${compared.map((f, n) => `<th style="color:${COLORS[n]}">${esc(f.label.replace('flight_', '#'))}</th>`).join('')}</tr>` +
      Object.keys(statsOfMain).map(key => `<tr><td>${esc(key)}</td><td>${number(statsOfMain[key])}</td>${compared.map(f => `<td>${number(f.stats[key])}</td>`).join('')}</tr>`).join('');
  }

  function addFlight(label, rows, events) {
    const valid = usable(rows);
    if (valid.length < 2) throw new Error(`${label} has no positions to compare.`);
    if (compared.length >= COLORS.length) compared.shift();
    const clock = replayClock(valid);
    compared.push({ label, rows: valid, events, clock, series: buildSeries(valid), stats: flightStats(valid, clock) });
    // Start with the first alignment that actually overlaps, unless one was chosen.
    if (compared.length === 1 && !alignmentChosen) {
      const main = { rows: host.rows, clock: host.clock };
      const overlaps = mode => {
        const { map } = alignFlight(main, compared[0], mode);
        return main.clock.some(time => Number.isFinite(map(time)));
      };
      $('compare-align').value = ['touchdown', 'liftoff', 'start'].find(overlaps) || 'start';
    }
    realign();
  }

  async function addById(id) {
    if (!host.rows.length || compared.some(f => f.label === id)) return;
    $('compare-delta').textContent = `Loading ${id}…`;
    try { const { rows, events } = await fetchLog(id); addFlight(id, rows, events); }
    catch (error) { $('compare-delta').textContent = error.message; }
  }

  $('compare-flight').onchange = event => { const id = event.target.value; event.target.value = ''; if (id) addById(id); };
  $('compare-file').onchange = async event => {
    const file = event.target.files[0]; if (!file || !host.rows.length) return;
    try { addFlight(file.name, parseCsv(await file.text()), []); } catch (error) { $('compare-delta').textContent = error.message; }
    event.target.value = '';
  };
  $('compare-align').onchange = () => { alignmentChosen = true; realign(); };
  $('compare-phase').onchange = realign;
  $('compare-list').onclick = event => {
    const index = event.target.closest('[data-remove]')?.dataset.remove;
    if (index != null) { compared.splice(Number(index), 1); realign(); }
  };

  // The list of flights comes from the logbook; without a server there is none.
  if (!embedded && location.protocol !== 'file:') fetch('api/logbook').then(response => response.ok ? response.json() : null).then(body => {
    if (!body) return;
    $('compare-flight').insertAdjacentHTML('beforeend', body.flights.filter(f => f.samples > 1).reverse().map(f =>
      `<option value="${esc(f.id)}">${esc(f.id)} · ${esc(f.program)} · ${esc(f.body)} · ${esc(f.runway)} · ${esc(f.outcome)}</option>`).join(''));
  }).catch(() => {});

  // ------------------------------------------------------------ hooks ----
  let lastDelta = 0;
  function update(time, row) {
    if (!compared.length || performance.now() - lastDelta < 150) return;
    lastDelta = performance.now();
    const reference = runwayReference(host.rows);
    $('compare-delta').textContent = compared.map(flight => {
      const other = flight.map(time);
      if (!Number.isFinite(other)) return `${flight.label}: no matching point here`;
      const sample = flight.rows[intervalAt(flight.clock, other)];
      const parts = ['altitude', 'airspeed', 'vertical_speed'].map((key, i) => {
        const delta = raw(row, key) - raw(sample, key);
        return Number.isFinite(delta) ? `${['alt', 'spd', 'vs'][i]} ${signed(delta, i ? 1 : 0)}` : '';
      });
      const range = reference ? runwayDistance(row, reference) - runwayDistance(sample, runwayReference(flight.rows) || reference) : NaN;
      if (Number.isFinite(range)) parts.push(`range ${signed(range)}`);
      return `${flight.label}: this flight ${parts.filter(Boolean).join('  ')}`;
    }).join('\n');
  }

  // A different main log invalidates the comparison.
  function opened() {
    compared = []; statsOfMain = null; renderCompare();
    setTimeout(phaseOptions, 0);
  }

  addEventListener('message', event => {
    if (event.origin === location.origin && event.data?.type === 'pos-seek' && host.rows.length) host.seek(event.data.time);
  });

  async function openById(id) {
    await host.ready();
    host.fail(`Loading ${id}…`);
    const { rows, events } = await fetchLog(id);
    host.open(rows, events, id);
    $('control-link').href = `mission.html?flight=${id}`;
    if (params.get('t')) host.seek(Number(params.get('t')));
    if (params.get('compare') === 'pick') { $('compare-panel').open = true; $('compare-flight').focus(); }
    else for (const other of (params.get('compare') || '').split(',').filter(Boolean)) await addById(other);
  }

  // Run after replay.js has finished setting itself up.
  setTimeout(() => {
    if (params.get('live')) goLive(params.get('live'));
    else if (params.get('flight')) openById(params.get('flight')).catch(error => host.fail(error.message));
  }, 0);

  return { update, opened: () => opened(), detach: () => { if (wanted) setFollowing(false); }, get following() { return wanted && following; } };
}
