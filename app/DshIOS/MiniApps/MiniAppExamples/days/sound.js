// Sounds made on the spot with Web Audio: no files, so they work offline and load instantly.
// They mix with whatever else is playing and follow the ring/silent switch, like a game's sounds.

const KEY = 'days.sound';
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

/// A dry click, like a flip clock's leaf falling.
function click(frequency, volume) {
  const start = context.currentTime;
  const tone = context.createOscillator();
  const gain = context.createGain();
  tone.type = 'triangle';
  tone.frequency.setValueAtTime(frequency, start);
  tone.frequency.exponentialRampToValueAtTime(frequency * 0.6, start + 0.03);
  gain.gain.setValueAtTime(volume, start);
  gain.gain.exponentialRampToValueAtTime(0.0001, start + 0.035);
  tone.connect(gain).connect(out);
  tone.start(start);
  tone.stop(start + 0.05);
}

const cues = {
  // The number running up: a click each time it turns, higher as it nears the day.
  tick(progress = 0) {
    click(1300 + progress * 1100, 0.07);
  },
  // It has arrived: two soft bells.
  land() {
    bell(1318.5, 0, 0.07);
    bell(1975.5, 0.07, 0.05);
  },
  // Today is the day: a bright run up.
  today() {
    [1046.5, 1318.5, 1568, 2093].forEach((note, n) => pluck(note, n * 0.075, 0.12, 0.6));
    bell(2637, 0.32, 0.06, 1.8);
  },
  // A row comes to the front.
  swap() {
    air(500, 2600, 0, 0.24, 0.06);
    pluck(880, 0.1, 0.08, 0.3);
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
  // The first tap on delete: a question.
  arm() {
    pluck(440, 0, 0.1, 0.25);
  },
  // Gone: falling, like a page torn off.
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
