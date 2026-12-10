// The flight logbook: every indexed flight, searchable, linking into the
// replay, mission control and comparison.
const $ = id => document.getElementById(id);
const esc = value => String(value ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
const number = (v, digits = 0) => Number.isFinite(v) ? v.toLocaleString(undefined, { maximumFractionDigits: digits }) : '';
const date = seconds => seconds ? new Date(seconds * 1000).toLocaleString(undefined, { year: '2-digit', month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit' }) : '';
const duration = s => !s ? '' : s >= 3600 ? `${Math.floor(s / 3600)}h ${Math.floor(s / 60) % 60}m` : s >= 60 ? `${Math.floor(s / 60)}m ${s % 60}s` : `${s}s`;
const lastSink = flight => flight.touchdowns.at(-1)?.sink;
const LEVEL = { landed: 'good', orbit: 'good', 'hard-landing': 'mid', 'off-runway': 'mid', 'airborne-after-touch': 'mid', 'crash-suspected': 'bad', 'landing-failed': 'bad', 'ends-airborne': 'none', 'ground-only': 'none', 'no-telemetry': 'none' };

const COLUMNS = [
  ['Flight', f => f.number, f => `<a href="index.html?flight=${f.id}" target="_top" title="Open in 3D replay">${f.number}</a>`, 'num'],
  ['Date', f => f.date || 0, f => date(f.date), 'nowrap'],
  ['Program', f => f.program, f => esc(f.program)],
  ['Body / site', f => `${f.body} ${f.runway}`, f => `${esc(f.body)}${f.runway ? `<br><span class="note">${esc(f.runway)}</span>` : ''}`],
  ['Outcome', f => f.outcome, f => `<span class="outcome ${LEVEL[f.outcome] || ''}">${esc(f.outcome)}</span>`],
  ['Description', f => f.summary || '', f => `${esc(f.summary || '')}<br>${(f.tags || []).map(t => `<span class="tag-chip">${esc(t)}</span>`).join('')}`, 'summary'],
  ['Time', f => f.duration, f => duration(f.duration), 'num'],
  ['Sink m/s', f => lastSink(f) ?? -Infinity, f => number(lastSink(f), 1), 'num'],
  ['Max g', f => f.max.g ?? -Infinity, f => number(f.max.g, 1), 'num'],
  ['Max q kPa', f => f.max.q_kpa ?? -Infinity, f => number(f.max.q_kpa), 'num'],
  ['Schema', f => Number(f.schema) || 0, f => esc(f.schema ?? ''), 'num'],
  ['Open', null, f => `<a href="index.html?mode=control&flight=${f.id}" target="_top">control</a> · <a href="index.html?flight=${f.id}&compare=pick" target="_top" title="Open and choose a flight to compare with">compare</a>`, 'nowrap'],
];

let flights = [], sortColumn = 0, sortDirection = -1;

function matches(flight) {
  const text = [flight.id, flight.number, flight.program, flight.body, flight.runway, flight.outcome, flight.summary,
    ...(flight.tags || []), ...flight.steps, ...flight.go_arounds, ...Object.keys(flight.warnings), date(flight.date)].join(' ').toLowerCase();
  return $('search').value.toLowerCase().split(/\s+/).filter(Boolean).every(word =>
    word.startsWith('-') && word.length > 1 ? !text.includes(word.slice(1)) : text.includes(word));
}

function render() {
  const [program, body, outcome] = ['program', 'body', 'outcome'].map(id => $(id).value);
  const shown = flights.filter(f => (!program || f.program === program) && (!body || f.body === body) &&
    (!outcome || f.outcome === outcome) && ($('empty').checked || outcome === 'no-telemetry' || f.samples > 0) && matches(f));
  const read = COLUMNS[sortColumn][1];
  shown.sort((a, b) => { const x = read(a), y = read(b); return (typeof x === 'string' ? x.localeCompare(y) : x - y) * sortDirection || b.number - a.number; });
  $('rows').innerHTML = shown.map(f => `<tr>${COLUMNS.map(([, , cell, style = '']) => `<td class="${style}">${cell(f)}</td>`).join('')}</tr>`).join('');
  $('count').textContent = `${shown.length} of ${flights.length} flights`;
  $('head').innerHTML = COLUMNS.map(([label, sort], i) => `<th data-column="${sort ? i : ''}">${label}${i === sortColumn ? (sortDirection > 0 ? ' ▲' : ' ▼') : ''}</th>`).join('');
}

$('head').onclick = event => {
  const column = event.target.closest('th')?.dataset.column;
  if (!column) return;
  sortDirection = Number(column) === sortColumn ? -sortDirection : -1;
  sortColumn = Number(column);
  render();
};
for (const id of ['search', 'program', 'body', 'outcome', 'empty']) $(id).addEventListener('input', () => {
  const query = new URLSearchParams();
  for (const key of ['search', 'program', 'body', 'outcome']) if ($(key).value) query.set(key, $(key).value);
  history.replaceState(null, '', `?${query}`);
  render();
});

async function load() {
  const response = await fetch('api/logbook');
  if (!response.ok) throw new Error(response.statusText);
  const body = await response.json();
  flights = body.flights;
  for (const key of ['program', 'body', 'outcome']) {
    const values = [...new Set(flights.map(f => f[key]).filter(Boolean))].sort();
    $(key).insertAdjacentHTML('beforeend', values.map(v => `<option>${esc(v)}</option>`).join(''));
  }
  const query = new URLSearchParams(location.search);
  for (const key of ['search', 'program', 'body', 'outcome']) if (query.get(key)) $(key).value = query.get(key);
  const described = flights.filter(f => f.summary).length;
  $('status').textContent = `${flights.length} flights from ${body.logDir} · ${described} described`;
  render();
}
load().catch(error => { $('status').textContent = `Could not load the logbook: ${error.message}. Start it with tools/flight-replay/serve.py.`; });
