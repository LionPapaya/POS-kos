// Follow a flight log while kOS is still writing it. The server hands out whole
// lines from a byte offset; this turns them into the same row objects the
// replay loads from a complete file. No DOM, so node --test covers it.
import { parseCsv } from './replay-csv.js';

// Parses successive chunks of one CSV, remembering the header and any record
// that is still open (a quoted field can span a chunk boundary).
export function createCsvStream() {
  let header = '', carry = '';
  return {
    push(text) {
      carry += text;
      if (!header) {
        const end = carry.indexOf('\n');
        if (end < 0) return [];
        header = carry.slice(0, end + 1); carry = carry.slice(end + 1);
      }
      if (!carry) return [];
      if ((carry.split('"').length - 1) % 2) return [];
      const rows = parseCsv(header + carry);
      carry = '';
      return rows;
    },
    reset() { header = ''; carry = ''; },
  };
}

export async function liveStatus(fetcher = fetch) {
  const response = await fetcher('api/live');
  if (!response.ok) throw new Error(response.statusText || 'The replay server has no log folder.');
  return response.json();
}

export async function fetchLog(id, fetcher = fetch) {
  const [flight, events] = await Promise.all(['flight', 'events'].map(async name => {
    const response = await fetcher(`api/log/${encodeURIComponent(id)}/${name}.csv`);
    return response.ok ? parseCsv(await response.text()) : [];
  }));
  return { rows: flight, events };
}

// Poll one flight. onData({rows, events, reset, age, caughtUp}) gets only what
// is new. `reset` means the file was replaced and earlier rows are void.
export function createTail(id, { onData, onError = () => {}, interval = 500, fetcher = fetch }) {
  const files = ['flight', 'events'].map(name => ({ name, offset: 0, stream: createCsvStream() }));
  let stopped = false, timer = null;
  async function read(file) {
    const response = await fetcher(`api/tail/${encodeURIComponent(id)}/${file.name}?offset=${file.offset}`);
    if (!response.ok) throw new Error(`Cannot read ${id}: ${response.statusText}`);
    const next = Number(response.headers.get('X-Next-Offset'));
    const size = Number(response.headers.get('X-File-Size'));
    const age = Number(response.headers.get('X-Age'));
    const text = await response.text();
    const reset = next - new TextEncoder().encode(text).length < file.offset;
    if (reset) file.stream.reset();
    const behind = next > file.offset && size - next > 0;
    file.offset = next;
    return { rows: file.stream.push(text), reset, age, behind };
  }
  async function poll() {
    if (stopped) return;
    let behind = false;
    try {
      const [flight, events] = await Promise.all(files.map(read));
      behind = flight.behind || events.behind;
      if (!stopped) onData({ rows: flight.rows, events: events.rows, reset: flight.reset, age: Math.min(flight.age, events.age), caughtUp: !behind });
    } catch (error) { if (!stopped) onError(error); }
    if (!stopped) timer = setTimeout(poll, behind ? 0 : interval);
  }
  poll();
  return { stop() { stopped = true; clearTimeout(timer); } };
}
