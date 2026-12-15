// Sounds made on the spot with Web Audio: no files, so they work offline and load instantly.
// They mix with whatever else is playing and follow the ring/silent switch, like a game's sounds.

const KEY = 'habits.sound';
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

// A major pentatonic: each habit finished today climbs one note, so a day plays a little tune.
const SCALE = [523.3, 587.3, 659.3, 784, 880, 1046.5, 1174.7, 1318.5, 1568, 1760, 2093];

const cues = {
  // One more glass of water: a soft tap, higher as the ring fills.
  step(progress = 0) {
    const note = SCALE[Math.round(progress * 4)];
    pluck(note, 0, 0.1, 0.3);
    air(2400, 3600, 0, 0.05, 0.03);
  },
  // A habit done: a pluck and a bell, one note up the scale for each done today.
  done(count = 1) {
    const step = Math.min(count - 1, SCALE.length - 3);
    pluck(SCALE[step], 0, 0.13, 0.45);
    pluck(SCALE[step + 2], 0.07, 0.12, 0.6);
    bell(SCALE[step + 2] * 2, 0.12, 0.04, 1);
  },
  // All of today's done: a run up and a ring of bells.
  all() {
    [523.3, 659.3, 784, 1046.5, 1318.5].forEach((note, n) => pluck(note, n * 0.07, 0.12, 0.6));
    [2093, 2637, 3136].forEach((note, n) => bell(note, 0.36 + n * 0.09, 0.05, 1.6));
  },
  // A streak worth marking: brighter still.
  milestone() {
    [784, 1046.5, 1318.5, 1568].forEach((note, n) => pluck(note, n * 0.06, 0.12, 0.5));
    [3136, 3520, 4186, 3520, 4186].forEach((note, n) => bell(note, 0.3 + n * 0.055, 0.03, 0.9));
  },
  // Unchecked: the notes back down.
  undo() {
    pluck(784, 0, 0.09, 0.25);
    pluck(523.3, 0.08, 0.09, 0.35);
  },
  // Another day picked in the week.
  pick() {
    pluck(1318.5, 0, 0.05, 0.12);
  },
  // A small choice in the editor: an icon, a colour, a day.
  choose() {
    pluck(1568, 0, 0.05, 0.1);
  },
  open() {
    air(300, 1400, 0, 0.2, 0.05);
    pluck(587.3, 0.05, 0.08, 0.25);
  },
  close() {
    air(1600, 400, 0, 0.2, 0.04);
  },
  save() {
    pluck(1046.5, 0, 0.1, 0.35);
    pluck(1568, 0.08, 0.1, 0.5);
  },
  arm() {
    pluck(440, 0, 0.1, 0.25);
  },
  remove() {
    air(2400, 300, 0, 0.32, 0.08);
    pluck(523.3, 0.04, 0.08, 0.25);
    pluck(392, 0.13, 0.08, 0.4);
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
