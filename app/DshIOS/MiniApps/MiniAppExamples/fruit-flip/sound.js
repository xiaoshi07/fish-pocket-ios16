// Sounds made on the spot with Web Audio: no files, so they work offline and load instantly.
// They mix with whatever else is playing and follow the ring/silent switch, like a game's sounds.

const KEY = 'fruit-flip.sound';
let context;
let out;
let enabled = read();

function read() {
  try {
    return localStorage.getItem(KEY) !== 'off';
  } catch {
    return true;
  }
}

try {
  if (navigator.audioSession) navigator.audioSession.type = 'ambient';
} catch {}

/// iOS starts a page's audio only inside a tap, so every tap makes sure it is running.
function wake() {
  if (!enabled) return;
  try {
    if (!context) {
      context = new (window.AudioContext || window.webkitAudioContext)();
      out = context.createGain();
      out.gain.value = 0.8;
      const limiter = context.createDynamicsCompressor();
      limiter.threshold.value = -10;
      out.connect(limiter).connect(context.destination);
    }
    if (context.state !== 'running') context.resume();
  } catch {}
}
for (const type of ['pointerdown', 'pointerup', 'touchend', 'click', 'keydown']) {
  addEventListener(type, wake, { capture: true, passive: true });
}

export const sound = {
  get on() {
    return enabled;
  },
  set(on) {
    enabled = on;
    try {
      localStorage.setItem(KEY, on ? 'on' : 'off');
    } catch {}
    if (on) wake();
  },
};

const ready = () => enabled && context && context.state === 'running' && !document.hidden;

/// A struck note: a quick attack and a long fade, with a woody overtone that dies first.
function pluck(frequency, at = 0, volume = 0.16, length = 0.5) {
  const start = context.currentTime + at;
  [[1, volume, length], [3.98, volume * 0.22, length * 0.25]].forEach(([ratio, level, fade]) => {
    const tone = context.createOscillator();
    const gain = context.createGain();
    tone.type = 'sine';
    tone.frequency.value = frequency * ratio;
    gain.gain.setValueAtTime(0.0001, start);
    gain.gain.exponentialRampToValueAtTime(level, start + 0.006);
    gain.gain.exponentialRampToValueAtTime(0.0001, start + fade);
    tone.connect(gain).connect(out);
    tone.start(start);
    tone.stop(start + fade + 0.05);
  });
}

/// A small glassy bell: inharmonic partials that ring on.
function bell(frequency, at = 0, volume = 0.1, length = 1.4) {
  const start = context.currentTime + at;
  [[1, 1, 1], [2.76, 0.35, 0.5], [5.4, 0.14, 0.28]].forEach(([ratio, level, fade]) => {
    const tone = context.createOscillator();
    const gain = context.createGain();
    tone.type = 'sine';
    tone.frequency.value = frequency * ratio;
    gain.gain.setValueAtTime(0.0001, start);
    gain.gain.exponentialRampToValueAtTime(volume * level, start + 0.004);
    gain.gain.exponentialRampToValueAtTime(0.0001, start + length * fade);
    tone.connect(gain).connect(out);
    tone.start(start);
    tone.stop(start + length * fade + 0.05);
  });
}

let noiseBuffer;
/// Air: filtered noise swept from one pitch to another, for things that move.
function air(from, to, at = 0, length = 0.22, volume = 0.08) {
  if (!noiseBuffer) {
    noiseBuffer = context.createBuffer(1, context.sampleRate, context.sampleRate);
    const data = noiseBuffer.getChannelData(0);
    for (let i = 0; i < data.length; i++) data[i] = Math.random() * 2 - 1;
  }
  const start = context.currentTime + at;
  const source = context.createBufferSource();
  const filter = context.createBiquadFilter();
  const gain = context.createGain();
  source.buffer = noiseBuffer;
  filter.type = 'bandpass';
  filter.Q.value = 1.4;
  filter.frequency.setValueAtTime(from, start);
  filter.frequency.exponentialRampToValueAtTime(to, start + length);
  gain.gain.setValueAtTime(0.0001, start);
  gain.gain.exponentialRampToValueAtTime(volume, start + length * 0.35);
  gain.gain.exponentialRampToValueAtTime(0.0001, start + length);
  source.connect(filter).connect(gain).connect(out);
  source.start(start);
  source.stop(start + length + 0.05);
}

// The notes matches climb through: a major pentatonic, so any two sound good together.
const SCALE = [523.3, 587.3, 659.3, 784, 880, 1046.5, 1174.7, 1318.5, 1568];

const cues = {
  // A card turned over: a snap of air and a little knock.
  flip() {
    air(2600, 4200, 0, 0.07, 0.11);
    pluck(1480, 0, 0.035, 0.08);
  },
  // A pair: two notes up, higher with every pair found this round.
  match(found = 1) {
    const step = Math.min(found - 1, SCALE.length - 3);
    pluck(SCALE[step], 0, 0.14, 0.45);
    pluck(SCALE[step + 2], 0.085, 0.14, 0.6);
    bell(SCALE[step + 2] * 2, 0.16, 0.035, 0.9);
  },
  // Not a pair: a soft, falling bonk.
  miss() {
    const start = context.currentTime;
    [[330, 247, 0], [262, 196, 0.11]].forEach(([from, to, at]) => {
      const tone = context.createOscillator();
      const gain = context.createGain();
      tone.type = 'triangle';
      tone.frequency.setValueAtTime(from, start + at);
      tone.frequency.exponentialRampToValueAtTime(to, start + at + 0.16);
      gain.gain.setValueAtTime(0.0001, start + at);
      gain.gain.exponentialRampToValueAtTime(0.12, start + at + 0.01);
      gain.gain.exponentialRampToValueAtTime(0.0001, start + at + 0.22);
      tone.connect(gain).connect(out);
      tone.start(start + at);
      tone.stop(start + at + 0.25);
    });
  },
  // The cards dealt in, one after another, in time with their animation.
  deal(count = 12) {
    for (let n = 0; n < count; n++) {
      air(1800 + (n % 3) * 500, 3800, n * 0.035, 0.06, 0.05);
    }
  },
  // The round won: a run up, then a bell per star as each one pops in.
  win(stars = 3, record = false) {
    [523.3, 659.3, 784, 1046.5].forEach((note, n) => pluck(note, n * 0.08, 0.13, 0.55));
    bell(2093, 0.34, 0.05, 1.4);
    for (let n = 0; n < stars; n++) bell([1318.5, 1568, 2093][n], 0.36 + n * 0.14, 0.08, 1.2);
    if (record) [2637, 3136, 3520, 4186].forEach((note, n) => bell(note, 0.85 + n * 0.06, 0.03, 0.9));
  },
  restart() {
    air(3200, 600, 0, 0.22, 0.06);
  },
  toggle() {
    pluck(1174.7, 0, 0.09, 0.25);
  },
};

export function play(name, ...args) {
  if (!ready()) return;
  try {
    cues[name](...args);
  } catch {}
}
