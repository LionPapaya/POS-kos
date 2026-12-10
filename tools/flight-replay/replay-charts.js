// Time-series graph dock for the replay. Canvas 2D, no dependencies.
// Every chart shares one time window, a playhead synced to the replay,
// click-to-seek, drag-to-zoom, and a hover crosshair with values.
import { intervalAt } from './replay-timing.js';
import { availablePresets, defaultCharts, humanize, isBankCommand, BANK_COMMAND_SIGN } from './replay-analysis.js';

// Categorical hues stepped for a dark surface, assigned in fixed order.
export const SERIES_COLORS = ['#338ced', '#e76624', '#00a888', '#d28e05', '#e24d8b', '#0aac23', '#9887ef', '#eb6263'];
const STATE_COLORS = ['#2b5f8a', '#7a4a2a', '#1f6b5c', '#6d5a1c', '#6e3a58', '#2d6a35', '#4f4588', '#7a3436', '#3d5566', '#5c4d3c'];
const LEVEL_COLORS = { warning: '#dc3c3d', caution: '#fbb315', good: '#0aac23', info: '#7f98a8' };
const INK = '#c9dbe4', INK_DIM = '#7f98a8', GRID = 'rgba(140,170,190,.13)', AXIS = 'rgba(140,170,190,.35)';
const MARGIN = { left: 58, right: 10, top: 8, bottom: 20 };
const LANE = 17;

const esc = value => String(value ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
const clockText = seconds => {
  const sign = seconds < 0 ? '−' : ''; seconds = Math.abs(seconds);
  const h = Math.floor(seconds / 3600), m = Math.floor(seconds / 60) % 60, s = seconds - Math.floor(seconds / 60) * 60;
  const sec = seconds % 1 > .05 && seconds < 600 ? s.toFixed(1).padStart(4, '0') : String(Math.floor(s)).padStart(2, '0');
  return `${sign}${h ? `${h}:${String(m).padStart(2, '0')}` : m}:${sec}`;
};
export function niceTicks(min, max, count = 4) {
  if (!(max > min)) return [min];
  const raw = (max - min) / count, power = 10 ** Math.floor(Math.log10(raw));
  const step = [1, 2, 2.5, 5, 10].map(f => f * power).find(s => s >= raw) || power * 10;
  const ticks = [];
  for (let v = Math.ceil(min / step) * step; v <= max + step * 1e-9; v += step) ticks.push(Math.abs(v) < step * 1e-9 ? 0 : v);
  return ticks;
}
export const formatValue = (value, span = Math.abs(value)) => {
  if (!Number.isFinite(value)) return '—';
  const abs = Math.abs(value);
  if (abs >= 1e6) return `${(value / 1e6).toFixed(abs >= 1e7 ? 1 : 2)}M`;
  if (abs >= 1e4) return `${(value / 1e3).toFixed(abs >= 1e5 ? 0 : 1)}k`;
  const digits = span >= 100 ? 0 : span >= 10 ? 1 : span >= 1 ? 2 : 3;
  return value.toLocaleString(undefined, { maximumFractionDigits: digits });
};

export function createChartDock(root, { onSeek = () => {}, storageKey = 'pos-replay-charts' } = {}) {
  root.innerHTML = `
    <div class="chart-toolbar">
      <strong>Graphs</strong>
      <select class="chart-preset" aria-label="Add a preset chart"><option value="">+ Preset…</option></select>
      <span class="chart-add"><input class="chart-variable" list="chart-variable-list" placeholder="Add variable… (any column)" aria-label="Add a variable to graph"><datalist id="chart-variable-list"></datalist></span>
      <button type="button" class="chart-reset" title="Show the whole flight (double-click a chart)">Full flight</button>
      <label class="chart-follow" title="Keep a window around the playhead"><input type="checkbox" class="chart-follow-input"> Follow</label>
      <span class="chart-hint">Click to seek · drag to zoom · scroll sideways or shift-scroll to pan · ± flips a line's sign</span>
    </div>
    <div class="chart-scroll" title="Drag to scroll the zoomed graphs left and right"><div class="chart-thumb"></div></div>
    <div class="chart-list"></div>`;
  const list = root.querySelector('.chart-list'), presetSelect = root.querySelector('.chart-preset');
  const variableInput = root.querySelector('.chart-variable'), datalist = root.querySelector('datalist');
  const followInput = root.querySelector('.chart-follow-input');
  let clock = [], series = new Map(), phases = [], moments = [], charts = [], view = [0, 1], time = 0, logKey = '';
  let targetChart = null, follow = false, followSpan = 120;
  // Compared flights: [{ label, dash, values(key) -> Float64Array on this clock }]
  let ghosts = [];
  const duration = () => clock.at(-1) || 1;

  // Graph layouts are remembered per POS program (reentry, ascent, …).
  function save() {
    try {
      const saved = JSON.parse(localStorage.getItem(storageKey) || '{}');
      saved[logKey] = charts.map(chart => ({ keys: chart.keys, inverted: [...chart.inverted] }));
      localStorage.setItem(storageKey, JSON.stringify(saved));
    } catch {}
  }
  function restore() {
    try {
      const keys = JSON.parse(localStorage.getItem(storageKey) || '{}')[logKey];
      if (Array.isArray(keys)) return keys.map(group => Array.isArray(group) ? { keys: group } : group)
        .map(group => ({ keys: (group.keys || []).filter(key => series.has(key)), inverted: group.inverted })).filter(group => group.keys.length);
    } catch {}
    return null;
  }

  // Charts never mix units on one axis: incoming keys are grouped by unit.
  function splitByUnit(keys) {
    const groups = new Map();
    for (const key of keys) {
      const spec = series.get(key); if (!spec) continue;
      const group = spec.type === 'state' ? '__state' : `u:${spec.unit}`;
      if (!groups.has(group)) groups.set(group, []);
      groups.get(group).push(key);
    }
    return [...groups.values()];
  }
  function addChart(keys, title = '', inverted) {
    for (const group of splitByUnit(keys)) charts.push(makeChart(group.slice(0, 8), title, inverted));
    save(); layout();
  }
  function addVariable(key) {
    const spec = series.get(key); if (!spec) return false;
    const compatible = chart => chart.keys.length < 8 && !chart.keys.includes(key) &&
      (spec.type === 'state' ? chart.kind === 'state' : chart.kind === 'numeric' && series.get(chart.keys[0])?.unit === spec.unit);
    const target = targetChart && charts.includes(targetChart) && compatible(targetChart) ? targetChart : null;
    if (target) { target.keys.push(key); if (defaultInverted(key)) target.inverted.add(key); target.title = ''; refreshChart(target); save(); }
    else addChart([key]);
    root.querySelector('.chart-list').lastElementChild?.scrollIntoView({ block: 'nearest' });
    return true;
  }

  // POS logs bank commands with the opposite sign to roll, so by default
  // they are drawn flipped into the roll frame and overlay the flown roll.
  const defaultInverted = key => BANK_COMMAND_SIGN < 0 && isBankCommand(key);
  function makeChart(keys, title, inverted) {
    const kind = series.get(keys[0])?.type === 'state' ? 'state' : 'numeric';
    const card = document.createElement('div'); card.className = 'chart-card';
    card.innerHTML = `<div class="chart-head"><span class="chart-title"></span><span class="chart-legend"></span>
      <span class="chart-actions"><button type="button" class="chart-target" title="Add the next variable to this chart">+ to this</button><button type="button" class="chart-remove" title="Remove chart" aria-label="Remove chart">×</button></span></div>
      <div class="chart-plot"><canvas class="chart-base"></canvas><canvas class="chart-overlay"></canvas><div class="chart-tip" hidden></div></div>`;
    const chart = { keys: keys.slice(), title, kind, card, base: card.querySelector('.chart-base'), overlay: card.querySelector('.chart-overlay'),
      tip: card.querySelector('.chart-tip'), legend: card.querySelector('.chart-legend'), plot: card.querySelector('.chart-plot'), width: 0, height: 0, y: null, hover: null, drag: null,
      inverted: new Set(Array.isArray(inverted) ? inverted : keys.filter(defaultInverted)) };
    card.querySelector('.chart-remove').onclick = () => { charts.splice(charts.indexOf(chart), 1); card.remove(); if (targetChart === chart) targetChart = null; save(); };
    card.querySelector('.chart-target').onclick = () => {
      targetChart = targetChart === chart ? null : chart;
      for (const other of charts) other.card.classList.toggle('targeted', other === targetChart);
      if (targetChart) variableInput.focus();
    };
    chart.legend.onclick = event => {
      const flip = event.target.closest('[data-invert]')?.dataset.invert;
      if (flip) { if (chart.inverted.has(flip)) chart.inverted.delete(flip); else chart.inverted.add(flip); refreshChart(chart); save(); return; }
      const key = event.target.closest('[data-remove]')?.dataset.remove; if (!key) return;
      chart.keys = chart.keys.filter(k => k !== key);
      if (!chart.keys.length) card.querySelector('.chart-remove').click(); else { refreshChart(chart); save(); }
    };
    bindPointer(chart);
    return chart;
  }
  function chartTitle(chart) {
    if (chart.title) return chart.title;
    return chart.keys.length === 1 ? series.get(chart.keys[0])?.label || humanize(chart.keys[0]) : chart.keys.map(key => series.get(key)?.label || key).join(' · ');
  }
  function plotHeight(chart) { return chart.kind === 'state' ? chart.keys.length * LANE + 4 : 132; }
  function refreshChart(chart) {
    const unit = chart.kind === 'numeric' ? series.get(chart.keys[0])?.unit : '';
    chart.card.querySelector('.chart-title').textContent = `${chartTitle(chart)}${unit ? ` (${unit})` : ''}`;
    chart.plot.style.height = `${plotHeight(chart) + MARGIN.top + MARGIN.bottom}px`;
    resizeChart(chart); drawBase(chart); updateLegend(chart); drawOverlay(chart);
  }
  function layout() {
    list.replaceChildren(...charts.map(chart => chart.card));
    if (!charts.length) list.innerHTML = '<p class="chart-empty">No graphs yet. Pick a preset or type a variable name above.</p>';
    charts.forEach(refreshChart);
  }
  function resizeChart(chart) {
    const box = chart.plot.getBoundingClientRect(), ratio = Math.min(2, window.devicePixelRatio || 1);
    chart.width = Math.max(120, box.width); chart.height = Math.max(40, box.height);
    for (const canvas of [chart.base, chart.overlay]) {
      canvas.width = Math.round(chart.width * ratio); canvas.height = Math.round(chart.height * ratio);
      canvas.style.width = `${chart.width}px`; canvas.style.height = `${chart.height}px`;
      canvas.getContext('2d').setTransform(ratio, 0, 0, ratio, 0, 0);
    }
  }
  const plotWidth = chart => chart.width - MARGIN.left - MARGIN.right;
  const xOf = (chart, t) => MARGIN.left + (t - view[0]) / (view[1] - view[0] || 1) * plotWidth(chart);
  const tOf = (chart, x) => view[0] + (x - MARGIN.left) / plotWidth(chart) * (view[1] - view[0]);

  function visibleRange() {
    const i0 = Math.max(0, intervalAt(clock, view[0])), i1 = Math.min(clock.length - 1, intervalAt(clock, view[1]) + 1);
    return [i0, i1];
  }
  function yRange(chart, i0, i1) {
    let min = Infinity, max = -Infinity;
    for (const key of chart.keys) {
      const values = series.get(key)?.values; if (!values) continue;
      const sign = chart.inverted.has(key) ? -1 : 1;
      for (const line of [values, ...ghosts.map(ghost => ghost.values(key))]) {
        if (!line) continue;
        for (let i = i0; i <= i1; i++) { const v = sign * line[i]; if (v < min) min = v; if (v > max) max = v; }
      }
    }
    if (!Number.isFinite(min)) return [0, 1];
    if (max - min < 1e-9) { const pad = Math.abs(min) * .05 || 1; return [min - pad, max + pad]; }
    const pad = (max - min) * .07; return [min - pad, max + pad];
  }

  function drawPhases(ctx, chart, h) {
    phases.forEach((phase, i) => {
      const x0 = Math.max(MARGIN.left, xOf(chart, phase.start)), x1 = Math.min(chart.width - MARGIN.right, xOf(chart, phase.end));
      if (x1 <= x0) return;
      if (i % 2) { ctx.fillStyle = 'rgba(150,190,210,.045)'; ctx.fillRect(x0, MARGIN.top, x1 - x0, h); }
      if (x1 - x0 > 70 && chart === charts[0]) {
        ctx.fillStyle = 'rgba(160,190,205,.55)'; ctx.font = '10px -apple-system, sans-serif'; ctx.textBaseline = 'top';
        ctx.fillText(humanize(phase.label).slice(0, Math.floor((x1 - x0 - 8) / 6)), x0 + 4, MARGIN.top + 2);
      }
    });
    for (const moment of moments) {
      if (moment.level !== 'warning' && moment.level !== 'caution' && moment.kind !== 'touchdown' && moment.kind !== 'liftoff') continue;
      const x = xOf(chart, moment.time); if (x < MARGIN.left || x > chart.width - MARGIN.right) continue;
      ctx.strokeStyle = LEVEL_COLORS[moment.level] || INK_DIM; ctx.globalAlpha = .45; ctx.setLineDash([3, 3]);
      ctx.beginPath(); ctx.moveTo(x + .5, MARGIN.top); ctx.lineTo(x + .5, MARGIN.top + h); ctx.stroke();
      ctx.setLineDash([]); ctx.globalAlpha = 1;
    }
  }
  function drawTimeAxis(ctx, chart, h) {
    const ticks = niceTicks(view[0], view[1], Math.max(2, Math.floor(plotWidth(chart) / 110)));
    ctx.fillStyle = INK_DIM; ctx.font = '10px ui-monospace, Menlo, monospace'; ctx.textBaseline = 'top'; ctx.textAlign = 'center';
    for (const t of ticks) {
      const x = xOf(chart, t); if (x < MARGIN.left - 1 || x > chart.width - MARGIN.right + 1) continue;
      ctx.strokeStyle = GRID; ctx.beginPath(); ctx.moveTo(x + .5, MARGIN.top); ctx.lineTo(x + .5, MARGIN.top + h); ctx.stroke();
      ctx.fillText(clockText(t), x, MARGIN.top + h + 5);
    }
    ctx.textAlign = 'left';
  }
  function drawBase(chart) {
    const ctx = chart.base.getContext('2d'), h = plotHeight(chart);
    ctx.clearRect(0, 0, chart.width, chart.height);
    if (!clock.length) return;
    drawPhases(ctx, chart, h); drawTimeAxis(ctx, chart, h);
    const [i0, i1] = visibleRange();
    ctx.save(); ctx.beginPath(); ctx.rect(MARGIN.left, MARGIN.top, plotWidth(chart), h); ctx.clip();
    if (chart.kind === 'state') {
      chart.keys.forEach((key, lane) => {
        const spec = series.get(key); if (!spec) return;
        const y = MARGIN.top + lane * LANE + 2;
        let start = i0;
        for (let i = i0 + 1; i <= i1 + 1; i++) {
          if (i <= i1 && spec.codes[i] === spec.codes[start]) continue;
          const label = spec.labels[spec.codes[start]];
          const x0 = xOf(chart, clock[start]), x1 = xOf(chart, clock[Math.min(i, clock.length - 1)]);
          if (label) {
            ctx.fillStyle = STATE_COLORS[spec.codes[start] % STATE_COLORS.length]; ctx.fillRect(x0, y, Math.max(1, x1 - x0 - 1), LANE - 3);
            if (x1 - x0 > 34) { ctx.fillStyle = '#e6f1f5'; ctx.font = '10px -apple-system, sans-serif'; ctx.textBaseline = 'middle'; ctx.fillText(humanize(label).slice(0, Math.floor((Math.min(x1, chart.width) - Math.max(x0, MARGIN.left) - 6) / 5.6)), Math.max(x0, MARGIN.left) + 3, y + (LANE - 3) / 2); }
          }
          start = i;
        }
      });
      ctx.restore();
      ctx.fillStyle = INK_DIM; ctx.font = '10px -apple-system, sans-serif'; ctx.textBaseline = 'middle'; ctx.textAlign = 'right';
      chart.keys.forEach((key, lane) => ctx.fillText((series.get(key)?.label || key).slice(0, 9), MARGIN.left - 5, MARGIN.top + lane * LANE + LANE / 2));
      ctx.textAlign = 'left';
      return;
    }
    const [ymin, ymax] = chart.y = yRange(chart, i0, i1);
    const yOf = v => MARGIN.top + h - (v - ymin) / (ymax - ymin) * h;
    chart.yOf = yOf;
    ctx.restore();
    const ticks = niceTicks(ymin, ymax, 4);
    ctx.font = '10px ui-monospace, Menlo, monospace'; ctx.textBaseline = 'middle'; ctx.textAlign = 'right';
    for (const v of ticks) {
      const y = yOf(v); if (y < MARGIN.top - 1 || y > MARGIN.top + h + 1) continue;
      ctx.strokeStyle = v === 0 ? AXIS : GRID; ctx.beginPath(); ctx.moveTo(MARGIN.left, Math.round(y) + .5); ctx.lineTo(chart.width - MARGIN.right, Math.round(y) + .5); ctx.stroke();
      ctx.fillStyle = INK_DIM; ctx.fillText(formatValue(v, ymax - ymin), MARGIN.left - 6, y);
    }
    ctx.textAlign = 'left';
    ctx.save(); ctx.beginPath(); ctx.rect(MARGIN.left, MARGIN.top - 1, plotWidth(chart), h + 2); ctx.clip();
    ctx.lineWidth = 1.6; ctx.lineJoin = 'round';
    const pixels = Math.max(1, Math.round(plotWidth(chart)));
    chart.keys.forEach((key, s) => {
      const raw = series.get(key)?.values; if (!raw) return;
      const sign = chart.inverted.has(key) ? -1 : 1;
      const at = i => sign * raw[i];
      ctx.strokeStyle = SERIES_COLORS[s % SERIES_COLORS.length]; ctx.beginPath();
      let pen = false;
      if (i1 - i0 > pixels * 3) {
        // Min/max per pixel column keeps spikes visible on long high-rate logs.
        let column = -1, lo = Infinity, hi = -Infinity, first = NaN, last = NaN;
        const flush = () => {
          if (column < 0 || !Number.isFinite(lo)) { pen = false; return; }
          const x = MARGIN.left + column + .5;
          if (!pen) ctx.moveTo(x, yOf(first)); else ctx.lineTo(x, yOf(first));
          ctx.lineTo(x, yOf(lo)); ctx.lineTo(x, yOf(hi)); ctx.lineTo(x, yOf(last)); pen = true;
        };
        for (let i = i0; i <= i1; i++) {
          const c = Math.floor(xOf(chart, clock[i]) - MARGIN.left);
          if (c !== column) { flush(); column = c; lo = Infinity; hi = -Infinity; first = NaN; }
          const v = at(i); if (!Number.isFinite(v)) { flush(); column = -1; continue; }
          if (!Number.isFinite(first)) first = v; last = v; if (v < lo) lo = v; if (v > hi) hi = v;
        }
        flush();
      } else {
        for (let i = i0; i <= i1; i++) {
          const v = at(i); if (!Number.isFinite(v)) { pen = false; continue; }
          const x = xOf(chart, clock[i]), y = yOf(v);
          if (pen) ctx.lineTo(x, y); else { ctx.moveTo(x, y); pen = true; }
        }
      }
      ctx.stroke();
    });
    // Compared flights: same colour as the line they belong to, but dashed.
    for (const ghost of ghosts) chart.keys.forEach((key, s) => {
      const values = ghost.values(key); if (!values) return;
      const sign = chart.inverted.has(key) ? -1 : 1, step = Math.max(1, Math.floor((i1 - i0) / (pixels * 2)));
      ctx.strokeStyle = SERIES_COLORS[s % SERIES_COLORS.length]; ctx.globalAlpha = .7; ctx.lineWidth = 1.2; ctx.setLineDash(ghost.dash);
      ctx.beginPath();
      let pen = false;
      for (let i = i0; i <= i1; i += step) {
        const v = sign * values[i]; if (!Number.isFinite(v)) { pen = false; continue; }
        const x = xOf(chart, clock[i]), y = yOf(v);
        if (pen) ctx.lineTo(x, y); else { ctx.moveTo(x, y); pen = true; }
      }
      ctx.stroke(); ctx.setLineDash([]); ctx.globalAlpha = 1;
    });
    ctx.restore();
  }
  function valueAt(key, t, chart) {
    const spec = series.get(key); if (!spec) return null;
    if (spec.type !== 'state' && chart?.inverted.has(key)) return -valueAt(key, t);
    const i = intervalAt(clock, t);
    if (spec.type === 'state') return humanize(spec.labels[spec.codes[i]] || '—');
    const a = spec.values[i], b = spec.values[i + 1];
    if (!Number.isFinite(b) || !Number.isFinite(a) || clock[i + 1] === clock[i]) return a;
    return a + (b - a) * Math.min(1, Math.max(0, (t - clock[i]) / (clock[i + 1] - clock[i])));
  }
  function updateLegend(chart) {
    const span = chart.y ? chart.y[1] - chart.y[0] : 100;
    chart.legend.innerHTML = chart.keys.map((key, s) => {
      const spec = series.get(key), v = valueAt(key, time, chart);
      const swatch = chart.kind === 'numeric' ? `<i style="background:${SERIES_COLORS[s % SERIES_COLORS.length]}"></i>` : '';
      const value = typeof v === 'string' ? esc(v) : formatValue(v, span);
      const flipped = chart.inverted.has(key);
      const flip = chart.kind === 'numeric' ? `<button type="button" class="${flipped ? 'flipped' : ''}" data-invert="${esc(key)}" title="${flipped ? 'Drawn sign-flipped (−1 ×). Click to show as logged.' : 'Flip this line\'s sign'}" aria-pressed="${flipped}" aria-label="Flip sign of ${esc(spec?.label || key)}">±</button>` : '';
      return `<span class="chip${flipped ? ' inverted' : ''}" title="${esc(key)}${flipped ? ' (sign flipped)' : ''}">${swatch}${flipped ? '−' : ''}${esc(spec?.label || key)} <b>${value}</b>${flip}<button type="button" data-remove="${esc(key)}" aria-label="Remove ${esc(spec?.label || key)}">×</button></span>`;
    }).join('');
  }
  function drawOverlay(chart) {
    const ctx = chart.overlay.getContext('2d'), h = plotHeight(chart);
    ctx.clearRect(0, 0, chart.width, chart.height);
    if (!clock.length) return;
    const x = xOf(chart, time);
    if (x >= MARGIN.left && x <= chart.width - MARGIN.right) {
      ctx.strokeStyle = '#ffca5c'; ctx.lineWidth = 1.5; ctx.beginPath(); ctx.moveTo(x, MARGIN.top - 2); ctx.lineTo(x, MARGIN.top + h + 2); ctx.stroke();
      if (chart.kind === 'numeric' && chart.yOf) chart.keys.forEach((key, s) => {
        const v = valueAt(key, time, chart); if (!Number.isFinite(v)) return;
        ctx.fillStyle = SERIES_COLORS[s % SERIES_COLORS.length]; ctx.strokeStyle = '#0d1924'; ctx.lineWidth = 2;
        ctx.beginPath(); ctx.arc(x, chart.yOf(v), 4, 0, Math.PI * 2); ctx.fill(); ctx.stroke();
      });
    }
    if (chart.drag?.moved) {
      const a = Math.min(chart.drag.x, chart.drag.x1), b = Math.max(chart.drag.x, chart.drag.x1);
      ctx.fillStyle = 'rgba(123,222,237,.14)'; ctx.fillRect(a, MARGIN.top, b - a, h);
      ctx.strokeStyle = 'rgba(123,222,237,.6)'; ctx.lineWidth = 1; ctx.strokeRect(a + .5, MARGIN.top + .5, b - a, h);
    } else if (chart.hover != null) {
      ctx.strokeStyle = 'rgba(220,235,245,.45)'; ctx.lineWidth = 1; ctx.beginPath(); ctx.moveTo(chart.hover + .5, MARGIN.top); ctx.lineTo(chart.hover + .5, MARGIN.top + h); ctx.stroke();
    }
  }
  function showTip(chart, x) {
    const t = tOf(chart, x), span = chart.y ? chart.y[1] - chart.y[0] : 100;
    const near = moments.filter(m => Math.abs(xOf(chart, m.time) - x) < 5).slice(0, 2);
    chart.tip.innerHTML = `<time>${clockText(t)}</time>` + chart.keys.map((key, s) => {
      const v = valueAt(key, t, chart), spec = series.get(key);
      const swatch = chart.kind === 'numeric' ? `<i style="background:${SERIES_COLORS[s % SERIES_COLORS.length]}"></i>` : '';
      const others = chart.kind === 'numeric' ? ghosts.map(ghost => {
        const other = ghost.values(key)?.[intervalAt(clock, t)];
        return Number.isFinite(other) ? ` · ${esc(ghost.label)} ${formatValue(chart.inverted.has(key) ? -other : other, span)}` : '';
      }).join('') : '';
      return `<div>${swatch}${chart.inverted.has(key) ? '−' : ''}${esc(spec?.label || key)} <b>${typeof v === 'string' ? esc(v) : `${formatValue(v, span)} ${esc(spec?.unit || '')}`}</b>${others}</div>`;
    }).join('') + near.map(m => `<div class="tip-moment ${m.level}">◆ ${esc(m.label)}</div>`).join('');
    chart.tip.hidden = false;
    const tipWidth = chart.tip.offsetWidth;
    chart.tip.style.left = `${x + 14 + tipWidth > chart.width ? x - tipWidth - 14 : x + 14}px`;
  }
  function bindPointer(chart) {
    const local = event => event.clientX - chart.overlay.getBoundingClientRect().left;
    const inPlot = x => Math.min(chart.width - MARGIN.right, Math.max(MARGIN.left, x));
    chart.overlay.onpointerdown = event => {
      if (!clock.length || event.button !== 0) return;
      chart.overlay.setPointerCapture(event.pointerId);
      chart.drag = { x: inPlot(local(event)), x1: inPlot(local(event)), moved: false };
    };
    chart.overlay.onpointermove = event => {
      const x = inPlot(local(event));
      if (chart.drag) { chart.drag.x1 = x; chart.drag.moved ||= Math.abs(x - chart.drag.x) > 4; chart.tip.hidden = true; }
      else { chart.hover = x; showTip(chart, x); }
      drawOverlay(chart);
    };
    chart.overlay.onpointerup = event => {
      const drag = chart.drag; chart.drag = null; if (!drag) return;
      if (drag.moved) {
        const a = tOf(chart, Math.min(drag.x, drag.x1)), b = tOf(chart, Math.max(drag.x, drag.x1));
        if (b - a > .2) { follow = false; followInput.checked = false; setView(a, b); }
      } else onSeek(Math.max(0, Math.min(duration(), tOf(chart, drag.x))));
      drawOverlay(chart);
    };
    chart.overlay.onpointercancel = () => { chart.drag = null; drawOverlay(chart); };
    chart.overlay.onpointerleave = () => { if (!chart.drag) { chart.hover = null; chart.tip.hidden = true; drawOverlay(chart); } };
    chart.overlay.ondblclick = () => { follow = false; followInput.checked = false; setView(0, duration()); };
    chart.overlay.onwheel = event => {
      if (!(event.ctrlKey || event.metaKey || event.altKey) || !clock.length) return;
      event.preventDefault(); event.stopPropagation();
      const t = tOf(chart, local(event)), factor = Math.exp(event.deltaY * .01);
      setView(t - (t - view[0]) * factor, t + (view[1] - t) * factor);
    };
  }
  // Sideways trackpad scroll or shift+wheel pans every chart in time.
  const pan = seconds => { if (view[1] - view[0] < duration() - 1e-6) { follow = false; followInput.checked = false; setView(view[0] + seconds, view[1] + seconds); } };
  list.addEventListener('wheel', event => {
    if (!clock.length || event.ctrlKey || event.metaKey || event.altKey) return;
    const sideways = Math.abs(event.deltaX) > Math.abs(event.deltaY);
    const delta = sideways ? event.deltaX : event.shiftKey ? event.deltaY || event.deltaX : 0;
    if (!delta) return;
    event.preventDefault();
    const width = charts[0] ? plotWidth(charts[0]) : list.clientWidth;
    pan(delta * (event.deltaMode === 1 ? 16 : 1) * (view[1] - view[0]) / Math.max(100, width));
  }, { passive: false });
  const scrollTrack = root.querySelector('.chart-scroll'), scrollThumb = root.querySelector('.chart-thumb');
  function updateScrollbar() {
    const total = duration();
    scrollThumb.style.left = `${view[0] / total * 100}%`; scrollThumb.style.width = `${Math.max(1, (view[1] - view[0]) / total * 100)}%`;
    scrollTrack.classList.toggle('zoomed', view[1] - view[0] < total - 1e-6);
  }
  scrollTrack.onpointerdown = event => {
    if (!clock.length || !scrollTrack.classList.contains('zoomed')) return;
    const box = scrollTrack.getBoundingClientRect(), span = view[1] - view[0];
    const at = x => (x - box.left) / box.width * duration();
    // Clicking the track jumps there; dragging moves the window.
    const grab = event.target === scrollThumb ? at(event.clientX) - view[0] : span / 2;
    follow = false; followInput.checked = false;
    setView(at(event.clientX) - grab, at(event.clientX) - grab + span);
    scrollTrack.setPointerCapture(event.pointerId);
    scrollTrack.onpointermove = move => setView(at(move.clientX) - grab, at(move.clientX) - grab + span);
    scrollTrack.onpointerup = scrollTrack.onpointercancel = () => { scrollTrack.onpointermove = null; };
  };
  function setView(a, b) {
    const total = duration(), span = Math.min(total, Math.max(.5, b - a));
    a = Math.max(0, Math.min(total - span, a)); view = [a, a + span];
    root.querySelector('.chart-reset').disabled = span >= total - 1e-6;
    updateScrollbar();
    charts.forEach(chart => { drawBase(chart); updateLegend(chart); drawOverlay(chart); });
  }

  presetSelect.onchange = () => {
    const preset = availablePresets(series).find(p => p.id === presetSelect.value);
    presetSelect.value = ''; if (preset) addChart(preset.keys, preset.title);
  };
  const commitVariable = () => {
    const text = variableInput.value.trim(); if (!text) return;
    const lower = text.toLowerCase();
    const key = series.has(text) ? text : [...series.values()].find(spec => spec.label.toLowerCase() === lower || spec.key.toLowerCase() === lower)?.key;
    if (key && addVariable(key)) { variableInput.value = ''; variableInput.classList.remove('invalid'); }
    else variableInput.classList.add('invalid');
  };
  variableInput.onchange = commitVariable;
  variableInput.onkeydown = event => { if (event.key === 'Enter') commitVariable(); };
  variableInput.oninput = () => variableInput.classList.remove('invalid');
  root.querySelector('.chart-reset').onclick = () => { follow = false; followInput.checked = false; setView(0, duration()); };
  followInput.onchange = () => { follow = followInput.checked; if (follow) { followSpan = Math.min(duration(), Math.max(10, view[1] - view[0] < duration() ? view[1] - view[0] : 120)); setTime(time); } };
  new ResizeObserver(() => { if (root.offsetParent !== null) charts.forEach(refreshChart); }).observe(list);

  function load(nextClock, nextSeries, { phases: nextPhases = [], moments: nextMoments = [], program = '', key = '' } = {}) {
    clock = nextClock; series = nextSeries; phases = nextPhases; moments = nextMoments; logKey = String(program || key || 'flight').toLowerCase(); time = 0;
    view = [0, duration()]; targetChart = null;
    const presets = availablePresets(series);
    presetSelect.innerHTML = '<option value="">+ Preset…</option>' + presets.map(p => `<option value="${esc(p.id)}">${esc(p.title)}</option>`).join('');
    const groups = new Map();
    for (const spec of series.values()) { if (!groups.has(spec.group)) groups.set(spec.group, []); groups.get(spec.group).push(spec); }
    datalist.innerHTML = [...series.values()].sort((a, b) => a.group.localeCompare(b.group) || a.key.localeCompare(b.key))
      .map(spec => `<option value="${esc(spec.key)}" label="${esc(`${spec.group} · ${spec.label}${spec.unit ? ` (${spec.unit})` : ''}`)}"></option>`).join('');
    variableInput.placeholder = `Add variable… (${series.size} graphable)`;
    const stored = restore();
    charts = [];
    const initial = stored?.length ? stored.map(group => ({ ...group, title: '' })) : defaultCharts(series, program);
    for (const chart of initial) for (const group of splitByUnit(chart.keys)) charts.push(makeChart(group, chart.title, chart.inverted?.filter(key => group.includes(key))));
    layout(); setView(0, duration());
  }
  // New samples of a live log: keep the layout and zoom, and keep the right
  // edge on the newest sample if it was there.
  function extend(nextClock, nextSeries, { phases: nextPhases = [], moments: nextMoments = [] } = {}) {
    const atEnd = view[1] >= duration() - 1e-6, whole = atEnd && view[0] <= 1e-6, span = view[1] - view[0];
    clock = nextClock; series = nextSeries; phases = nextPhases; moments = nextMoments;
    if (!charts.length) return load(nextClock, nextSeries, { phases, moments, program: logKey });
    if (whole) setView(0, duration()); else if (atEnd) setView(duration() - span, duration()); else setView(view[0], view[1]);
  }
  function setGhosts(next) { ghosts = next; charts.forEach(chart => { drawBase(chart); drawOverlay(chart); }); }
  function setTime(t, legends = true) {
    time = t;
    if (follow && clock.length) {
      const span = Math.min(followSpan, duration());
      if (t < view[0] || t > view[0] + span * .85 || Math.abs(view[1] - view[0] - span) > 1e-6) setView(t - span * .25, t - span * .25 + span);
    }
    charts.forEach(chart => { if (legends) updateLegend(chart); drawOverlay(chart); });
  }
  return { load, extend, setGhosts, setTime, addVariable, has: key => series.has(key), redraw: () => charts.forEach(refreshChart), get charts() { return charts.map(c => c.keys.slice()); } };
}
