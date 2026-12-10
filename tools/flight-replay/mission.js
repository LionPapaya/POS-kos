// Mission Control: console screens over a live or recorded flight log, with
// simulated controller calls and cockpit warnings. Each browser window reads
// the log itself, so several screens can sit on several monitors.
import { raw, SENTINEL, humanize, activeBankCommand, bankSign, classifyEvent, parseDetail } from './replay-analysis.js';
import { createTail, fetchLog, liveStatus } from './replay-live.js';
import { replayClock, intervalAt } from './replay-timing.js';
import { findAnomalies } from './replay-anomalies.js';
import { runwayDistance, runwayReference } from './replay-compare.js';
import { createCaller, stationBoard, poll, bodyGravity, STATIONS } from './callouts.js';
import { playRadio } from './radio.js';
import { createProcedures } from './procedures.js';

const $ = id => document.getElementById(id);
const params = new URLSearchParams(location.search);
const esc = value => String(value ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
const val = (row, key) => { const v = raw(row, key); return Math.abs(v) >= SENTINEL ? NaN : v; };
const on = value => /^(true|1)$/i.test(String(value ?? ''));
const fmt = (v, digits = 0) => Number.isFinite(v) ? v.toLocaleString(undefined, { maximumFractionDigits: digits, minimumFractionDigits: digits }) : '—';
const clockText = seconds => {
  if (!Number.isFinite(seconds)) return '--:--:--';
  const s = Math.max(0, Math.floor(seconds));
  return [s / 3600, s / 60 % 60, s % 60].map(part => String(Math.floor(part)).padStart(2, '0')).join(':');
};

// ------------------------------------------------------------- flight data
const data = { id: '', mode: 'live', rows: [], clock: [], events: [], cursor: -1, time: 0, age: Infinity, caughtUp: false, sign: -1, origin: NaN, anomalies: [] };
let tail = null, playing = false, playSpeed = 1, comm = [], dirty = true, lastAnomalyScan = 0;
const caller = createCaller(), procedures = createProcedures();
let nextEvent = 0;
const row = () => data.rows[data.cursor];
const eventTime = event => Number.isFinite(raw(event, 'ut')) ? raw(event, 'ut') - data.origin : NaN;

function clearFlight(id) {
  Object.assign(data, { id, rows: [], clock: [], events: [], cursor: -1, time: 0, age: Infinity, caughtUp: false, origin: NaN, anomalies: [] });
  comm = []; caller.reset(); procedures.reset(); nextEvent = 0; dirty = true;
  $('replay-link').href = id ? `index.html?${data.mode === 'live' ? 'live' : 'flight'}=${id}` : 'index.html';
}

function addRows(rows) {
  for (const sample of rows) {
    const ut = raw(sample, 'ut');
    if (!Number.isFinite(ut) || !Number.isFinite(raw(sample, 'altitude'))) continue;
    if (!Number.isFinite(data.origin)) data.origin = ut;
    const time = ut - data.origin;
    if (data.clock.length && time < data.clock.at(-1)) continue;
    data.rows.push(sample); data.clock.push(time);
  }
}

function deliver(calls, quiet) {
  if (!calls.length) return;
  if (!quiet) calls.forEach(speak);
  comm.push(...calls);
  dirty = true;
}

// Events up to `time`, in log order.
function drainEvents(time, quiet) {
  for (; nextEvent < data.events.length; nextEvent++) {
    const event = data.events[nextEvent], at = eventTime(event);
    if (at > time) break;
    if (!Number.isFinite(at)) continue;
    procedures.event(event, at);
    deliver(caller.event(event, at), quiet);
  }
}

// Move the "now" line forward, feeding every sample and event to the
// controllers. `quiet` catches up without anyone talking (backlog or a seek).
function advanceTo(index, quiet) {
  for (let i = data.cursor + 1; i <= index; i++) {
    drainEvents(data.clock[i], quiet);
    procedures.feed(data.rows[i], data.clock[i]);
    deliver(caller.feed(data.rows[i], data.clock[i]), quiet);
  }
  data.cursor = Math.max(data.cursor, index);
  // The closing events of a flight are often written after its last sample.
  if (data.mode !== 'live' && data.cursor === data.rows.length - 1) drainEvents(Infinity, quiet);
  if (data.mode === 'live') data.time = data.clock[data.cursor] ?? 0;
  if (comm.length > 600) comm = comm.slice(-500);
  dirty = true;
}

function followLive(id) {
  tail?.stop(); clearFlight(id);
  tail = createTail(id, {
    onData: ({ rows, events, reset, age, caughtUp }) => {
      if (reset) clearFlight(id);
      const before = data.rows.length;
      addRows(rows); data.events.push(...events); data.age = age;
      if (before < 200 && data.rows.length) { data.sign = bankSign(data.rows); caller.setBankSign(data.rows); }
      const quiet = !data.caughtUp || data.rows.length - before > 40;
      if (data.rows.length > before) advanceTo(data.rows.length - 1, quiet);
      // Events can reach the file after the last sample they belong to.
      // Docking logs hold events only, so the first event can start the clock.
      if (!Number.isFinite(data.origin) && data.events.length) data.origin = raw(data.events[0], 'ut');
      if (Number.isFinite(data.origin)) drainEvents(Infinity, quiet);
      if (!data.rows.length && data.events.length) data.time = eventTime(data.events.at(-1)) || 0;
      data.caughtUp ||= caughtUp;
      caller.link(age, data.time).forEach(call => { comm.push(call); speak(call); dirty = true; });
      dirty = true;
    },
    onError: error => { data.age = Infinity; setLink('nogo', error.message); },
  });
}

// "Live" watches for whichever flight is being written, including a new one.
async function watchForLive() {
  if (data.mode !== 'live') return;
  try {
    const { active, flights } = await liveStatus();
    if (active && active !== data.id) followLive(active);
    else if (!data.id) setLink('caution', `Nothing is being written. Newest: ${flights[0]?.id || 'none'}${flights[0] ? `, ${fmt(flights[0].age / 60)} min old` : ''}`);
  } catch (error) { setLink('nogo', error.message); }
}

async function openRecorded(id) {
  tail?.stop(); tail = null; clearFlight(id); setLink('caution', `Loading ${id}…`);
  const { rows, events } = await fetchLog(id);
  if (data.id !== id) return;
  const usable = rows.filter(r => Number.isFinite(raw(r, 'ut')) && Number.isFinite(raw(r, 'altitude')));
  if (!usable.length) { setLink('nogo', `${id} has no telemetry samples`); return; }
  replayClock(usable);
  addRows(usable); data.events = events; data.sign = bankSign(data.rows); caller.setBankSign(data.rows);
  data.anomalies = findAnomalies(data.rows, data.clock);
  $('seek').max = data.clock.at(-1);
  seek(0); setPlaying(false);
}

function seek(time) {
  data.time = Math.max(0, Math.min(data.clock.at(-1) || 0, time));
  const index = intervalAt(data.clock, data.time);
  data.cursor = -1; comm = []; caller.reset(); procedures.reset(); nextEvent = 0;
  advanceTo(index, true);
  comm = comm.slice(-60);
}

function setPlaying(value) { playing = value; $('play').textContent = value ? 'Pause' : 'Play'; }

// ------------------------------------------------------------------- audio
let voiceOn = false, tonesOn = false, audio = null, alarmUntilAck = false, voices = [];
// Novelty voices (Bad News, Zarvox, ...) are skipped; Enhanced/Premium voices are preferred when installed.
const NOVELTY_VOICE = /Albert|Bad News|Bahh|Bells|Boing|Bubbles|Cellos|Wobble|Good News|Jester|Junior|Organ|Superstar|Ralph|Trinoids|Whisper|Zarvox|Fred|Hysterical|Princess|Pipe Organ/;
const VOICE_RANK = /Enhanced|Premium|Natural/;
const STATION_VOICE = { FLIGHT: 'Daniel', CAPCOM: 'Daniel', TOWER: 'Karen', CREW: 'Samantha', GPWS: 'Samantha', FIDO: 'Moira', GNC: 'Tessa', PROP: 'Rishi', EECOM: 'Tara', INCO: 'Aman' };
const loadVoices = () => {
  voices = speechSynthesis.getVoices().filter(v => v.lang.startsWith('en') && !NOVELTY_VOICE.test(v.name))
    .sort((a, b) => Number(VOICE_RANK.test(b.name)) - Number(VOICE_RANK.test(a.name)) || a.name.localeCompare(b.name));
};
// Each station gets its named voice when installed, otherwise a stable fallback from the list.
const voiceFor = station => voices.find(v => v.name.startsWith(STATION_VOICE[station] || '')) || voices[Object.keys(STATION_VOICE).indexOf(station) % Math.max(1, voices.length)] || null;
if ('speechSynthesis' in window) { loadVoices(); speechSynthesis.onvoiceschanged = loadVoices; }

function beep(frequency, duration = .16, delay = 0) {
  if (!tonesOn || !audio) return;
  const start = audio.currentTime + delay, oscillator = audio.createOscillator(), gain = audio.createGain();
  oscillator.type = 'square'; oscillator.frequency.value = frequency;
  gain.gain.setValueAtTime(.07, start); gain.gain.exponentialRampToValueAtTime(.001, start + duration);
  oscillator.connect(gain).connect(audio.destination); oscillator.start(start); oscillator.stop(start + duration);
}
// One voice at a time. Lines wait their turn and are dropped once stale, so
// the loop never narrates something long past.
const pending = [], STALE_MS = { info: 15000, caution: 30000, warning: 30000 };
// Radio settings per station, from the voice lab (voice-lab.html). `rate` is the speed: the server remakes
// the voice at that speed, so the pitch holds. The cockpit warning (GPWS) keeps the browser voice. If the
// server cannot make audio, the line falls back to the browser voice.
const FLIGHT_BAND = { highpass: 20, lowpass: 8450, drive: .05, noise: 0, crackle: 0, squelch: false, quindar: false };
const RADIO = {
  FLIGHT: { voice: 'joe', rate: 1.5, ...FLIGHT_BAND },
  FIDO: { voice: 'norman', rate: 1.5, ...FLIGHT_BAND },
  GNC: { voice: 'mike', rate: 1.5, ...FLIGHT_BAND },
  PROP: { voice: 'northern-male', rate: 1.18, ...FLIGHT_BAND },
  EECOM: { voice: 'lessac', rate: 1.33, ...FLIGHT_BAND, lowpass: 6100 },
  TOWER: { voice: 'cori-high', rate: 1.33, ...FLIGHT_BAND, lowpass: 6100 },
  CREW: { voice: 'reza', rate: 1.32, highpass: 300, lowpass: 1900, drive: .35, noise: .06, crackle: .6, squelch: false, quindar: true },
  CAPCOM_GROUND: { voice: 'mike', rate: 1.32, highpass: 300, lowpass: 3400, drive: .05, noise: 0, crackle: 0, squelch: false, quindar: false },
  CAPCOM_POSEIDON: { voice: 'mike', rate: 1.32, highpass: 300, lowpass: 1900, drive: .15, noise: .06, crackle: .6, squelch: false, quindar: true },
  INCO: { voice: 'jenny', rate: 1, highpass: 20, lowpass: 8000, drive: 0, noise: 0, crackle: 0, squelch: false, quindar: false },
};
// CAPCOM talks to the crew when the line is addressed to Poseidon, and to ground otherwise.
const radioFor = call => call.station === 'CAPCOM'
  ? RADIO[/^Poseidon\b/.test(call.text) ? 'CAPCOM_POSEIDON' : 'CAPCOM_GROUND'] : RADIO[call.station];
let radioCtx = null;
let talking = null;
// Quindar tones bracket the uplink, as on the Apollo air-to-ground loop.
function pump() {
  if (talking) return;
  let next;
  do next = pending.shift(); while (next && performance.now() - next.queued > STALE_MS[next.call.priority]);
  if (!next) return;
  const { call } = next, station = STATIONS[call.station] || STATIONS.CAPCOM;
  const token = { urgent: call.priority === 'warning', stop: null };
  talking = token;
  const radio = radioFor(call);
  // Lines with their own Quindar tones skip the older CAPCOM beeps, so the tones are not doubled.
  const beeps = call.station === 'CAPCOM' && !radio?.quindar;
  const onStart = () => { if (beeps) beep(2525, .25); };
  const onEnd = () => {
    if (talking !== token) return;
    if (beeps) beep(2475, .25);
    talking = null; pump();
  };
  if (radio) speakNeural(call, radio, token, onStart, onEnd);
  else speakBrowser(call, station, token, onStart, onEnd);
}
function speakBrowser(call, station, token, onStart, onEnd) {
  const utterance = new SpeechSynthesisUtterance(call.text);
  utterance.pitch = station.pitch; utterance.rate = station.rate;
  const chosen = voiceFor(call.station); if (chosen) utterance.voice = chosen;
  token.stop = () => speechSynthesis.cancel();
  utterance.onstart = onStart;
  utterance.onend = utterance.onerror = onEnd;
  speechSynthesis.speak(utterance);
}
async function speakNeural(call, radio, token, onStart, onEnd) {
  let buffer = null;
  try {
    const response = await fetch(`api/speak?voice=${radio.voice}&speed=${radio.rate}&text=${encodeURIComponent(call.text)}`);
    if (response.ok) {
      radioCtx ||= new (window.AudioContext || window.webkitAudioContext)();
      await radioCtx.resume();
      buffer = await radioCtx.decodeAudioData(await response.arrayBuffer());
    }
  } catch { /* no server or no audio: use the browser voice */ }
  if (talking !== token) return;
  if (!buffer) return speakBrowser(call, STATIONS[call.station] || STATIONS.CAPCOM, token, onStart, onEnd);
  const line = playRadio(radioCtx, buffer, radio, { onStart, onEnd });
  token.stop = () => line.stop();
}
function hush() { pending.length = 0; const current = talking; talking = null; current?.stop?.(); window.speechSynthesis?.cancel(); }
function speak(call) {
  if (call.priority === 'warning') { alarmUntilAck = true; $('alarm').classList.add('on'); beep(880); beep(660, .16, .18); beep(880, .16, .36); }
  else if (call.priority === 'caution') beep(520, .22);
  if (!voiceOn || !('speechSynthesis' in window) || playSpeed > 4 && data.mode !== 'live') return;
  const item = { call, queued: performance.now() };
  if (call.priority !== 'warning') { if (pending.length < 24) pending.push(item); }
  else {
    // A warning cuts off routine talk and queues behind any earlier warnings.
    const at = pending.findIndex(other => other.call.priority !== 'warning');
    pending.splice(at < 0 ? pending.length : at, 0, item);
    if (talking && !talking.urgent) { const current = talking; talking = null; current.stop?.(); speechSynthesis.cancel(); }
  }
  pump();
}

// ----------------------------------------------------------------- widgets
const card = (title, span, html = '') => {
  const element = document.createElement('section');
  element.className = 'card'; element.style.setProperty('--span', span);
  element.innerHTML = `<h2>${esc(title)}</h2>${html}`;
  return element;
};

function tiles(title, span, specs) {
  const element = card(title, span, '<div class="tiles"></div>');
  const box = element.lastChild;
  return { element, update(current) {
    box.innerHTML = specs.map(([label, read, unit = '']) => {
      const result = current ? read(current) : null;
      const [text, level = ''] = Array.isArray(result) ? result : [result ?? '—'];
      return `<div class="tile ${level}"><label>${esc(label)}</label><b>${esc(text)}</b>${unit ? `<small>${esc(unit)}</small>` : ''}</div>`;
    }).join('');
  } };
}

function lamps(title, span, specs) {
  const element = card(title, span, '<div class="lamps"></div>');
  const box = element.lastChild;
  return { element, update(current) {
    box.innerHTML = specs.map(([label, read]) => {
      const result = current ? read(current) : null;
      const [text, level = ''] = Array.isArray(result) ? result : [result ?? '', result ? 'go' : ''];
      return `<span class="${level}"><i class="lamp"></i>${esc(label)}${text && text !== true ? ` · ${esc(text)}` : ''}</span>`;
    }).join('');
  } };
}

function canvasCard(title, span, height, draw, note = '') {
  const element = card(title, span, `<canvas></canvas>${note ? `<p class="note">${esc(note)}</p>` : ''}`);
  const canvas = element.querySelector('canvas');
  canvas.style.setProperty('--height', `${height}px`);
  return { element, update(current) {
    const box = canvas.getBoundingClientRect(), ratio = Math.min(2, devicePixelRatio || 1);
    if (!box.width) return;
    if (canvas.width !== Math.round(box.width * ratio) || canvas.height !== Math.round(box.height * ratio)) {
      canvas.width = Math.round(box.width * ratio); canvas.height = Math.round(box.height * ratio);
    }
    const ctx = canvas.getContext('2d');
    ctx.setTransform(ratio, 0, 0, ratio, 0, 0); ctx.clearRect(0, 0, box.width, box.height);
    ctx.font = '10px ui-monospace,Menlo,monospace'; ctx.lineWidth = 1.5;
    if (current) draw(ctx, box.width, box.height, current);
    else { ctx.fillStyle = '#7083a6'; ctx.fillText('No data', 8, 16); }
  } };
}

const COLORS = ['#8fd3ff', '#ff8a3d', '#4ad7a3', '#e883c6'];
function range(values, pad = .08) {
  let min = Infinity, max = -Infinity;
  for (const v of values) if (Number.isFinite(v)) { if (v < min) min = v; if (v > max) max = v; }
  if (!Number.isFinite(min)) return null;
  const extra = (max - min) * pad || Math.abs(max) * .05 || 1;
  return [min - extra, max + extra];
}

// Scrolling strip chart of the last `window` seconds up to "now".
function strip(title, span, series, { window: seconds = 90, height = 130, unit = '' } = {}) {
  return canvasCard(title, span, height, (ctx, w, h) => {
    const end = data.clock[data.cursor], start = end - seconds;
    let first = intervalAt(data.clock, Math.max(0, start));
    const step = Math.max(1, Math.floor((data.cursor - first) / (w * 1.5)));
    const lines = series.map(([label, read]) => {
      const points = [];
      for (let i = first; i <= data.cursor; i += step) points.push([data.clock[i], read(data.rows[i])]);
      points.push([end, read(data.rows[data.cursor])]);
      return { label, points };
    });
    const y = range(lines.flatMap(line => line.points.map(p => p[1])));
    if (!y) { ctx.fillStyle = '#7083a6'; ctx.fillText('Not active', 8, 16); return; }
    const x = t => 44 + (t - start) / seconds * (w - 48);
    const toY = v => h - 6 - (v - y[0]) / (y[1] - y[0]) * (h - 22);
    ctx.strokeStyle = '#1f2b46'; ctx.fillStyle = '#7083a6';
    for (const f of [0, .5, 1]) {
      const v = y[0] + (y[1] - y[0]) * f;
      ctx.beginPath(); ctx.moveTo(44, toY(v)); ctx.lineTo(w, toY(v)); ctx.stroke();
      ctx.fillText(Math.abs(v) >= 10000 ? `${(v / 1000).toFixed(1)}k` : v.toFixed(Math.abs(y[1] - y[0]) < 5 ? 2 : 0), 2, toY(v) + 3);
    }
    let legend = 46;
    lines.forEach((line, n) => {
      ctx.strokeStyle = COLORS[n % COLORS.length]; ctx.beginPath();
      let pen = false;
      for (const [t, v] of line.points) {
        if (!Number.isFinite(v)) { pen = false; continue; }
        if (pen) ctx.lineTo(x(t), toY(v)); else ctx.moveTo(x(t), toY(v));
        pen = true;
      }
      ctx.stroke();
      const now = line.points.at(-1)[1], text = `${line.label} ${Number.isFinite(now) ? fmt(now, Math.abs(now) < 10 ? 2 : 0) : '—'}${unit}`;
      ctx.fillStyle = COLORS[n % COLORS.length]; ctx.fillText(text, legend, 10); legend += ctx.measureText(text).width + 14;
    });
  });
}

function attitude(title, span, height = 220) {
  return canvasCard(title, span, height, (ctx, w, h, current) => {
    const pitch = val(current, 'pitch') || 0, roll = val(current, 'roll') || 0;
    const cx = w / 2, cy = h / 2, radius = Math.min(w, h) / 2 - 8, scale = radius / 35;
    ctx.save(); ctx.beginPath(); ctx.arc(cx, cy, radius, 0, 7); ctx.clip();
    ctx.translate(cx, cy); ctx.rotate(-roll * Math.PI / 180); ctx.translate(0, pitch * scale);
    ctx.fillStyle = '#2c5f92'; ctx.fillRect(-w, -3000, w * 2, 3000);
    ctx.fillStyle = '#6d4a2c'; ctx.fillRect(-w, 0, w * 2, 3000);
    ctx.strokeStyle = '#fff'; ctx.fillStyle = '#fff'; ctx.textAlign = 'center';
    ctx.beginPath(); ctx.moveTo(-w, 0); ctx.lineTo(w, 0); ctx.stroke();
    for (let p = -90; p <= 90; p += 10) if (p) {
      ctx.beginPath(); ctx.moveTo(-28, -p * scale); ctx.lineTo(28, -p * scale); ctx.stroke();
      ctx.fillText(String(p), 44, -p * scale + 3);
    }
    ctx.restore(); ctx.textAlign = 'center';
    ctx.strokeStyle = '#ffca5c'; ctx.lineWidth = 3; ctx.beginPath();
    ctx.moveTo(cx - 60, cy); ctx.lineTo(cx - 18, cy); ctx.lineTo(cx, cy + 9); ctx.lineTo(cx + 18, cy); ctx.lineTo(cx + 60, cy); ctx.stroke();
    ctx.lineWidth = 1.5; ctx.strokeStyle = '#1f2b46'; ctx.beginPath(); ctx.arc(cx, cy, radius, 0, 7); ctx.stroke();
    ctx.fillStyle = '#d6e2f5';
    ctx.fillText(`PITCH ${fmt(pitch, 1)}°  BANK ${fmt(roll, 1)}°  HDG ${fmt(val(current, 'heading'))}°`, cx, h - 4);
    ctx.textAlign = 'left';
  });
}

// Ground track on a plain latitude/longitude grid, zoomed to the recent track.
function groundTrack(title, span, height = 220) {
  return canvasCard(title, span, height, (ctx, w, h, current) => {
    const step = Math.max(1, Math.floor((data.cursor + 1) / 1500));
    const points = [];
    for (let i = 0; i <= data.cursor; i += step) if (data.rows[i].body === current.body) points.push([val(data.rows[i], 'longitude'), val(data.rows[i], 'latitude')]);
    points.push([val(current, 'longitude'), val(current, 'latitude')]);
    // Unwrap longitude around the current position so the date line is no jump.
    const unwrap = lng => points.at(-1)[0] + ((lng - points.at(-1)[0] + 540) % 360) - 180;
    for (const p of points) p[0] = unwrap(p[0]);
    const reference = runwayReference([current]);
    const runway = reference ? [unwrap(val(reference, 'runway_start_longitude')), val(reference, 'runway_start_latitude')] : null;
    const all = runway ? [...points, runway] : points;
    const xs = range(all.map(p => p[0])), ys = range(all.map(p => p[1]));
    const perDegree = Math.min((w - 20) / Math.max(.05, xs[1] - xs[0]), (h - 20) / Math.max(.05, ys[1] - ys[0]));
    const mid = [(xs[0] + xs[1]) / 2, (ys[0] + ys[1]) / 2];
    const x = lng => w / 2 + (lng - mid[0]) * perDegree, y = lat => h / 2 - (lat - mid[1]) * perDegree;
    const grid = [.1, .5, 1, 5, 10, 30, 90].find(g => g * perDegree > 55) || 90;
    ctx.strokeStyle = '#1f2b46'; ctx.fillStyle = '#56688a';
    for (let lng = Math.ceil((mid[0] - w / 2 / perDegree) / grid) * grid; x(lng) < w; lng += grid) { ctx.beginPath(); ctx.moveTo(x(lng), 0); ctx.lineTo(x(lng), h); ctx.stroke(); ctx.fillText(`${(((lng + 540) % 360) - 180).toFixed(grid < 1 ? 1 : 0)}°`, x(lng) + 2, h - 3); }
    for (let lat = Math.ceil((mid[1] - h / 2 / perDegree) / grid) * grid; y(lat) > 0; lat += grid) { ctx.beginPath(); ctx.moveTo(0, y(lat)); ctx.lineTo(w, y(lat)); ctx.stroke(); ctx.fillText(`${lat.toFixed(grid < 1 ? 1 : 0)}°`, 2, y(lat) - 2); }
    ctx.strokeStyle = '#8fd3ff'; ctx.lineWidth = 2; ctx.beginPath();
    points.forEach((p, i) => i ? ctx.lineTo(x(p[0]), y(p[1])) : ctx.moveTo(x(p[0]), y(p[1]))); ctx.stroke();
    if (runway) { ctx.fillStyle = '#4ad7a3'; ctx.fillRect(x(runway[0]) - 4, y(runway[1]) - 4, 8, 8); ctx.fillText('RUNWAY', x(runway[0]) + 7, y(runway[1]) + 3); }
    const heading = val(current, 'heading') * Math.PI / 180;
    ctx.save(); ctx.translate(x(points.at(-1)[0]), y(points.at(-1)[1])); ctx.rotate(heading || 0);
    ctx.fillStyle = '#ffca5c'; ctx.beginPath(); ctx.moveTo(0, -9); ctx.lineTo(6, 7); ctx.lineTo(-6, 7); ctx.fill(); ctx.restore();
    ctx.fillStyle = '#7083a6'; ctx.fillText(`${current.body || 'Kerbin'}  ${fmt(val(current, 'latitude'), 3)}, ${fmt(val(current, 'longitude'), 3)}`, 6, 12);
  });
}

// One quantity against another, with the flown path and optional references.
function plot(title, span, { x: readX, series, xLabel, yLabel, height = 220, flipX = false, filter = () => true }, note = '') {
  return canvasCard(title, span, height, (ctx, w, h) => {
    const step = Math.max(1, Math.floor((data.cursor + 1) / 1200));
    const lines = series.map(() => []);
    for (let i = 0; i <= data.cursor; i = i === data.cursor ? i + 1 : Math.min(i + step, data.cursor)) {
      const sample = data.rows[i]; if (!filter(sample)) continue;
      const xv = readX(sample); series.forEach(([, read], n) => lines[n].push([xv, read(sample)]));
    }
    const xs = range(lines.flatMap(l => l.map(p => p[0]))), ys = range(lines.flatMap(l => l.map(p => p[1])));
    if (!xs || !ys) { ctx.fillStyle = '#7083a6'; ctx.fillText('Not active in this phase', 8, 16); return; }
    const px = v => 48 + (flipX ? xs[1] - v : v - xs[0]) / (xs[1] - xs[0]) * (w - 56);
    const py = v => h - 20 - (v - ys[0]) / (ys[1] - ys[0]) * (h - 34);
    ctx.strokeStyle = '#1f2b46'; ctx.fillStyle = '#7083a6';
    const short = v => Math.abs(v) >= 1000 ? `${(v / 1000).toFixed(Math.abs(v) >= 10000 ? 0 : 1)}k` : v.toFixed(0);
    for (const f of [0, .25, .5, .75, 1]) {
      const yv = ys[0] + (ys[1] - ys[0]) * f, xv = xs[0] + (xs[1] - xs[0]) * f;
      ctx.beginPath(); ctx.moveTo(48, py(yv)); ctx.lineTo(w - 8, py(yv)); ctx.stroke(); ctx.fillText(short(yv), 4, py(yv) + 3);
      ctx.fillText(short(xv), Math.min(w - 30, px(xv) - 8), h - 7);
    }
    let legend = 52;
    lines.forEach((line, n) => {
      ctx.strokeStyle = ctx.fillStyle = COLORS[n % COLORS.length]; ctx.beginPath();
      let pen = false, last = null;
      for (const [xv, yv] of line) {
        if (!Number.isFinite(xv) || !Number.isFinite(yv)) { pen = false; continue; }
        if (pen) ctx.lineTo(px(xv), py(yv)); else ctx.moveTo(px(xv), py(yv));
        pen = true; last = [xv, yv];
      }
      ctx.stroke();
      if (last && !n) { ctx.beginPath(); ctx.arc(px(last[0]), py(last[1]), 4, 0, 7); ctx.fill(); }
      ctx.fillText(series[n][0], legend, 10); legend += ctx.measureText(series[n][0]).width + 14;
    });
    ctx.fillStyle = '#7083a6'; ctx.fillText(`${yLabel} vs ${xLabel}`, w - ctx.measureText(`${yLabel} vs ${xLabel}`).width - 8, h - 20);
  }, note);
}

function feed(title, span, height, items) {
  const element = card(title, span, '<div class="feed"></div>');
  const box = element.lastChild;
  box.style.setProperty('--height', `${height}px`);
  let signature = '';
  return { element, update() {
    const lines = items();
    const next = `${lines.length}|${lines[0]?.time}|${lines[0]?.text}`;
    if (next === signature) return;
    signature = next;
    box.innerHTML = lines.length ? lines.map(line => `<div class="${line.priority || ''}"><time>${clockText(line.time)}</time><b>${esc(line.station)}</b>${esc(line.text)}</div>`).join('') : '<p class="note">Nothing yet.</p>';
  } };
}
const commFeed = (span, height = 260) => feed('Communications loop', span, height, () => comm.slice(-80).reverse());
// Checklists; `limit` keeps only the newest few.
function checklists(span, limit = Infinity) {
  const element = card('Procedures', span, '<div class="procedures"></div>');
  const box = element.lastChild;
  let signature = '';
  return { element, update() {
    const lists = procedures.list().slice(0, limit);
    const next = lists.map(list => `${list.id}:${list.steps.map(s => `${s.status}${s.time}`).join()}`).join(';') || 'none';
    if (next === signature) return;
    signature = next;
    box.innerHTML = lists.length ? lists.map(list => `<article><h3>${esc(list.title)}<small>${list.count} / ${list.steps.length}</small></h3><ol>${list.steps.map(s =>
      `<li class="${s.status}"${s.status === 'unseen' ? ' title="The log never showed this step"' : ''}><i></i><b>${esc(s.station)}</b><span>${esc(s.text)}</span><time>${s.time === null ? '' : clockText(s.time)}</time></li>`).join('')}</ol></article>`).join('')
      : '<p class="note">No procedure has started.</p>';
  } };
}
const eventFeed = (span, height = 260) => feed('POS decision events', span, height, () => {
  const now = data.time, lines = [];
  for (let i = data.events.length - 1; i >= 0 && lines.length < 60; i--) {
    const event = data.events[i], time = eventTime(event), category = classifyEvent(event);
    if (time > now + .5 || category === 'trace') continue;
    lines.push({ time, station: humanize(event.event), priority: category === 'warning' ? 'caution' : '', text: parseDetail(event.detail).slice(0, 4).map(p => p.key ? `${p.key}=${p.value}` : p.value).join('  ') });
  }
  return lines;
});
const anomalyFeed = (span, height = 220) => feed('Anomaly finder', span, height, () =>
  data.anomalies.filter(a => a.start <= data.time).reverse().slice(0, 60).map(a => ({ time: a.start, station: a.label, priority: a.level, text: a.detail })));

// 3D view: the replay page itself, told where "now" is.
function view3d(title, span) {
  const element = card(title, span);
  let loaded = '';
  return { element, update() {
    const key = data.id ? `${data.mode}:${data.id}` : '';
    if (key !== loaded) {
      loaded = key;
      element.querySelector('iframe')?.remove();
      if (key) { const frame = document.createElement('iframe'); frame.title = '3D flight view'; frame.src = `index.html?embed=1&${data.mode === 'live' ? 'live' : 'flight'}=${data.id}`; element.append(frame); }
    }
    if (data.mode !== 'live') element.querySelector('iframe')?.contentWindow?.postMessage({ type: 'pos-seek', time: data.time }, location.origin);
  } };
}

// ----------------------------------------------------------------- screens
const level = (value, caution, nogo) => !Number.isFinite(value) ? '' : value >= nogo ? 'nogo' : value >= caution ? 'caution' : '';
const g = r => Math.hypot(val(r, 'acceleration_x'), val(r, 'acceleration_y'), val(r, 'acceleration_z')) / 9.80665;
const qkpa = r => val(r, 'dynamic_pressure') * 101.325;
const twr = r => val(r, 'thrust') / (val(r, 'mass') * bodyGravity(r.body));
const toRunway = r => runwayDistance(r, r);
const sink = r => { const vs = val(r, 'vertical_speed'), h = val(r, 'radar_altitude'); return [fmt(vs, 1), h < 400 && -vs > Math.max(10, h / 6) ? 'nogo' : '']; };
const mainTiles = span => tiles('Flight data', span, [
  ['Airspeed', r => fmt(val(r, 'airspeed')), 'm/s'], ['Altitude', r => fmt(val(r, 'altitude')), 'm'],
  ['Radar alt', r => fmt(val(r, 'radar_altitude')), 'm'], ['Vertical speed', sink, 'm/s'],
  ['Mach', r => fmt(val(r, 'mach'), 2)], ['Heading', r => fmt(val(r, 'heading')), '°'],
  ['Phase', r => humanize(r.step || '—')], ['To runway', r => Number.isFinite(toRunway(r)) ? fmt(toRunway(r) / 1000, 1) : '—', 'km'],
]);

const SCREENS = {
  overview: ['Big board', () => [
    mainTiles(12), groundTrack('Ground track', 5, 250), attitude('Attitude', 3, 250),
    strip('Altitude', 4, [['alt', r => val(r, 'altitude')]], { window: 180, height: 110, unit: ' m' }),
    commFeed(7), checklists(5, 1), anomalyFeed(12, 180),
  ]],
  fido: ['FIDO · trajectory', () => [
    tiles('Trajectory', 12, [
      ['Surface speed', r => fmt(val(r, 'surface_speed')), 'm/s'], ['Altitude', r => fmt(val(r, 'altitude') / 1000, 2), 'km'],
      ['Vertical speed', r => fmt(val(r, 'vertical_speed'), 1), 'm/s'], ['To runway', r => fmt(toRunway(r) / 1000, 1), 'km'],
      ['Entry energy', r => { const p = val(r, 'entry_energy_reference') > 0 ? -100 * val(r, 'entry_energy_error') : NaN; return [fmt(p, 1), level(Math.abs(p), 4, 10)]; }, '%'],
      ['TEAM energy', r => /inactive|^$/.test(r.terminal_phase || '') ? '—' : [fmt(val(r, 'terminal_energy_margin')), val(r, 'terminal_energy_margin') < -300 ? 'caution' : ''], 'm'],
      ['Heading error', r => fmt(val(r, 'entry_heading_error'), 1), '°'], ['Body', r => r.body || 'Kerbin'],
    ]),
    groundTrack('Ground track', 6, 300),
    plot('Altitude and speed', 6, { x: r => val(r, 'surface_speed'), series: [['flown', r => val(r, 'altitude')], ['entry reference', r => val(r, 'entry_reference_altitude') || NaN]], xLabel: 'm/s', yLabel: 'm', height: 300, flipX: true }),
    strip('Energy (entry reference vs actual)', 6, [['actual', r => val(r, 'entry_energy_actual') || NaN], ['reference', r => val(r, 'entry_energy_reference') || NaN]], { window: 600 }),
    strip('TEAM energy margin', 6, [['margin', r => /inactive|^$/.test(r.terminal_phase || '') ? NaN : val(r, 'terminal_energy_margin')]], { window: 240, unit: ' m' }),
  ]],
  gnc: ['GNC · guidance', () => [
    tiles('Autopilot', 12, [
      ['DAP', r => r.dap_mode || '—'], ['Steering', r => r.steering_mode || '—'], ['Sub-step', r => humanize(r.substep || '—')],
      ['AoA', r => fmt(val(r, 'aoa_actual'), 1), '°'], ['AoA command', r => fmt(val(r, 'aoa_target'), 1), '°'],
      ['Bank command', r => fmt(activeBankCommand(r), 1), '°'], ['Envelope', r => [humanize(r.envelope_state || '—'), /upset/i.test(r.envelope_state) ? 'nogo' : /^(normal)?$/i.test(r.envelope_state || '') ? '' : 'caution']],
      ['Loop time', r => fmt(val(r, 'dap_dt'), 3), 's'],
    ]),
    attitude('Attitude', 4, 300),
    strip('Angle of attack', 8, [['actual', r => val(r, 'aoa_actual')], ['command', r => val(r, 'aoa_target')], ['limit', r => val(r, 'envelope_max_aoa')]], { height: 135, unit: '°' }),
    strip('Bank (command sign)', 6, [['flown', r => data.sign * val(r, 'roll')], ['command', activeBankCommand]], { unit: '°' }),
    strip('Pitch', 6, [['pitch', r => val(r, 'pitch')], ['target', r => val(r, 'aerostr_target_pitch')]], { unit: '°' }),
    commFeed(12, 180),
  ]],
  prop: ['PROP · engines', () => [
    tiles('Propulsion', 12, [
      ['Throttle', r => fmt(val(r, 'throttle_actual') * 100), '%'], ['Commanded', r => fmt(val(r, 'throttle_command') * 100), '%'],
      ['Thrust', r => fmt(val(r, 'thrust')), 'kN'], ['TWR', r => fmt(twr(r), 2)],
      ['Mass', r => fmt(val(r, 'mass'), 2), 't'], ['Liquid fuel', r => [fmt(val(r, 'terminal_liquid_fuel')), val(r, 'terminal_liquid_fuel') <= 200 ? 'caution' : ''], 'u'],
      ['Oxidizer', r => fmt(val(r, 'terminal_oxidizer')), 'u'], ['RAPIER mode', r => humanize(r.rapier_mode || '—')],
    ]),
    lamps('Engines', 12, [
      ['RAPIER', r => on(r.rapiers_active) ? [r.rapier_mode, 'go'] : ['off', '']], ['NERV', r => on(r.nervs_active) ? ['on', 'go'] : ['off', '']],
      ['Fuel dump', r => on(r.terminal_fuel_dump_active) || r.terminal_fuel_dump_active === '1' ? ['active', 'caution'] : ['off', '']], ['RCS', r => on(r.rcs_actual)], ['SAS', r => on(r.sas_actual)],
    ]),
    strip('Throttle', 6, [['actual', r => val(r, 'throttle_actual')], ['command', r => val(r, 'throttle_command')]], { window: 120, height: 170 }),
    strip('Thrust', 6, [['thrust', r => val(r, 'thrust')]], { window: 120, height: 170, unit: ' kN' }),
    strip('Mass', 6, [['mass', r => val(r, 'mass')]], { window: 900, unit: ' t' }),
    strip('Fuel', 6, [['LF', r => val(r, 'terminal_liquid_fuel')], ['Ox', r => val(r, 'terminal_oxidizer')]], { window: 900 }),
  ]],
  systems: ['EECOM · systems', () => [
    lamps('Protection and mechanisms', 12, [
      ['GPWS', r => [r.gpws_state || 'n/a', on(r.gpws_pullup_active) ? 'nogo' : /warning|caution/i.test(r.gpws_state) ? 'caution' : /normal/i.test(r.gpws_state) ? 'go' : '']],
      ['Envelope', r => [r.envelope_state || 'n/a', /upset/i.test(r.envelope_state) ? 'nogo' : /^normal$/i.test(r.envelope_state) ? 'go' : 'caution']],
      ['Gear', r => on(r.terminal_gear) ? ['down', 'go'] : ['up', '']], ['Airbrakes', r => on(r.terminal_airbrake) ? ['out', 'caution'] : ['in', '']],
      ['Wheel brakes', r => on(r.wheel_brakes) ? ['on', 'caution'] : ['off', '']], ['Status', r => [r.vessel_status || '—', 'go']],
    ]),
    tiles('Loads and data', 12, [
      ['Acceleration', r => [fmt(g(r), 2), level(g(r), 4, 8)], 'g'], ['Dynamic pressure', r => [fmt(qkpa(r), 1), level(qkpa(r), 100, 200)], 'kPa'],
      ['Samples', () => fmt(data.cursor + 1)], ['Sample interval', () => data.cursor > 0 ? fmt(data.clock[data.cursor] - data.clock[data.cursor - 1], 2) : '—', 's'],
      ['Events', () => fmt(data.events.length)], ['Log schema', r => r.schema || '—'], ['Session', r => r.session || data.id],
    ]),
    strip('Acceleration', 6, [['g', g]], { window: 180 }), strip('Dynamic pressure', 6, [['q', qkpa]], { window: 300, unit: ' kPa' }),
    anomalyFeed(6), eventFeed(6),
  ]],
  approach: ['TOWER · approach', () => [
    tiles('Approach', 12, [
      ['Leg', r => humanize(r.terminal_phase || '—')], ['To go', r => fmt(val(r, 'terminal_remaining_distance') / 1000, 2), 'km'],
      ['Radar alt', r => fmt(val(r, 'radar_altitude')), 'm'], ['Sink', sink, 'm/s'], ['Airspeed', r => fmt(val(r, 'airspeed')), 'm/s'],
      ['Cross-track', r => fmt(val(r, 'terminal_cross_track')), 'm'], ['Runway heading error', r => fmt(val(r, 'terminal_runway_heading_error'), 1), '°'],
      ['GPWS margin', r => /inhibited/i.test(r.gpws_state || '') ? '—' : [fmt(val(r, 'gpws_clearance_margin')), val(r, 'gpws_clearance_margin') < 0 ? 'nogo' : ''], 'm'],
    ]),
    plot('Vertical profile (final 30 km)', 8, { x: r => toRunway(r) / 1000, series: [['flown', r => val(r, 'altitude')], ['profile', r => val(r, 'terminal_profile_altitude') || NaN]], xLabel: 'km', yLabel: 'm', height: 280, flipX: true, filter: r => toRunway(r) < 30000 }),
    groundTrack('Plan view', 4, 280),
    strip('Sink rate', 6, [['VS', r => val(r, 'vertical_speed')], ['target', r => val(r, 'landing_target_vs') || val(r, 'terminal_target_vs') || NaN]], { unit: ' m/s' }),
    strip('Height above terrain', 6, [['radar', r => val(r, 'radar_altitude')], ['required', r => /inhibited/i.test(r.gpws_state || '') ? NaN : val(r, 'gpws_required_clearance')]], { unit: ' m' }),
    commFeed(12, 180),
  ]],
  lander: ['LANDER · vacuum / PDI', () => [
    tiles('Powered descent', 12, [
      ['Phase', r => humanize(r.vacuum_phase || '—')], ['Clearance', r => fmt(val(r, 'vacuum_surface_clearance')), 'm'],
      ['Stopping distance', r => [fmt(val(r, 'vacuum_stopping_distance')), val(r, 'vacuum_stopping_distance') > .9 * val(r, 'vacuum_surface_clearance') && val(r, 'vacuum_stopping_distance') > 0 ? 'nogo' : ''], 'm'],
      ['To target', r => fmt(val(r, 'vacuum_target_distance')), 'm'], ['Time to go', r => fmt(val(r, 'pdi_tgo'), 1), 's'],
      ['Vertical margin', r => fmt(val(r, 'pdi_vertical_margin'), 2), 'm/s²'], ['Solution', r => on(r.pdi_valid) ? [on(r.pdi_converged) ? 'Converged' : 'Valid', 'go'] : '—'],
      ['Ascent phase', r => humanize(r.vacuum_ascent_phase || '—')],
    ]),
    strip('Clearance and stopping distance', 6, [['clearance', r => val(r, 'vacuum_surface_clearance') || NaN], ['stopping', r => val(r, 'vacuum_stopping_distance') || NaN]], { window: 180, height: 200, unit: ' m' }),
    strip('Speed', 6, [['surface', r => val(r, 'surface_speed')], ['vertical', r => val(r, 'vertical_speed')], ['target VS', r => val(r, 'vacuum_target_vertical_speed') || NaN]], { window: 180, height: 200 }),
    plot('Approach to the pad', 8, { x: r => val(r, 'vacuum_target_distance') || NaN, series: [['clearance', r => val(r, 'vacuum_surface_clearance') || NaN]], xLabel: 'm', yLabel: 'm', flipX: true, height: 240 }),
    attitude('Attitude', 4, 240),
  ]],
  procedures: ['Procedures', () => [checklists(8), commFeed(4, 620)]],
  comm: ['CAPCOM · loop', () => [commFeed(6, 620), eventFeed(6, 620)]],
  view3d: ['3D view', () => [view3d('Spacecraft', 12)]],
};

let widgets = [], screenName = SCREENS[params.get('screen')] ? params.get('screen') : 'overview';
function showScreen(name) {
  screenName = name;
  widgets = SCREENS[name][1]();
  $('screen').replaceChildren(...widgets.map(widget => widget.element));
  for (const button of $('tabs').querySelectorAll('[data-screen]')) button.setAttribute('aria-pressed', String(button.dataset.screen === name));
  history.replaceState(null, '', `?${new URLSearchParams({ ...Object.fromEntries(new URLSearchParams(location.search)), screen: name })}`);
  dirty = true;
}
$('tabs').innerHTML = Object.entries(SCREENS).map(([key, [label]]) => `<button type="button" data-screen="${key}">${esc(label)}</button>`).join('') + '<span style="flex:1"></span><button type="button" id="popout" title="Open this screen in its own window, for another monitor">Open in new window ↗</button>';
$('tabs').onclick = event => {
  const name = event.target.closest('[data-screen]')?.dataset.screen;
  if (name) showScreen(name);
  else if (event.target.id === 'popout') window.open(`mission.html${location.search}`, '_blank', 'popup,width=1200,height=800');
};

function setLink(state, text) { $('link').className = state; $('link-text').textContent = text; }

function render() {
  const current = row();
  const live = data.mode === 'live';
  $('met').textContent = current ? clockText(val(current, 'mission_time')) : '--:--:--';
  const board = stationBoard(current, { age: data.age, live, bankConvention: data.sign });
  $('board').innerHTML = Object.entries(board).map(([station, state]) => `<div class="${state.level}" title="${esc(STATIONS[station].name)}"><span class="lamp"></span><strong>${station}</strong><span class="state">${esc(state.text)}</span></div>`).join('');
  if (data.id && current) {
    if (!live) setLink('go', `${data.id} · recorded · ${clockText(data.time)} / ${clockText(data.clock.at(-1))}`);
    else if (data.age <= 3) setLink('go', `${data.id} · live`);
    else setLink(data.age > 12 ? 'nogo' : 'caution', `${data.id} · last write ${fmt(data.age)} s ago`);
  } else if (live && data.id) setLink('caution', `${data.id} · ${data.events.length ? 'events only, no telemetry samples' : 'waiting for samples (medium or high logging)'}`);
  if (!live) $('seek').value = data.time;
  for (const widget of widgets) widget.update(current);
}

let lastFrame = 0, lastRender = 0;
function frame(now) {
  requestAnimationFrame(frame);
  const elapsed = lastFrame ? Math.min(.5, (now - lastFrame) / 1000) : 0;
  lastFrame = now;
  if (data.mode !== 'live' && playing && data.rows.length) {
    data.time = Math.min(data.clock.at(-1), data.time + elapsed * playSpeed);
    advanceTo(intervalAt(data.clock, data.time), false);
    if (data.time >= data.clock.at(-1)) setPlaying(false);
  }
  if (data.mode === 'live' && data.rows.length > 1 && now - lastAnomalyScan > 4000) {
    lastAnomalyScan = now; data.anomalies = findAnomalies(data.rows, data.clock); dirty = true;
  }
  if (dirty && now - lastRender > 150) { dirty = false; lastRender = now; render(); }
}

$('voice').onclick = () => {
  voiceOn = !voiceOn; $('voice').textContent = voiceOn ? 'Voice on' : 'Voice off'; $('voice').setAttribute('aria-pressed', String(voiceOn));
  // Made from the click so the browser lets the radio audio play later.
  if (voiceOn) { radioCtx ||= new (window.AudioContext || window.webkitAudioContext)(); radioCtx.resume(); }
  if ('speechSynthesis' in window) { hush(); if (voiceOn) speak({ station: 'FLIGHT', text: 'Voice loop open.', priority: 'info' }); }
};
$('tones').onclick = () => {
  tonesOn = !tonesOn; $('tones').textContent = tonesOn ? 'Alarms on' : 'Alarms off'; $('tones').setAttribute('aria-pressed', String(tonesOn));
  if (tonesOn) { audio ||= new AudioContext(); audio.resume(); beep(520); }
};
$('alarm').onclick = () => { alarmUntilAck = false; $('alarm').classList.remove('on'); hush(); };
$('poll').onclick = () => {
  const calls = poll(stationBoard(row(), { age: data.age, live: data.mode === 'live', bankConvention: data.sign }), data.time);
  hush();
  deliver(calls, false);
};
$('play').onclick = () => { if (data.time >= data.clock.at(-1)) seek(0); setPlaying(!playing); };
$('chatter').onchange = event => { caller.setChatter(event.target.value); hush(); };
$('speed').onchange = event => { playSpeed = Number(event.target.value); };
$('seek').oninput = event => { if (data.rows.length) seek(Number(event.target.value)); };
$('source').onchange = event => selectSource(event.target.value);
addEventListener('resize', () => { dirty = true; });

function selectSource(value) {
  data.mode = value === 'live' ? 'live' : 'recorded';
  $('playback').hidden = value === 'live';
  const search = new URLSearchParams(location.search);
  if (value === 'live') search.delete('flight'); else search.set('flight', value);
  history.replaceState(null, '', `?${search}`);
  if (value === 'live') { tail?.stop(); tail = null; clearFlight(''); watchForLive(); }
  else openRecorded(value).catch(error => setLink('nogo', error.message));
}

// Recorded flights for the source list, newest first.
fetch('api/logbook').then(response => response.ok ? response.json() : { flights: [] }).then(({ flights }) => {
  for (const option of [...$('source').options].slice(1)) option.remove();
  $('source').insertAdjacentHTML('beforeend', flights.filter(f => f.samples > 1).reverse().map(f =>
    `<option value="${esc(f.id)}">${esc(f.id)} · ${esc(f.program)} · ${esc(f.body)} · ${esc(f.outcome)}</option>`).join(''));
  if (data.mode !== 'live') $('source').value = data.id;
});

showScreen(screenName);
selectSource(params.get('flight') || 'live');
if (params.get('flight')) $('source').insertAdjacentHTML('beforeend', `<option value="${esc(params.get('flight'))}" selected>${esc(params.get('flight'))}</option>`);
setInterval(() => { watchForLive(); dirty = true; }, 3000);
requestAnimationFrame(frame);
