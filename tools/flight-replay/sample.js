// Optional sample: stitched return flight (flights 194 + 195 + 210, orbit to runway).
const put = (id, blob, name) => { const dt = new DataTransfer(); dt.items.add(new File([blob], name, { type: 'text/csv' })); document.getElementById(id).files = dt.files; };
document.getElementById('sample-return')?.addEventListener('click', async () => {
  const [f, e] = await Promise.all(['stitched/flight.csv', 'stitched/events.csv'].map(u => fetch(u).then(r => r.blob())));
  put('flight-file', f, 'flight.csv'); put('event-file', e, 'events.csv'); document.getElementById('load').click();
});
document.getElementById('logs-toggle')?.addEventListener('click', () => document.body.classList.toggle('logs'));
