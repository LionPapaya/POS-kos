// Radio effects shared by the voice lab and Mission Control: the band limit, drive and compression of the
// voice, a static bed under the call, squelch clicks at key-up and key-down, and Quindar tones
// (2525 Hz up, 2475 Hz down, as on the Apollo air-to-ground loop).

const noiseBuffer = (ctx, seconds = 2) => {
  const buffer = ctx.createBuffer(1, Math.round(ctx.sampleRate * seconds), ctx.sampleRate);
  const data = buffer.getChannelData(0);
  for (let i = 0; i < data.length; i++) data[i] = Math.random() * 2 - 1;
  return buffer;
};

// Soft clipping curve; amount 0 leaves the voice clean.
function driveCurve(amount) {
  const size = 1024, curve = new Float32Array(size), k = amount * 60;
  for (let i = 0; i < size; i++) {
    const x = i * 2 / (size - 1) - 1;
    curve[i] = k === 0 ? x : (3 + k) * x / (Math.PI + k * Math.abs(x));
  }
  return curve;
}

// Voice path: band limit, drive, compression, then out.
function buildChain(ctx, p, out) {
  const input = ctx.createGain();
  const hp = ctx.createBiquadFilter(); hp.type = 'highpass'; hp.frequency.value = p.highpass;
  const lp = ctx.createBiquadFilter(); lp.type = 'lowpass'; lp.frequency.value = p.lowpass;
  const shaper = ctx.createWaveShaper(); shaper.curve = driveCurve(p.drive); shaper.oversample = '4x';
  const comp = ctx.createDynamicsCompressor();
  comp.threshold.value = -24; comp.ratio.value = 6; comp.attack.value = .003; comp.release.value = .2;
  input.connect(hp).connect(lp).connect(shaper).connect(comp).connect(out);
  return input;
}

// Static bed under the call; crackle jumps its level at random moments. Returns a stop function.
function startStatic(ctx, p, into) {
  if (p.noise <= 0 && p.crackle <= 0) return () => {};
  const source = ctx.createBufferSource();
  source.buffer = noiseBuffer(ctx); source.loop = true;
  const band = ctx.createBiquadFilter(); band.type = 'bandpass'; band.frequency.value = 1800; band.Q.value = .7;
  const level = ctx.createGain(); level.gain.value = p.noise;
  source.connect(band).connect(level).connect(into);
  source.start();
  const timer = p.crackle > 0 ? setInterval(() => {
    if (Math.random() < p.crackle * .6) {
      const t = ctx.currentTime;
      level.gain.setValueAtTime(p.noise + p.crackle * .4 * Math.random(), t);
      level.gain.setValueAtTime(p.noise, t + .02 + Math.random() * .04);
    }
  }, 40) : null;
  return () => { clearInterval(timer); try { source.stop(); } catch { /* already stopped */ } };
}

function squelch(ctx, into, at, length = .12) {
  const source = ctx.createBufferSource();
  source.buffer = noiseBuffer(ctx, length);
  const gain = ctx.createGain();
  gain.gain.setValueAtTime(.25, at);
  gain.gain.exponentialRampToValueAtTime(.001, at + length);
  source.connect(gain).connect(into);
  source.start(at); source.stop(at + length);
}

function tone(ctx, into, at, frequency, length = .25) {
  const oscillator = ctx.createOscillator(); oscillator.frequency.value = frequency;
  const gain = ctx.createGain();
  gain.gain.setValueAtTime(.15, at); gain.gain.setValueAtTime(.15, at + length - .01);
  gain.gain.linearRampToValueAtTime(0, at + length);
  oscillator.connect(gain).connect(into);
  oscillator.start(at); oscillator.stop(at + length);
}

// Plays one transmission through the radio chain. `p` holds the effect settings (see voice-lab.html).
// onStart fires as the voice begins, onEnd when it finishes. Returns { stop } to cut it short.
export function playRadio(ctx, buffer, p, { onStart = () => {}, onEnd = () => {} } = {}) {
  const gain = ctx.createGain();
  gain.connect(ctx.destination);
  const chain = buildChain(ctx, p, gain);
  const lead = p.quindar ? .3 : .05, at = ctx.currentTime + lead, length = buffer.duration;
  const voice = ctx.createBufferSource();
  voice.buffer = buffer; voice.connect(chain);
  const stopStatic = startStatic(ctx, p, chain);
  if (p.squelch) squelch(ctx, chain, at - .02);
  if (p.quindar) tone(ctx, chain, at - .3, 2525);
  voice.start(at);
  if (p.squelch) squelch(ctx, chain, at + length);
  if (p.quindar) tone(ctx, chain, at + length, 2475);
  const tail = (p.squelch ? .12 : 0) + (p.quindar ? .25 : 0);
  let done = false;
  const halt = () => {
    if (done) return;
    done = true;
    clearTimeout(startTimer); clearTimeout(endTimer);
    stopStatic();
    try { voice.stop(); } catch { /* already finished */ }
    gain.gain.cancelScheduledValues(ctx.currentTime);
    gain.gain.setValueAtTime(0, ctx.currentTime);
  };
  const startTimer = setTimeout(onStart, lead * 1000);
  const endTimer = setTimeout(() => { halt(); onEnd(); }, (lead + length + tail) * 1000);
  return { stop: halt };
}
