import { useEffect, useMemo, useRef, useState } from 'react';
import './style.css';
import { locale, t, weekStart } from './i18n.js';
import { play, sound } from './sound.js';
import { flash } from './flash.js';
import { useSaved } from './saved.js';

const KEY = 'habits.v1';

/// The phone's side of the app, where Fish Pocket offers it: nothing happens elsewhere.
const fp = window.fishpocket;
const can = (method) => !!(fp && fp.canUse && fp.canUse(method));
const tap = (style) => { if (can('vibrate.short')) fp.vibrate.short(style).catch(() => {}); };
const COLORS = ['#34C759', '#3FA9F5', '#7A5AF8', '#FF9F0A', '#FF6B4A', '#FF4F8B', '#14B8A6', '#A2845E'];
const EMOJI = ['💧', '📖', '🏃', '🌙', '🧘', '🥗', '🚶', '🦷', '💪', '🎹', '✍️', '🍎', '☀️', '🧹', '💊', '📵', '🌱', '🎨', '🧠', '🚴', '🏊', '🙏', '💰', '🐶'];
const PRESETS = [
  { key: 'water', emoji: '💧', color: '#3FA9F5', target: 8 },
  { key: 'read', emoji: '📖', color: '#FF9F0A', target: 1 },
  { key: 'move', emoji: '🏃', color: '#FF6B4A', target: 1, days: [1, 3, 5] },
  { key: 'sleep', emoji: '🌙', color: '#7A5AF8', target: 1 },
  { key: 'breathe', emoji: '🧘', color: '#14B8A6', target: 1 },
  { key: 'veggies', emoji: '🥗', color: '#34C759', target: 2 },
  { key: 'walk', emoji: '🚶', color: '#A2845E', target: 1 },
  { key: 'floss', emoji: '🦷', color: '#FF4F8B', target: 1 },
];
const EVERY_DAY = [0, 1, 2, 3, 4, 5, 6];
const MILESTONES = [3, 7, 14, 21, 30, 50, 100, 200, 365];

const iso = (date) => `${date.getFullYear()}-${String(date.getMonth() + 1).padStart(2, '0')}-${String(date.getDate()).padStart(2, '0')}`;
const parse = (text) => {
  const [y, m, d] = text.split('-').map(Number);
  return new Date(y, m - 1, d);
};
const shift = (key, days) => {
  const date = parse(key);
  date.setDate(date.getDate() + days);
  return iso(date);
};
const todayKey = () => iso(new Date());

const longDate = new Intl.DateTimeFormat(locale, { month: 'long', day: 'numeric', weekday: 'long' });
const shortDay = new Intl.DateTimeFormat(locale, { weekday: 'short' });
const narrowDay = new Intl.DateTimeFormat(locale, { weekday: 'narrow' });
const monthName = new Intl.DateTimeFormat(locale, { month: 'short' });
// 2023-01-01 was a Sunday: weekday n is that date plus n.
const weekdayName = (n, format = shortDay) => format.format(new Date(2023, 0, 1 + n));
const weekOrder = [0, 1, 2, 3, 4, 5, 6].map((n) => (n + weekStart) % 7);

function seed() {
  const created = todayKey();
  return {
    habits: [
      { id: 'water', name: t.preset.water, emoji: '💧', color: '#3FA9F5', target: 8, days: EVERY_DAY, created },
      { id: 'read', name: t.preset.read, emoji: '📖', color: '#FF9F0A', target: 1, days: EVERY_DAY, created },
      { id: 'sleep', name: t.preset.sleep, emoji: '🌙', color: '#7A5AF8', target: 1, days: EVERY_DAY, created },
    ],
    log: {},
  };
}

/// What was saved, made safe to show: the agent may have written it.
function read(saved) {
  try {
    if (saved && Array.isArray(saved.habits)) {
      return {
        habits: saved.habits.filter((habit) => habit && habit.id).map((habit) => ({
          id: String(habit.id),
          name: habit.name || '',
          emoji: habit.emoji || '✅',
          color: habit.color || COLORS[0],
          target: Math.max(1, Math.min(20, Number(habit.target) || 1)),
          days: Array.isArray(habit.days) && habit.days.length ? habit.days : EVERY_DAY,
          created: habit.created || todayKey(),
        })),
        log: saved.log && typeof saved.log === 'object' ? saved.log : {},
      };
    }
  } catch {}
  return seed();
}

const countOn = (log, key, id) => log[key]?.[id] || 0;
const isDue = (habit, key) => habit.days.includes(parse(key).getDay());
const doneOn = (habit, log, key) => countOn(log, key, habit.id) >= habit.target;

/// Days in a row up to today. A day it was not due is skipped, and today not done yet does not
/// break it: there is still time.
function streakOf(habit, log, today) {
  let run = 0;
  for (let key = today; key >= habit.created; key = shift(key, -1)) {
    if (doneOn(habit, log, key)) run++;
    else if (isDue(habit, key) && key !== today) break;
  }
  return run;
}

function bestOf(habit, log, today) {
  let best = 0;
  let run = 0;
  for (let key = habit.created; key <= today; key = shift(key, 1)) {
    if (doneOn(habit, log, key)) best = Math.max(best, ++run);
    else if (isDue(habit, key) && key !== today) run = 0;
  }
  return best;
}

/// How much of a day's habits got done, 0 to 1: what the week strip draws.
function dayShare(data, key) {
  const due = data.habits.filter((habit) => isDue(habit, key) && (habit.created <= key || countOn(data.log, key, habit.id) > 0));
  if (!due.length) return null;
  return due.reduce((sum, habit) => sum + Math.min(1, countOn(data.log, key, habit.id) / habit.target), 0) / due.length;
}

/// The date rolls over at midnight and when the app comes back the next morning.
function useToday() {
  const [today, setToday] = useState(todayKey);
  useEffect(() => {
    const check = () => setToday(todayKey());
    const timer = setInterval(check, 30000);
    document.addEventListener('visibilitychange', check);
    return () => {
      clearInterval(timer);
      document.removeEventListener('visibilitychange', check);
    };
  }, []);
  return today;
}

export default function App() {
  const [data, setData, ready] = useSaved(KEY, read);
  return ready ? <Tracker data={data} setData={setData} /> : null;
}

function Tracker({ data, setData }) {
  const today = useToday();
  const [picked, setPicked] = useState(today);
  const [detail, setDetail] = useState(null);
  const [editing, setEditing] = useState(null);
  const [toast, setToast] = useState(null);
  const [party, setParty] = useState(0);
  const [pops, setPops] = useState({});
  const [reviewing, setReviewing] = useState(false);
  const lastToday = useRef(today);

  // A new day: whoever was looking at today goes on looking at today.
  useEffect(() => {
    if (picked === lastToday.current || picked > today || picked < shift(today, -6)) setPicked(today);
    lastToday.current = today;
  }, [today]);

  useEffect(() => {
    if (!toast) return;
    const timer = setTimeout(() => setToast(null), toast.undo ? 4000 : 2600);
    return () => clearTimeout(timer);
  }, [toast]);

  // Every habit shows on every day of the week, so a day missed before one was added can be filled in.
  const habits = data.habits;
  const due = habits.filter((habit) => isDue(habit, picked));
  const resting = habits.filter((habit) => !isDue(habit, picked));

  const setCount = (key, habit, count) => {
    setData((current) => {
      const day = { ...current.log[key] };
      if (count > 0) day[habit.id] = count;
      else delete day[habit.id];
      const log = { ...current.log };
      if (Object.keys(day).length) log[key] = day;
      else delete log[key];
      // Filling in a day before the habit was added moves its start back.
      const habits = current.habits.map((item) => (item.id === habit.id && key < item.created && count > 0 ? { ...item, created: key } : item));
      return { habits, log };
    });
  };

  const check = (habit) => {
    const key = picked;
    const count = countOn(data.log, key, habit.id);
    if (count >= habit.target) {
      setCount(key, habit, 0);
      play('undo');
      setToast({ text: t.undone(habit.name), undo: () => setCount(key, habit, count) });
      return;
    }
    const next = count + 1;
    setCount(key, habit, next);
    if (next < habit.target) {
      tap('light');
      return play('step', next / habit.target);
    }

    // Done: work out from the log as it will be what that means.
    const log = { ...data.log, [key]: { ...data.log[key], [habit.id]: next } };
    const finished = due.filter((item) => doneOn(item, log, key)).length;
    const streak = key === today ? streakOf({ ...habit, created: key < habit.created ? key : habit.created }, log, today) : 0;
    setPops((current) => ({ ...current, [habit.id]: (current[habit.id] || 0) + 1 }));
    tap(finished === due.length || MILESTONES.includes(streak) ? 'heavy' : 'medium');
    if (finished === due.length && due.some((item) => item.id === habit.id)) {
      play('all');
      setParty((n) => n + 1);
    } else if (MILESTONES.includes(streak)) {
      play('milestone');
    } else {
      play('done', finished);
    }
    if (MILESTONES.includes(streak)) setToast({ text: `🔥 ${t.milestone(streak)}`, tone: habit.color });
  };

  const pick = (key) => {
    if (key === picked) return;
    play('pick');
    setPicked(key);
  };

  const save = (habit) => {
    play('save');
    setData((current) => {
      const exists = current.habits.some((item) => item.id === habit.id);
      return { ...current, habits: exists ? current.habits.map((item) => (item.id === habit.id ? habit : item)) : [...current.habits, habit] };
    });
    setEditing(null);
  };
  const remove = (id) => {
    play('remove');
    setData((current) => {
      const log = {};
      for (const [key, day] of Object.entries(current.log)) {
        const { [id]: _, ...rest } = day;
        if (Object.keys(rest).length) log[key] = rest;
      }
      return { habits: current.habits.filter((item) => item.id !== id), log };
    });
    setEditing(null);
    setDetail(null);
  };

  const shown = data.habits.find((habit) => habit.id === detail);
  const nextColor = COLORS.find((color) => !data.habits.some((habit) => habit.color === color)) || COLORS[data.habits.length % COLORS.length];

  return (
    <main className="page">
      <Summary due={due} log={data.log} picked={picked} today={today} />
      <Week data={data} today={today} picked={picked} onPick={pick} />

      {data.habits.length === 0 ? (
        <div className="empty">
          <span className="empty-ring" aria-hidden="true">✓</span>
          <p>{t.empty}</p>
        </div>
      ) : (
        <>
          <ul className="list">
            {due.map((habit, n) => (
              <Habit key={habit.id} habit={habit} order={n} log={data.log} picked={picked} today={today} pop={pops[habit.id]} onCheck={check} onOpen={setDetail} />
            ))}
          </ul>
          {resting.length > 0 && (
            <section className="resting">
              <h2>{picked === today ? t.restToday : t.restPast}</h2>
              <ul className="list">
                {resting.map((habit, n) => (
                  <Habit key={habit.id} habit={habit} order={due.length + n} log={data.log} picked={picked} today={today} pop={pops[habit.id]} onCheck={check} onOpen={setDetail} />
                ))}
              </ul>
            </section>
          )}
        </>
      )}

      <SoundSwitch />
      {data.habits.length > 0 && can('agent.run') && (
        <button className="review" onClick={() => setReviewing(true)} aria-label={t.review}>
          <svg viewBox="0 0 24 24" aria-hidden="true">
            <path d="M12 3.5l1.9 5.1 5.1 1.9-5.1 1.9L12 17.5l-1.9-5.1L5 10.5l5.1-1.9z" fill="currentColor" />
            <path d="M18.5 15.5l.8 2.2 2.2.8-2.2.8-.8 2.2-.8-2.2-2.2-.8 2.2-.8z" fill="currentColor" />
          </svg>
        </button>
      )}
      <button className="add" onClick={() => setEditing({ color: nextColor })}>
        <svg viewBox="0 0 24 24" aria-hidden="true"><path d="M12 5v14M5 12h14" stroke="currentColor" strokeWidth="2.6" strokeLinecap="round" fill="none" /></svg>
        {t.add}
      </button>

      {toast && (
        <div className="toast" role="status" key={toast.text} style={toast.tone ? { '--tone': toast.tone } : undefined}>
          <span>{toast.text}</span>
          {toast.undo && (
            <button onClick={() => {
              toast.undo();
              setToast(null);
              play('choose');
            }}>{t.undo}</button>
          )}
        </div>
      )}
      {party > 0 && <Confetti key={party} colors={due.map((habit) => habit.color)} />}

      {shown && !editing && (
        <Detail habit={shown} log={data.log} today={today} onEdit={() => setEditing(shown)} onClose={() => setDetail(null)} />
      )}
      {editing && <Editor habit={editing} onSave={save} onRemove={remove} onClose={() => setEditing(null)} />}
      {reviewing && <Review data={data} today={today} onClose={() => setReviewing(false)} />}
    </main>
  );
}

/// The day at a glance: what is left, and a ring with a piece for each habit due.
function Summary({ due, log, picked, today }) {
  const done = due.filter((habit) => doneOn(habit, log, picked)).length;
  const isToday = picked === today;
  const left = due.length - done;
  const heading = !due.length ? (isToday ? t.nothingDue : t.nothingDuePast) : left === 0 ? t.allDone : t.left(left);
  const cheer = !due.length ? '' : left === 0 ? (isToday ? t.cheerDone : t.cheerDonePast) : done === 0 ? t.cheerStart : left === 1 ? t.cheerAlmost : done * 2 >= due.length ? t.cheerHalf : t.cheerGoing;
  const label = isToday ? t.today : picked === shift(today, -1) ? t.yesterday : '';
  return (
    <section className={`summary${due.length && left === 0 ? ' complete' : ''}`}>
      <div className="summary-text">
        <p className="summary-date">
          {label && <b>{label}</b>}
          {longDate.format(parse(picked))}
        </p>
        <h1 key={heading}>{heading}</h1>
        {cheer && <p className="summary-cheer">{cheer}</p>}
      </div>
      <div className="summary-ring" role="img" aria-label={t.ringLabel(done, due.length)}>
        <Ring parts={due.map((habit) => ({ color: habit.color, value: Math.min(1, countOn(log, picked, habit.id) / habit.target) }))} size={104} width={11} />
        <span className="summary-count">
          <b>{done}</b>
          <i>/{due.length}</i>
        </span>
      </div>
    </section>
  );
}

/// A ring cut into pieces, one per part, each filled as far as its value. Round ends, with gaps
/// wide enough that the caps never touch.
function Ring({ parts, size, width }) {
  const radius = (size - width) / 2;
  const cap = ((width / 2) / radius) * (180 / Math.PI);
  const pieces = parts.length || 1;
  const slice = 360 / pieces;
  const gap = pieces > 1 ? Math.min(10, slice * 0.25) : 0;
  const length = pieces > 1 ? Math.max(0.5, slice - gap - cap * 2) : 360;
  return (
    <svg className="ring" viewBox={`0 0 ${size} ${size}`} width={size} height={size} aria-hidden="true">
      <g transform={`rotate(-90 ${size / 2} ${size / 2})`}>
        {(parts.length ? parts : [{ color: 'var(--track)', value: 0 }]).map((part, n) => {
          const start = pieces > 1 ? n * slice + gap / 2 + cap : 0;
          const filled = length * part.value;
          return (
            <g key={n} style={{ '--tone': part.color }}>
              <circle className="ring-track" cx={size / 2} cy={size / 2} r={radius} strokeWidth={width} pathLength="360"
                strokeDasharray={pieces > 1 ? `${length} ${360 - length}` : undefined} strokeDashoffset={-start} />
              {filled > 0 && (
                <circle className="ring-fill" cx={size / 2} cy={size / 2} r={radius} strokeWidth={width} pathLength="360"
                  strokeDasharray={`${filled} ${360 - filled}`} strokeDashoffset={-start} />
              )}
            </g>
          );
        })}
      </g>
    </svg>
  );
}

/// The last seven days, each with how much of it got done. Tap one to fill in a day you missed.
function Week({ data, today, picked, onPick }) {
  const days = Array.from({ length: 7 }, (_, n) => shift(today, n - 6));
  return (
    <nav className="week">
      {days.map((key) => {
        const share = dayShare(data, key);
        const date = parse(key);
        return (
          <button key={key} className={`day${key === picked ? ' picked' : ''}${key === today ? ' is-today' : ''}${share === 1 ? ' full' : ''}`} onClick={() => onPick(key)} aria-pressed={key === picked} aria-label={longDate.format(date)}>
            <span className="day-name">{narrowDay.format(date)}</span>
            <span className="day-dial">
              <Ring parts={[{ color: 'var(--accent)', value: share ?? 0 }]} size={38} width={3.5} />
              <b>{date.getDate()}</b>
            </span>
          </button>
        );
      })}
    </nav>
  );
}

/// One habit: tap the circle to check it off, tap the rest to see how it has gone.
function Habit({ habit, order, log, picked, today, pop, onCheck, onOpen }) {
  const count = countOn(log, picked, habit.id);
  const share = Math.min(1, count / habit.target);
  const done = count >= habit.target;
  const streak = streakOf(habit, log, today);
  const many = habit.target > 1;
  return (
    <li className={`habit${done ? ' done' : ''}`} style={{ '--tone': habit.color, '--share': share, '--order': order }}>
      <button className="habit-main" onClick={() => onOpen(habit.id)}>
        <span className="habit-icon" aria-hidden="true">{habit.emoji}</span>
        <span className="habit-text">
          <b>{habit.name}</b>
          <span>
            {many && <em>{t.times(count, habit.target)}</em>}
            {streak > 0 ? <span className="flame">🔥 {t.streak(streak)}</span> : !many && t.noStreak}
          </span>
        </span>
      </button>
      <button className="check" onClick={() => onCheck(habit)} aria-label={done ? t.checked(habit.name) : t.check(habit.name)}>
        <Ring parts={many && habit.target <= 12 ? Array.from({ length: habit.target }, (_, n) => ({ color: habit.color, value: n < count ? 1 : 0 })) : [{ color: habit.color, value: share }]} size={54} width={many && habit.target <= 12 ? 5 : 4} />
        <span className="check-face" aria-hidden="true">
          {done ? (
            <svg viewBox="0 0 24 24"><path d="M5.5 12.5l4.2 4.2L18.5 7.8" fill="none" stroke="currentColor" strokeWidth="3" strokeLinecap="round" strokeLinejoin="round" /></svg>
          ) : many ? (
            <b>{count}</b>
          ) : null}
        </span>
        {pop > 0 && (
          <span className="burst" key={pop} aria-hidden="true">
            {Array.from({ length: 10 }, (_, n) => <i key={n} style={{ '--angle': `${n * 36}deg`, '--far': `${30 + (n % 3) * 6}px` }} />)}
          </span>
        )}
      </button>
    </li>
  );
}

/// Bits of paper in the day's colours, when everything due is done.
function Confetti({ colors }) {
  const bits = useMemo(() => {
    const palette = colors.length ? colors : COLORS;
    return Array.from({ length: 44 }, (_, n) => ({
      color: palette[n % palette.length],
      left: (n * 23 + 7) % 100,
      delay: (n % 11) * 0.05,
      length: 1.6 + ((n * 7) % 10) / 10,
      drift: ((n * 37) % 120) - 60,
      spin: ((n * 53) % 720) - 360,
      wide: n % 3 === 0,
    }));
  }, []);
  if (matchMedia('(prefers-reduced-motion: reduce)').matches) return null;
  return (
    <div className="confetti" aria-hidden="true">
      {bits.map((bit, n) => (
        <i key={n} className={bit.wide ? 'wide' : ''} style={{ left: `${bit.left}%`, background: bit.color, animationDelay: `${bit.delay}s`, animationDuration: `${bit.length}s`, '--drift': `${bit.drift}px`, '--spin': `${bit.spin}deg` }} />
      ))}
    </div>
  );
}

/// Sound on or off, beside the add button.
/// The last seven days in words, for the agent: each habit, and for each day it was due how far it got.
function weekText(data, today) {
  const days = Array.from({ length: 7 }, (_, n) => shift(today, n - 6));
  return data.habits.map((habit) => {
    const marks = days
      .filter((key) => isDue(habit, key) && key >= habit.created)
      .map((key) => `${shortDay.format(parse(key))} ${countOn(data.log, key, habit.id)}/${habit.target}`);
    return `${habit.emoji} ${habit.name} · ${t.targetUnit(habit.target)}: ${marks.join(', ') || '—'}`;
  }).join('\n');
}

/// 这周怎么样: the agent looks at the week and says a few words. Its answer comes in as it is written.
function Review({ data, today, onClose }) {
  const [text, setText] = useState('');
  const [state, setState] = useState('waiting');
  const [session, setSession] = useState(null);
  useEffect(() => {
    let live = true;
    flash()
      .then((model) => fp.agent.run(t.reviewPrompt(weekText(data, today)), { ...model, onProgress: (partial) => live && setText(partial) }))
      .then((answer) => {
        if (!live) return;
        setText(answer.reply);
        setSession(answer.session);
        setState('done');
      }, (error) => {
        if (!live) return;
        console.error(error);
        setState('failed');
      });
    return () => { live = false; };
  }, []);
  return (
    <Sheet onClose={onClose}>
      {({ close }) => (
        <div className="review-sheet">
          <header className="sheet-bar">
            <button type="button" className="link" onClick={close}>{t.close}</button>
            <span className="sheet-title">{t.review}</span>
            <span />
          </header>
          {state === 'failed' ? (
            <p className="review-text muted">{t.reviewFailed}</p>
          ) : text ? (
            <p className="review-text">{text}</p>
          ) : (
            <p className="review-text muted waiting">{t.reviewWaiting}</p>
          )}
          {session && (
            <button className="review-more" onClick={() => fp.agent.open(session).catch(() => {})}>{t.reviewMore}</button>
          )}
        </div>
      )}
    </Sheet>
  );
}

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

/// A sheet from the bottom that can be pulled down to close. `children` gets `leave`, which slides
/// it away and then runs what comes next.
function Sheet({ onClose, children, tall }) {
  const [shown, setShown] = useState(false);
  const [pull, setPull] = useState(0);
  const grab = useRef(null);
  useEffect(() => {
    play('open');
    const frame = requestAnimationFrame(() => setShown(true));
    return () => cancelAnimationFrame(frame);
  }, []);
  const leave = (then) => {
    setShown(false);
    setTimeout(then, 260);
  };
  const close = () => {
    play('close');
    leave(onClose);
  };
  const down = (e) => {
    grab.current = e.clientY;
    e.currentTarget.setPointerCapture(e.pointerId);
  };
  const move = (e) => {
    if (grab.current != null) setPull(Math.max(0, e.clientY - grab.current));
  };
  const up = () => {
    if (grab.current == null) return;
    grab.current = null;
    if (pull > 90) close();
    setPull(0);
  };
  return (
    <div className={`sheet-backdrop${shown ? ' shown' : ''}`} onClick={close}>
      <div className={`sheet${tall ? ' tall' : ''}${pull ? ' pulled' : ''}`} style={pull ? { transform: `translateY(${pull}px)` } : undefined} onClick={(e) => e.stopPropagation()}>
        <div className="sheet-grab" onPointerDown={down} onPointerMove={move} onPointerUp={up} onPointerCancel={up}>
          <span />
        </div>
        {children({ leave, close })}
      </div>
    </div>
  );
}

const scheduleText = (days) => {
  const set = new Set(days);
  if (set.size === 7) return t.everyday;
  if (set.size === 5 && [1, 2, 3, 4, 5].every((n) => set.has(n))) return t.weekdays;
  if (set.size === 2 && set.has(0) && set.has(6)) return t.weekends;
  return weekOrder.filter((n) => set.has(n)).map((n) => weekdayName(n)).join(t.listSep);
};

/// How a habit has gone: its streaks, and every day of the last eighteen weeks.
function Detail({ habit, log, today, onEdit, onClose }) {
  const streak = streakOf(habit, log, today);
  const best = bestOf(habit, log, today);
  const total = Object.keys(log).filter((key) => doneOn(habit, log, key)).length;
  const rate = useMemo(() => {
    let due = 0;
    let done = 0;
    for (let n = 0; n < 30; n++) {
      const key = shift(today, -n);
      if (key < habit.created) break;
      if (doneOn(habit, log, key)) done++, due++;
      else if (isDue(habit, key) && key !== today) due++;
    }
    return due ? Math.round((done / due) * 100) : null;
  }, [habit, log, today]);

  return (
    <Sheet onClose={onClose}>
      {({ leave, close }) => (
        <div className="detail" style={{ '--tone': habit.color }}>
          <header className="sheet-bar">
            <button type="button" className="link" onClick={close}>{t.close}</button>
            <span />
            <button type="button" className="link strong" onClick={() => leave(onEdit)}>{t.edit}</button>
          </header>
          <div className="detail-head">
            <span className="detail-icon" aria-hidden="true">{habit.emoji}</span>
            <h2>{habit.name}</h2>
            <p>{scheduleText(habit.days)} · {t.targetUnit(habit.target)}</p>
          </div>
          <div className="stats">
            <Stat label={t.current} value={streak} unit={t.unitDays} hot={streak > 0} />
            <Stat label={t.best} value={best} unit={t.unitDays} />
            <Stat label={t.total} value={total} unit={t.unitTimes} />
          </div>
          <Heatmap habit={habit} log={log} today={today} />
          {rate != null && (
            <div className="rate">
              <span className="rate-bar"><i style={{ width: `${rate}%` }} /></span>
              <p>{t.rate(rate)}</p>
            </div>
          )}
        </div>
      )}
    </Sheet>
  );
}

function Stat({ label, value, unit, hot }) {
  return (
    <div className={`stat${hot ? ' hot' : ''}`}>
      <span>{label}</span>
      <b>{value}<i>{unit}</i></b>
    </div>
  );
}

function Heatmap({ habit, log, today }) {
  const weeks = 18;
  const columns = useMemo(() => {
    const now = parse(today);
    const back = (now.getDay() - weekStart + 7) % 7;
    const first = shift(today, -back - (weeks - 1) * 7);
    return Array.from({ length: weeks }, (_, w) => Array.from({ length: 7 }, (_, d) => shift(first, w * 7 + d)));
  }, [today]);
  return (
    <div className="heat">
      <div className="heat-head">
        <span>{t.history}</span>
        <span className="heat-key">
          {t.fewer}
          {[0, 0.34, 0.67, 1].map((value) => <i key={value} style={{ '--share': value }} />)}
          {t.plenty}
        </span>
      </div>
      <div className="heat-grid">
        <div className="heat-days" aria-hidden="true">
          {weekOrder.map((n, row) => <span key={n}>{row % 2 === 0 ? weekdayName(n, narrowDay) : ''}</span>)}
        </div>
        {columns.map((days, w) => {
          const first = parse(days[0]);
          const month = first.getDate() <= 7 ? monthName.format(first) : '';
          return (
            <div className="heat-week" key={days[0]}>
              <span className="heat-month">{month}</span>
              {days.map((key) => {
                const future = key > today;
                const before = key < habit.created;
                const share = Math.min(1, countOn(log, key, habit.id) / habit.target);
                const state = future ? 'future' : before ? 'before' : share > 0 ? 'some' : isDue(habit, key) ? 'missed' : 'off';
                return <i key={key} className={`${state}${key === today ? ' now' : ''}`} style={{ '--share': share }} />;
              })}
            </div>
          );
        })}
      </div>
    </div>
  );
}

/// New or changed: a preview on top, presets for a quick start, then the details.
function Editor({ habit, onSave, onRemove, onClose }) {
  const isNew = !habit.id;
  const [name, setName] = useState(habit.name || '');
  const [emoji, setEmoji] = useState(habit.emoji || '💧');
  const [color, setColor] = useState(habit.color || COLORS[0]);
  const [target, setTarget] = useState(habit.target || 1);
  const [days, setDays] = useState(habit.days || EVERY_DAY);
  const [sure, setSure] = useState(false);

  useEffect(() => {
    if (!sure) return;
    const timer = setTimeout(() => setSure(false), 3000);
    return () => clearTimeout(timer);
  }, [sure]);

  const choose = (set) => (value) => {
    play('choose');
    set(value);
  };
  const usePreset = (preset) => {
    play('choose');
    setName(t.preset[preset.key]);
    setEmoji(preset.emoji);
    setColor(preset.color);
    setTarget(preset.target);
    setDays(preset.days || EVERY_DAY);
  };
  const toggleDay = (n) => {
    play('choose');
    setDays((current) => {
      const next = current.includes(n) ? current.filter((day) => day !== n) : [...current, n].sort();
      return next.length ? next : current;
    });
  };
  const valid = name.trim().length > 0;
  const same = (list) => list.length === days.length && list.every((n) => days.includes(n));

  return (
    <Sheet onClose={onClose} tall>
      {({ leave, close }) => (
        <form
          className="editor"
          onSubmit={(e) => {
            e.preventDefault();
            if (!valid) return;
            const saved = { id: habit.id || `h${Date.now()}`, name: name.trim(), emoji, color, target, days, created: habit.created || todayKey() };
            leave(() => onSave(saved));
          }}
        >
          <header className="sheet-bar">
            <button type="button" className="link" onClick={close}>{t.cancel}</button>
            <strong>{isNew ? t.newTitle : t.editTitle}</strong>
            <button type="submit" className="link strong" disabled={!valid}>{t.save}</button>
          </header>

          <div className="preview" style={{ '--tone': color }} aria-hidden="true">
            <span className="habit-icon">{emoji}</span>
            <span className="habit-text">
              <b>{name.trim() || t.namePlaceholder}</b>
              <span>{scheduleText(days)} · {t.targetUnit(target)}</span>
            </span>
          </div>

          {isNew && (
            <div className="presets">
              <h3>{t.presets}</h3>
              <div className="chips">
                {PRESETS.map((preset) => (
                  <button type="button" key={preset.key} className="chip" style={{ '--tone': preset.color }} onClick={() => usePreset(preset)}>
                    <span aria-hidden="true">{preset.emoji}</span>
                    {t.preset[preset.key]}
                  </button>
                ))}
              </div>
            </div>
          )}

          <div className="group">
            <label className="field">
              <span>{t.name}</span>
              <input value={name} onChange={(e) => setName(e.target.value)} placeholder={t.namePlaceholder} maxLength={24} enterKeyHint="done" />
            </label>
            <div className="field">
              <span>{t.target}</span>
              <div className="stepper">
                <button type="button" onClick={() => choose(setTarget)(Math.max(1, target - 1))} disabled={target <= 1} aria-label={t.less}>−</button>
                <b>{target}</b>
                <button type="button" onClick={() => choose(setTarget)(Math.min(20, target + 1))} disabled={target >= 20} aria-label={t.more}>+</button>
              </div>
            </div>
          </div>

          <h3>{t.days}</h3>
          <div className="group padded">
            <div className="weekdays">
              {weekOrder.map((n) => (
                <button type="button" key={n} className={days.includes(n) ? 'on' : ''} style={{ '--tone': color }} onClick={() => toggleDay(n)} aria-pressed={days.includes(n)} aria-label={weekdayName(n)}>
                  {weekdayName(n, narrowDay)}
                </button>
              ))}
            </div>
            <div className="quick">
              {[[t.everyday, EVERY_DAY], [t.weekdays, [1, 2, 3, 4, 5]], [t.weekends, [0, 6]]].map(([label, list]) => (
                <button type="button" key={label} className={same(list) ? 'on' : ''} onClick={() => choose(setDays)(list)}>{label}</button>
              ))}
            </div>
          </div>

          <h3>{t.icon}</h3>
          <div className="group padded">
            <div className="emoji">
              {EMOJI.map((item) => (
                <button type="button" key={item} className={item === emoji ? 'on' : ''} style={{ '--tone': color }} onClick={() => choose(setEmoji)(item)} aria-pressed={item === emoji}>{item}</button>
              ))}
            </div>
          </div>

          <h3>{t.color}</h3>
          <div className="group padded">
            <div className="colors">
              {COLORS.map((item) => (
                <button type="button" key={item} className={item === color ? 'on' : ''} style={{ '--tone': item }} onClick={() => choose(setColor)(item)} aria-label={item} aria-pressed={item === color} />
              ))}
            </div>
          </div>

          {!isNew && (
            <button type="button" className={`remove${sure ? ' sure' : ''}`} onClick={() => {
              if (sure) return leave(() => onRemove(habit.id));
              play('arm');
              setSure(true);
            }}>
              {sure ? t.removeSure : t.remove}
            </button>
          )}
        </form>
      )}
    </Sheet>
  );
}
