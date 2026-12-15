import { useEffect, useMemo, useRef, useState } from 'react';
import './style.css';
import { language, locale, message, t } from './i18n.js';
import { play, sound } from './sound.js';
import { flash } from './flash.js';
import { useSaved } from './saved.js';
import { DISHES, fitting, guessEmoji } from './dishes.js';

/// The phone's side of the app, where Fish Pocket offers it: elsewhere the page picks a dish by itself.
const fp = window.fishpocket;
const can = (method) => !!(fp && fp.canUse && fp.canUse(method));
const buzz = (style) => { if (can('vibrate.short')) fp.vibrate.short(style).catch(() => {}); };

const PREFS = [
  { id: 'spicy', emoji: '🌶️' },
  { id: 'light', emoji: '🥬' },
  { id: 'cheap', emoji: '🪙' },
  { id: 'quick', emoji: '⚡️' },
  { id: 'rice', emoji: '🍚' },
  { id: 'noodles', emoji: '🍜' },
];
const HISTORY_MAX = 30;
const HISTORY_SHOWN = 4;

const sleep = (ms) => new Promise((done) => setTimeout(done, ms));
const sample = (list) => list[Math.floor(Math.random() * list.length)];
const dishName = (dish) => dish.name[language] || dish.name.en;
const plain = (value) => (typeof value === 'string' ? value.trim() : typeof value === 'number' ? String(value) : '');

/// What was saved, made safe to show: the agent may have written it.
/// `settings`: `{"prefs": ["spicy", "rice"]}`, the chips that are on, by id.
function readSettings(saved) {
  const base = saved && typeof saved === 'object' && !Array.isArray(saved) ? saved : {};
  const prefs = Array.isArray(base.prefs) ? PREFS.map((pref) => pref.id).filter((id) => base.prefs.includes(id)) : [];
  return { ...base, prefs };
}

/// `history`: newest first, at most 30 of `{"at": ms, "kind": "place" | "dish", "name": …,
/// "about"?: …, "reason"?: …, "distance"?: …, "emoji"?: …}`, one for each "That's it".
function readHistory(saved) {
  if (!Array.isArray(saved)) return [];
  return saved
    .filter((entry) => entry && typeof entry === 'object' && plain(entry.name) && Number.isFinite(Number(entry.at)))
    .map((entry) => clean({
      at: Number(entry.at),
      kind: entry.kind === 'place' ? 'place' : 'dish',
      name: plain(entry.name),
      about: plain(entry.about),
      reason: plain(entry.reason),
      distance: plain(entry.distance),
      emoji: plain(entry.emoji),
    }))
    .sort((a, b) => b.at - a.at)
    .slice(0, HISTORY_MAX);
}

/// Leaves out the fields that are empty, so the saved file stays short.
function clean(entry) {
  return Object.fromEntries(Object.entries(entry).filter(([, value]) => value !== '' && value != null));
}

/// The agent's answer as a list, however it wrapped it: a code block, words around the array,
/// an object holding the array. Null when there is no list in it.
function parseItems(reply) {
  if (!reply) return null;
  const tries = [];
  for (const match of reply.matchAll(/```(?:json)?\s*([\s\S]*?)```/gi)) tries.push(match[1]);
  const open = reply.indexOf('[');
  const close = reply.lastIndexOf(']');
  if (open >= 0 && close > open) tries.push(reply.slice(open, close + 1));
  const brace = reply.indexOf('{');
  const end = reply.lastIndexOf('}');
  if (brace >= 0 && end > brace) tries.push(reply.slice(brace, end + 1));
  tries.push(reply);
  for (const text of tries) {
    let data;
    try {
      data = JSON.parse(text.trim().replace(/,\s*([\]}])/g, '$1'));
    } catch {
      continue;
    }
    if (data && typeof data === 'object' && !Array.isArray(data)) data = Object.values(data).find(Array.isArray) || [data];
    if (!Array.isArray(data)) continue;
    const items = data.map(toItem).filter(Boolean).slice(0, 5);
    if (items.length) return items.map((item, index) => ({ ...item, emoji: guessEmoji(`${item.name} ${item.about}`, index) }));
  }
  return null;
}

const first = (object, keys) => {
  for (const key of keys) {
    const value = plain(object[key]);
    if (value) return value;
  }
  return '';
};

function toItem(entry) {
  if (typeof entry === 'string') return entry.trim() ? { name: entry.trim(), about: '', reason: '', distance: '' } : null;
  if (!entry || typeof entry !== 'object') return null;
  const name = first(entry, ['name', 'title', 'restaurant', 'place', 'dish', '店名', '菜名']);
  if (!name) return null;
  return {
    name,
    about: first(entry, ['about', 'cuisine', 'signature', 'type', 'category', '菜系', '招牌']),
    reason: first(entry, ['reason', 'why', 'note', '理由']),
    distance: first(entry, ['distance', 'walk', 'time', '距离', '距離']),
  };
}

/// The names written so far, while the answer streams in.
function namesSoFar(text) {
  const names = [];
  for (const match of (text || '').matchAll(/"name"\s*:\s*"((?:[^"\\]|\\.)*)"/g)) {
    try {
      names.push(JSON.parse(`"${match[1]}"`));
    } catch {}
  }
  return names;
}

function within(promise, ms) {
  return Promise.race([promise, sleep(ms).then(() => Promise.reject(Object.assign(new Error('timed out'), { code: 'timeout' })))]);
}

const clock = () => new Intl.DateTimeFormat(locale, { weekday: 'long', hour: '2-digit', minute: '2-digit' }).format(new Date());

function when(at) {
  const day = (date) => new Date(date.getFullYear(), date.getMonth(), date.getDate()).getTime();
  const days = Math.round((day(new Date()) - day(new Date(at))) / 86400000);
  if (days <= 0) return t.today;
  if (days === 1) return t.yesterday;
  if (days < 7) return t.daysAgo(days);
  return new Date(at).toLocaleDateString(locale, { month: 'short', day: 'numeric' });
}

const mapLink = (item, where) =>
  `https://maps.apple.com/?q=${encodeURIComponent(item.name)}${where ? `&sll=${where.latitude},${where.longitude}` : ''}`;

export default function App() {
  const [settings, setSettings] = useSaved('settings', readSettings);
  const [history, setHistory] = useSaved('history', readHistory);
  // idle → locating → asking → result (or text, when the answer was not a list); rolling is the
  // page picking a dish by itself.
  const [phase, setPhase] = useState('idle');
  const [waiting, setWaiting] = useState({ mode: 'place', note: null });
  const [streamed, setStreamed] = useState([]);
  const [slot, setSlot] = useState(null);
  const [batch, setBatch] = useState(null);
  const [picked, setPicked] = useState(null);
  const [wobble, setWobble] = useState(0);
  const [party, setParty] = useState(0);
  // Each tap of the button is a job; an answer that comes back after another tap is dropped.
  const job = useRef(0);
  const busy = phase === 'locating' || phase === 'asking' || phase === 'rolling';
  const busyRef = useRef(busy);
  busyRef.current = busy;

  const prefsText = () => settings.prefs.map((id) => t.prompt.prefs[id]).join(t.listSep);
  // What was picked in the last week, so the agent suggests something else.
  const recentText = () =>
    [...new Set(history.filter((entry) => Date.now() - entry.at < 7 * 86400000).map((entry) => entry.name))].slice(0, 5).join(t.listSep);

  const suggest = async () => {
    if (busyRef.current) return;
    const mine = ++job.current;
    setWobble((count) => count + 1);
    play('shake');
    buzz('medium');
    setPicked(null);
    if (!can('agent.run')) {
      roll(t.noteOffline);
      return;
    }
    setPhase('locating');
    let where = null;
    let note = null;
    if (can('location.getCurrent')) {
      try {
        const found = await within(fp.location.getCurrent({ accuracy: 'precise' }), 60000);
        if (found && Number.isFinite(found.latitude) && Number.isFinite(found.longitude)) where = found;
        else note = t.noteNoPlace;
      } catch (error) {
        console.error(error);
        note = error?.code === 'denied' ? t.noteDenied : t.noteNoPlace;
      }
    } else note = t.noteNoPlace;
    if (mine !== job.current) return;
    const asked = { time: clock(), prefs: prefsText(), recent: recentText() };
    const prompt = where
      ? message(t.prompt.place({ ...asked, lat: where.latitude.toFixed(4), lng: where.longitude.toFixed(4), accuracy: Math.max(10, Math.round(where.accuracy || 0)) }))
      : message(t.prompt.dish(asked));
    ask({ prompt, mode: where ? 'place' : 'dish', where, note, mine });
  };

  const ask = async ({ prompt, mode, where, note, session, mine }) => {
    setWaiting({ mode, note });
    setStreamed([]);
    setPhase('asking');
    let partial = '';
    let heard = 0;
    try {
      const answer = await fp.agent.run(prompt, {
        ...(session ? { session } : await flash()),
        onProgress: (text) => {
          if (mine !== job.current) return;
          partial = text || '';
          const names = namesSoFar(partial);
          if (names.length > heard) {
            heard = names.length;
            play('pop', heard);
            setStreamed(names);
          }
        },
      });
      if (mine !== job.current) return;
      show({ reply: answer?.reply || partial, session: answer?.session || session, mode, where, note });
    } catch (error) {
      if (mine !== job.current) return;
      console.error(error);
      const items = parseItems(partial);
      if (items) show({ reply: partial, session, mode, where, note });
      else roll(t.noteAgentFailed);
    }
  };

  const show = ({ reply, session, mode, where, note }) => {
    const items = parseItems(reply);
    if (!items && !plain(reply)) {
      roll(t.noteAgentFailed);
      return;
    }
    setBatch({ mode, source: 'agent', items, text: items ? '' : plain(reply), session: session || null, where, note });
    setPhase(items ? 'result' : 'text');
    play(items ? 'reveal' : 'pop', 1);
    buzz('light');
  };

  /// The page's own pick: a slot of dishes that slows down and stops on one that fits the chips.
  const roll = async (note = null) => {
    const mine = ++job.current;
    setPicked(null);
    setPhase('rolling');
    const pool = fitting(settings.prefs);
    const recent = new Set(history.slice(0, 5).map((entry) => entry.name));
    const fresh = pool.filter((dish) => !recent.has(dishName(dish)));
    const final = sample(fresh.length ? fresh : pool);
    const steps = 16;
    let shown = null;
    for (let step = 0; step < steps; step++) {
      let next = step === steps - 1 ? final : sample(DISHES);
      while (step < steps - 1 && next === shown) next = sample(DISHES);
      shown = next;
      setSlot({ dish: next, step });
      play('tick', step);
      await sleep(50 + Math.pow(step / steps, 2.4) * 300);
      if (mine !== job.current) return;
    }
    await sleep(220);
    if (mine !== job.current) return;
    setBatch({
      mode: 'dish',
      source: 'local',
      items: [{ name: dishName(final), about: final.tags.map((tag) => t.prefs[tag]).join(' · '), reason: '', distance: '', emoji: final.emoji }],
      text: '',
      session: null,
      where: null,
      note,
    });
    setPhase('result');
    play('reveal');
    buzz('light');
  };

  const more = () => {
    if (busy) return;
    play('shake');
    buzz('light');
    setPicked(null);
    if (batch?.source === 'agent' && batch.session && can('agent.run')) {
      const mine = ++job.current;
      ask({
        prompt: batch.mode === 'place' ? t.prompt.morePlace : t.prompt.moreDish,
        mode: batch.mode,
        where: batch.where,
        note: batch.note,
        session: batch.session,
        mine,
      });
    } else roll(batch?.note ?? null);
  };

  const giveUp = () => {
    play('oops');
    roll(t.noteGaveUp);
  };

  const pick = (index) => {
    const item = batch.items[index];
    if (picked?.index === index) {
      const at = picked.at;
      setHistory((list) => list.filter((entry) => entry.at !== at));
      setPicked(null);
      play('undo');
      return;
    }
    const at = picked?.at ?? Date.now();
    const entry = clean({ at, kind: batch.mode, name: item.name, about: item.about, reason: item.reason, distance: item.distance, emoji: item.emoji });
    setHistory((list) => [entry, ...list.filter((old) => old.at !== at)].slice(0, HISTORY_MAX));
    setPicked({ index, at });
    setParty((count) => count + 1);
    play('pick');
    buzz('heavy');
  };

  const togglePref = (id) => {
    const on = settings.prefs.includes(id);
    setSettings((current) => {
      const next = on ? current.prefs.filter((pref) => pref !== id) : [...current.prefs, id];
      return { ...current, prefs: PREFS.map((pref) => pref.id).filter((pref) => next.includes(pref)) };
    });
    play('chip', !on);
    buzz('light');
  };

  const clearHistory = () => {
    if (!confirm(t.clearSure)) return;
    setHistory([]);
    setPicked(null);
    play('clear');
  };

  return (
    <main className="page">
      <section className={`stage ${phase}`} aria-live="polite">
        {phase === 'idle' && <Hero wobble={wobble} />}
        {(phase === 'locating' || phase === 'asking') && (
          <Waiting locating={phase === 'locating'} mode={waiting.mode} note={waiting.note} names={streamed} onGiveUp={giveUp} />
        )}
        {phase === 'rolling' && <Slot slot={slot} />}
        {phase === 'result' && batch && <Results batch={batch} picked={picked} onPick={pick} />}
        {phase === 'text' && batch && <Said batch={batch} />}
      </section>

      <div className="actions">
        <span aria-hidden="true" />
        {phase === 'result' || phase === 'text' ? (
          <div className="pair">
            <button className="go" onClick={more}>
              <RefreshIcon />
              {t.more}
            </button>
            <button className="go quiet again" onClick={suggest} aria-label={t.again} title={t.again}>
              <DiceIcon />
            </button>
          </div>
        ) : (
          <button className={`go big${busy ? ' busy' : ''}`} onClick={suggest} disabled={busy}>
            <DiceIcon />
            {t.suggest}
          </button>
        )}
        <SoundSwitch />
      </div>

      <section className="prefs">
        <h2>{t.prefsTitle}</h2>
        <div className="chips">
          {PREFS.map((pref) => {
            const on = settings.prefs.includes(pref.id);
            return (
              <button key={pref.id} className={`chip${on ? ' on' : ''}`} aria-pressed={on} onClick={() => togglePref(pref.id)}>
                <span aria-hidden="true">{pref.emoji}</span>
                {t.prefs[pref.id]}
              </button>
            );
          })}
        </div>
      </section>

      <History history={history} onClear={clearHistory} />

      {party > 0 && <Party key={party} />}
    </main>
  );
}

/// The bowl and the question, before the first pick.
function Hero({ wobble }) {
  return (
    <div className="hero">
      <div className={`bowl-wrap${wobble ? ' wobble' : ''}`} key={wobble}>
        <Bowl />
      </div>
      <h1>{t.question}</h1>
      <p className="hint">{t.hint}</p>
    </div>
  );
}

/// A bowl of noodles with chopsticks, steaming. `cooking` makes the steam rise faster.
function Bowl({ cooking }) {
  return (
    <svg className={`bowl${cooking ? ' cooking' : ''}`} viewBox="0 0 200 180" aria-hidden="true">
      <defs>
        <linearGradient id="bowl-body" x1="0" y1="0" x2="0" y2="1">
          <stop offset="0" style={{ stopColor: 'var(--amber)' }} />
          <stop offset="1" style={{ stopColor: 'var(--amber-deep)' }} />
        </linearGradient>
      </defs>
      <g className="steam" fill="none" strokeLinecap="round" strokeWidth="6">
        <path d="M68 58c-9-9 9-15 0-26s9-16 0-24" />
        <path d="M100 52c-9-9 9-15 0-26s9-16 0-24" />
        <path d="M132 58c-9-9 9-15 0-26s9-16 0-24" />
      </g>
      <g className="sticks" strokeLinecap="round" strokeWidth="7">
        <path d="M156 6L116 86" />
        <path d="M176 14L128 88" />
      </g>
      <ellipse className="broth" cx="100" cy="90" rx="80" ry="17" />
      <g className="noodles" fill="none" strokeLinecap="round" strokeWidth="5">
        <path d="M44 92c10-10 20 6 30-4s20 6 30-4 20 6 30-4 18 6 26-2" />
        <path d="M54 82c10-8 18 4 28-3s18 5 28-2 18 5 28-2" />
      </g>
      <circle className="egg" cx="72" cy="86" r="10" />
      <circle className="yolk" cx="72" cy="86" r="5" />
      <g className="greens">
        <circle cx="120" cy="84" r="3.4" />
        <circle cx="132" cy="90" r="3" />
        <circle cx="110" cy="93" r="2.6" />
      </g>
      <path className="body" d="M18 90 A82 76 0 0 0 182 90 Z" fill="url(#bowl-body)" />
      <path className="band" d="M34 120 Q100 146 166 120" fill="none" strokeWidth="5" strokeLinecap="round" />
      <path className="foot" d="M70 160 H130 L124 172 H76 Z" />
    </svg>
  );
}

/// Finding the place, then the agent thinking: a steaming bowl, a line that changes, and the
/// names as they are written.
function Waiting({ locating, mode, note, names, onGiveUp }) {
  const lines = mode === 'place' ? t.waitingPlace : t.waitingDish;
  const [line, setLine] = useState(() => Math.floor(Math.random() * lines.length));
  useEffect(() => {
    if (locating) return undefined;
    const timer = setInterval(() => setLine((n) => (n + 1) % lines.length), 2200);
    return () => clearInterval(timer);
  }, [locating, lines]);
  return (
    <div className="waiting">
      <div className="bowl-wrap simmer">
        <Bowl cooking />
      </div>
      <p className="status" key={locating ? 'locating' : line}>{locating ? t.locating : lines[line]}</p>
      {note && <p className="note">{note}</p>}
      <ul className="heard">
        {names.map((name, n) => (
          <li key={`${n}-${name}`} style={{ '--order': n }}>{name}</li>
        ))}
      </ul>
      {!locating && (
        <button className="give-up" onClick={onGiveUp}>{t.giveUp}</button>
      )}
    </div>
  );
}

/// The page's own pick going round.
function Slot({ slot }) {
  if (!slot) return null;
  return (
    <div className="slot" aria-label={dishName(slot.dish)}>
      <div className="slot-window">
        <div className="slot-item" key={slot.step}>
          <span className="slot-emoji" aria-hidden="true">{slot.dish.emoji}</span>
          <span className="slot-name">{dishName(slot.dish)}</span>
        </div>
      </div>
    </div>
  );
}

function Results({ batch, picked, onPick }) {
  const solo = batch.source === 'local';
  const title = solo ? t.luckyTitle : batch.mode === 'place' ? t.placesTitle : t.dishesTitle;
  return (
    <div className={`results${solo ? ' solo' : ''}`}>
      <h2>{title}</h2>
      {batch.note && <p className="note">{batch.note}</p>}
      <div className="cards">
        {batch.items.map((item, index) => {
          const chosen = picked?.index === index;
          return (
            <article
              key={`${index}-${item.name}`}
              className={`card${chosen ? ' chosen' : ''}${picked && !chosen ? ' dim' : ''}`}
              style={{ '--order': index }}
            >
              <span className="card-emoji" aria-hidden="true">{item.emoji}</span>
              <div className="card-body">
                <h3>{item.name}</h3>
                {item.about && <p className="about">{item.about}</p>}
                {item.reason && <p className="reason">{item.reason}</p>}
                {solo && <p className="about">{t.fromMenu}</p>}
                <div className="card-foot">
                  <div className="meta">
                    {item.distance && <span className="walk">🚶 {item.distance}</span>}
                    {batch.mode === 'place' && batch.source === 'agent' && (
                      <a className="map" href={mapLink(item, batch.where)}>{t.map}</a>
                    )}
                  </div>
                  <button
                    className={`choose${chosen ? ' on' : ''}`}
                    aria-pressed={chosen}
                    aria-label={chosen ? t.unpick(item.name) : `${t.pickIt}: ${item.name}`}
                    onClick={() => onPick(index)}
                  >
                    {chosen ? t.picked : t.pickIt}
                  </button>
                </div>
              </div>
            </article>
          );
        })}
      </div>
    </div>
  );
}

/// An answer that was not the list it was asked for: shown as it came.
function Said({ batch }) {
  return (
    <div className="results">
      <h2>{t.rawTitle}</h2>
      {batch.note && <p className="note">{batch.note}</p>}
      <div className="said">{batch.text}</div>
    </div>
  );
}

function History({ history, onClear }) {
  const [all, setAll] = useState(false);
  if (!history.length) return null;
  const shown = all ? history : history.slice(0, HISTORY_SHOWN);
  return (
    <section className="history">
      <header>
        <h2>{t.history}</h2>
        <button className="text-button" onClick={onClear}>{t.clear}</button>
      </header>
      <ul>
        {shown.map((entry) => (
          <li key={entry.at}>
            <span className="history-emoji" aria-hidden="true">{entry.emoji || guessEmoji(`${entry.name} ${entry.about || ''}`)}</span>
            <span className="history-text">
              <b>{entry.name}</b>
              {entry.about && <small>{entry.about}</small>}
            </span>
            <time dateTime={new Date(entry.at).toISOString()}>{when(entry.at)}</time>
          </li>
        ))}
      </ul>
      {history.length > HISTORY_SHOWN && (
        <button className="text-button more-history" onClick={() => setAll(!all)}>
          {all ? t.showLess : t.showAll(history.length)}
        </button>
      )}
    </section>
  );
}

/// "That's it": food rains down for a moment.
function Party() {
  const [on, setOn] = useState(true);
  useEffect(() => {
    const timer = setTimeout(() => setOn(false), 2600);
    return () => clearTimeout(timer);
  }, []);
  const drops = useMemo(() => {
    const foods = ['🍜', '🍚', '🥟', '🍣', '🍗', '🌶️', '🍤', '🥢', '🍙', '🍲'];
    return Array.from({ length: 18 }, (_, n) => ({
      face: foods[n % foods.length],
      left: 4 + ((n * 37) % 92),
      delay: (n % 9) * 0.1,
      length: 1.6 + ((n * 7) % 10) / 10,
      size: 24 + ((n * 13) % 20),
    }));
  }, []);
  if (!on || matchMedia('(prefers-reduced-motion: reduce)').matches) return null;
  return (
    <div className="party" aria-hidden="true">
      {drops.map((drop, n) => (
        <span key={n} style={{ left: `${drop.left}%`, fontSize: drop.size, animationDelay: `${drop.delay}s`, animationDuration: `${drop.length}s` }}>{drop.face}</span>
      ))}
    </div>
  );
}

/// Sound on or off, beside the big button.
function SoundSwitch() {
  const [on, setOn] = useState(sound.on);
  const flip = () => {
    sound.set(!on);
    setOn(!on);
    play('toggle');
  };
  return (
    <button className="sound" onClick={flip} aria-label={on ? t.soundOff : t.soundOn} aria-pressed={on}>
      <svg viewBox="0 0 24 24" aria-hidden="true">
        <path d="M4 9.5h3.2L12 5.5v13l-4.8-4H4z" fill="currentColor" stroke="currentColor" strokeWidth="1.6" strokeLinejoin="round" />
        {on ? (
          <path d="M15.5 9a4.2 4.2 0 0 1 0 6M18.2 6.6a7.6 7.6 0 0 1 0 10.8" fill="none" stroke="currentColor" strokeWidth="1.9" strokeLinecap="round" />
        ) : (
          <path d="M16 9.5l5 5M21 9.5l-5 5" fill="none" stroke="currentColor" strokeWidth="1.9" strokeLinecap="round" />
        )}
      </svg>
    </button>
  );
}

/// A die, tilted: let something pick for you.
function DiceIcon() {
  return (
    <svg viewBox="0 0 24 24" aria-hidden="true">
      <rect x="4" y="4" width="16" height="16" rx="4" transform="rotate(-10 12 12)" fill="none" stroke="currentColor" strokeWidth="2" strokeLinejoin="round" />
      <g fill="currentColor" transform="rotate(-10 12 12)">
        <circle cx="8.6" cy="8.6" r="1.5" />
        <circle cx="12" cy="12" r="1.5" />
        <circle cx="15.4" cy="15.4" r="1.5" />
      </g>
    </svg>
  );
}

function RefreshIcon() {
  return (
    <svg viewBox="0 0 24 24" aria-hidden="true">
      <path d="M4 12a8 8 0 1 0 2.4-5.7M4 4v4.5h4.5" stroke="currentColor" strokeWidth="2.4" strokeLinecap="round" strokeLinejoin="round" fill="none" />
    </svg>
  );
}
