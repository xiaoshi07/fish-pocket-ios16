// Sounds made on the spot with Web Audio: no files, so they work offline and load instantly.
// They mix with whatever else is playing and follow the ring/silent switch, like a game's sounds.

const KEY = 'what-to-eat.sound';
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
function pluck(frequency, at = 0, volume = 0.14, length = 0.45) {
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
function bell(frequency, at = 0, volume = 0.08, length = 1.3) {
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
/// Filtered noise: a grain of rice in a bowl (short and high), or air moving (swept).
function noise(from, to, at = 0, length = 0.06, volume = 0.08, q = 2) {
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
  filter.Q.value = q;
  filter.frequency.setValueAtTime(from, start);
  filter.frequency.exponentialRampToValueAtTime(to, start + length);
  gain.gain.setValueAtTime(0.0001, start);
  gain.gain.exponentialRampToValueAtTime(volume, start + Math.min(0.006, length * 0.2));
  gain.gain.exponentialRampToValueAtTime(0.0001, start + length);
  source.connect(filter).connect(gain).connect(out);
  source.start(start, Math.random() * 0.5);
  source.stop(start + length + 0.05);
}

/// A hollow knock, like chopsticks on a bowl's rim.
function knock(frequency, at = 0, volume = 0.12) {
  const start = context.currentTime + at;
  const tone = context.createOscillator();
  const gain = context.createGain();
  tone.type = 'triangle';
  tone.frequency.setValueAtTime(frequency * 1.6, start);
  tone.frequency.exponentialRampToValueAtTime(frequency, start + 0.03);
  gain.gain.setValueAtTime(0.0001, start);
  gain.gain.exponentialRampToValueAtTime(volume, start + 0.003);
  gain.gain.exponentialRampToValueAtTime(0.0001, start + 0.12);
  tone.connect(gain).connect(out);
  tone.start(start);
  tone.stop(start + 0.16);
}

// A major pentatonic, for reveals that climb.
const SCALE = [523.3, 587.3, 659.3, 784, 880, 1046.5, 1174.7, 1318.5, 1568, 1760, 2093];

const cues = {
  // The bowl shaken: three handfuls of rice rattling, then the chopsticks knock twice.
  shake() {
    for (let hit = 0; hit < 3; hit++) {
      const at = hit * 0.11;
      for (let grain = 0; grain < 7; grain++) {
        noise(3000 + Math.random() * 3500, 2500 + Math.random() * 2000, at + Math.random() * 0.07, 0.035, 0.05, 6);
      }
    }
    knock(880, 0.36);
    knock(1174.7, 0.46);
  },
  // One dish going past in the slot: a click that rises as it slows down.
  tick(step = 0) {
    knock(660 + step * 40, 0, 0.07);
  },
  // A name arrived while the agent writes.
  pop(count = 1) {
    pluck(SCALE[Math.min(count + 3, SCALE.length - 1)], 0, 0.08, 0.25);
  },
  // Still thinking: a soft blip, now and then.
  think() {
    pluck(SCALE[Math.floor(Math.random() * 4)], 0, 0.035, 0.2);
  },
  // The answer is in: a run up and a bell.
  reveal() {
    [523.3, 659.3, 784, 1046.5].forEach((note, n) => pluck(note, n * 0.06, 0.11, 0.5));
    bell(2093, 0.26, 0.05, 1.4);
  },
  // That's the one: a fanfare of plucks and a ring of bells.
  pick() {
    [784, 1046.5, 1318.5, 1568].forEach((note, n) => pluck(note, n * 0.06, 0.12, 0.5));
    [3136, 2637, 3520, 4186].forEach((note, n) => bell(note, 0.28 + n * 0.07, 0.03, 1));
  },
  // Not that one after all.
  undo() {
    pluck(784, 0, 0.08, 0.25);
    pluck(523.3, 0.08, 0.08, 0.35);
  },
  // A preference chip on (up) or off (down).
  chip(on) {
    pluck(on ? 1318.5 : 880, 0, 0.07, 0.18);
  },
  // Something did not work: two notes falling.
  oops() {
    pluck(659.3, 0, 0.09, 0.25);
    pluck(493.9, 0.1, 0.09, 0.4);
  },
  toggle() {
    pluck(1174.7, 0, 0.09, 0.25);
  },
  clear() {
    noise(2400, 300, 0, 0.32, 0.07, 1.4);
  },
};

export function play(name, ...args) {
  if (!ready()) return;
  try {
    cues[name](...args);
  } catch {}
}
