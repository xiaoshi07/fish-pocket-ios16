import { useEffect, useLayoutEffect, useRef, useState } from 'react';
import './style.css';
import { locale, t } from './i18n.js';
import { flash } from './flash.js';
import { useSaved } from './saved.js';

/// Take a photo, or pick one, and ask the AI about it: what it is, what the text in it says, how
/// many calories, how to solve the problem in it, or anything typed. The answer shows as it is
/// written, the conversation can go on, and every photo asked about stays in the history.
const fp = window.fishpocket;

/// What is kept, under the storage key `shots` (the file `.data/shots.json`), newest first:
///
///   {"version": 1, "shots": [{
///     "id": "m4x1k2-a8f3q",               // made here, never changes
///     "at": 1765090000000,                 // when the photo was asked about, in milliseconds
///     "thumb": "data:image/jpeg;base64,…", // the photo, about 240 px on its long side
///     "session": "…",                      // the AI's conversation, null until it has one
///     "turns": [{
///       "ask": "what",                     // what, translate, calories, homework or custom
///       "question": "这是什么？",           // as shown, in the language it was asked in
///       "answer": "…",                     // null while waiting, or when no answer came back
///       "at": 1765090000000
///     }]
///   }]}
///
/// The first turn is the question asked with the photo, the rest are follow-ups in the same
/// conversation. Fields this version does not know are kept as they are.
const KEY = 'shots';
const LIMIT = 50;
const ASKS = ['what', 'translate', 'calories', 'homework'];
const THUMB = 240;

function read(saved) {
  const shots = [];
  if (saved && Array.isArray(saved.shots)) {
    for (const shot of saved.shots) {
      if (!shot || typeof shot !== 'object' || typeof shot.id !== 'string' || !shot.id) continue;
      const turns = (Array.isArray(shot.turns) ? shot.turns : [])
        .filter((turn) => turn && typeof turn.question === 'string')
        .map((turn) => ({
          ...turn,
          ask: ASKS.includes(turn.ask) ? turn.ask : 'custom',
          answer: typeof turn.answer === 'string' ? turn.answer : null,
          at: Number(turn.at) || 0,
        }));
      shots.push({
        ...shot,
        at: Number(shot.at) || 0,
        thumb: typeof shot.thumb === 'string' && shot.thumb.startsWith('data:image/') ? shot.thumb : null,
        session: typeof shot.session === 'string' && shot.session ? shot.session : null,
        turns,
      });
    }
  }
  return { ...(saved && typeof saved === 'object' && !Array.isArray(saved) ? saved : {}), version: 1, shots: shots.slice(0, LIMIT) };
}

/// The words that go to the AI: the question, then how to answer (short, spoken, no Markdown).
const promptFor = (ask, question) => `${ask === 'custom' ? question : t.prompts[ask]}\n\n${t.style}`;

/// Whether the SDK `version` ("1.1") is at least `major.minor`.
function atLeast(version, major, minor) {
  const [a, b] = String(version || '0').split('.').map(Number);
  return a > major || (a === major && (b || 0) >= minor);
}

const newId = () => `${Date.now().toString(36)}-${Math.random().toString(36).slice(2, 7)}`;
const without = (object, key) => {
  if (!(key in object)) return object;
  const next = { ...object };
  delete next[key];
  return next;
};

/// A photo, ready to show and to keep: a URL for the full picture and a small JPEG for the history.
async function prepare(file) {
  const url = URL.createObjectURL(file);
  try {
    const image = await new Promise((resolve, reject) => {
      const element = new Image();
      element.onload = () => resolve(element);
      element.onerror = reject;
      element.src = url;
    });
    const width = image.naturalWidth;
    const height = image.naturalHeight;
    if (!width || !height) throw new Error('empty');
    const scale = Math.min(1, THUMB / Math.max(width, height));
    const canvas = document.createElement('canvas');
    canvas.width = Math.max(1, Math.round(width * scale));
    canvas.height = Math.max(1, Math.round(height * scale));
    const context = canvas.getContext('2d');
    context.fillStyle = '#fff';
    context.fillRect(0, 0, canvas.width, canvas.height);
    context.drawImage(image, 0, 0, canvas.width, canvas.height);
    return { url, thumb: canvas.toDataURL('image/jpeg', 0.72) };
  } catch (error) {
    URL.revokeObjectURL(url);
    throw error;
  }
}

const clock = new Intl.DateTimeFormat(locale, { hour: 'numeric', minute: '2-digit' });
const day = new Intl.DateTimeFormat(locale, { month: 'short', day: 'numeric' });
const dayInYear = new Intl.DateTimeFormat(locale, { year: 'numeric', month: 'short', day: 'numeric' });
function when(ms) {
  const date = new Date(ms);
  const today = new Date();
  const yesterday = new Date(today.getFullYear(), today.getMonth(), today.getDate() - 1);
  if (date.toDateString() === today.toDateString()) return clock.format(date);
  if (date.toDateString() === yesterday.toDateString()) return `${t.yesterday} ${clock.format(date)}`;
  return (date.getFullYear() === today.getFullYear() ? day : dayInYear).format(date);
}

/// An error from the SDK, in words the user can act on.
const explain = (error) => t.errors[error.code] || t.errors.other(error.message || String(error.code || ''));

export default function App() {
  if (!fp) {
    return (
      <main className="page">
        <p className="notice">{t.outside}</p>
      </main>
    );
  }
  return <CameraApp />;
}

function CameraApp() {
  const [data, setData, ready] = useSaved(KEY, read);
  // Why the AI cannot be asked here, or null when it can.
  const blocked = !atLeast(fp.version, 1, 1) ? t.oldVersion : !fp.canUse('agent.start') || !fp.canUse('agent.reply') ? t.agentBrowser : null;
  // Questions being answered, by shot: `{state: 'looking' | 'answering' | 'failed', text, error}`.
  const [live, setLive] = useState({});
  // The full photos taken while the page is open, by shot: only the thumbnail is kept.
  const photos = useRef(new Map());
  // The sheet: `{draft}` for a photo not asked about yet, `{id}` for one that was.
  const [open, setOpen] = useState(null);
  const [problem, setProblem] = useState(null);

  const shots = data.shots;
  const update = (id, change) => setData((current) => ({ ...current, shots: current.shots.map((shot) => (shot.id === id ? change(shot) : shot)) }));

  const choose = async (file) => {
    if (!file) return;
    try {
      const { url, thumb } = await prepare(file);
      setProblem(null);
      setOpen({ draft: { file, url, thumb } });
    } catch {
      setProblem(t.unreadable);
    }
  };

  const run = async (id, ask, question, { session, images }) => {
    setLive((all) => ({ ...all, [id]: { state: 'looking', text: '' } }));
    update(id, (shot) => ({ ...shot, turns: [...shot.turns, { ask, question, answer: null, at: Date.now() }] }));
    let known = session || null;
    const remember = (next) => {
      if (!next || next === known) return;
      known = next;
      update(id, (shot) => ({ ...shot, session: next }));
    };
    try {
      // Sent first and the conversation kept: a page closed while the AI looks picks the answer
      // up when it opens again (`resume` below).
      const sent = await fp.agent.start(promptFor(ask, question), { ...(session ? { session } : await flash()), images });
      remember(sent.session);
      await answer(id, sent.session);
    } catch (error) {
      console.error(error);
      setLive((all) => (all[id] ? { ...all, [id]: { state: 'failed', error: explain(error) } } : all));
    }
  };

  /// Waits for the answer in `session` and writes it into the shot's last question.
  const answer = async (id, session) => {
    const result = await fp.agent.reply(session, {
      onProgress: (text) => setLive((all) => (all[id] ? { ...all, [id]: { state: text ? 'answering' : 'looking', text } } : all)),
    });
    update(id, (shot) => {
      const turns = shot.turns.slice();
      if (turns.length) turns[turns.length - 1] = { ...turns[turns.length - 1], answer: (result.reply || '').trim() };
      return { ...shot, turns };
    });
    setLive((all) => without(all, id));
  };

  // Questions still waiting when the page was closed (asked within the hour): their answers.
  const resumed = useRef(false);
  useEffect(() => {
    if (!ready || resumed.current || blocked) return;
    resumed.current = true;
    for (const shot of shots) {
      const last = shot.turns.at(-1);
      if (!shot.session || !last || last.answer !== null || Date.now() - last.at > 3600000) continue;
      setLive((all) => ({ ...all, [shot.id]: { state: 'looking', text: '' } }));
      answer(shot.id, shot.session).catch((error) => {
        console.error(error);
        setLive((all) => (all[shot.id] ? { ...all, [shot.id]: { state: 'failed', error: explain(error) } } : all));
      });
    }
  }, [ready]);

  const ask = (draft, kind, question) => {
    const id = newId();
    photos.current.set(id, { file: draft.file, url: draft.url });
    const shot = { id, at: Date.now(), thumb: draft.thumb, session: null, turns: [] };
    setData((current) => ({ ...current, shots: [shot, ...current.shots].slice(0, LIMIT) }));
    // The draft's page turns into the answer's page in place, without sliding again.
    setOpen({ id, instant: true });
    run(id, kind, question, { images: [draft.file] });
  };

  const follow = (shot, text) => run(shot.id, 'custom', text, { session: shot.session });

  /// The last question again: in its conversation when there is one, else with the photo, while
  /// the page still has it.
  const canRetry = (shot) => !!(shot.session || (shot.turns.length === 1 && photos.current.has(shot.id)));
  const retry = (shot) => {
    const last = shot.turns.at(-1);
    if (!last || !canRetry(shot)) return;
    update(shot.id, (current) => ({ ...current, turns: current.turns.slice(0, -1) }));
    if (shot.session) run(shot.id, last.ask, last.question, { session: shot.session });
    else run(shot.id, last.ask, last.question, { images: [photos.current.get(shot.id).file] });
  };

  const remove = (shot) => {
    setData((current) => ({ ...current, shots: current.shots.filter((item) => item.id !== shot.id) }));
    setLive((all) => without(all, shot.id));
    const photo = photos.current.get(shot.id);
    if (photo) URL.revokeObjectURL(photo.url);
    photos.current.delete(shot.id);
  };

  const openChat = async (session) => {
    try {
      await fp.agent.open(session);
    } catch (error) {
      setProblem(explain(error));
    }
  };

  const closeDraft = () => {
    if (open?.draft) URL.revokeObjectURL(open.draft.url);
    setOpen(null);
  };

  if (!ready) return null;
  const current = open?.id ? shots.find((shot) => shot.id === open.id) : null;

  return (
    <main className="page">
      <Finder blocked={blocked} onPhoto={choose} />
      {problem && <p className="problem" role="alert">{problem}</p>}

      <History shots={shots} live={live} onOpen={(shot) => setOpen({ id: shot.id })} />
      {shots.length > 0 && <p className="footnote">{t.disclaimer}</p>}

      {open?.draft && (
        <Sheet key="draft" onClose={closeDraft}>
          {(close) => <Draft draft={open.draft} onAsk={(kind, question) => ask(open.draft, kind, question)} onClose={close} />}
        </Sheet>
      )}
      {current && (
        <Sheet
          key={current.id}
          instant={open.instant}
          onClose={() => setOpen(null)}
          follow={`${current.turns.length}|${live[current.id]?.state}|${live[current.id]?.text?.length || 0}`}
        >
          {(close) => (
            <Shot
              shot={current}
              live={live[current.id]}
              photo={photos.current.get(current.id)?.url}
              blocked={blocked}
              canRetry={canRetry(current)}
              onFollow={(text) => follow(current, text)}
              onRetry={() => retry(current)}
              onChat={() => openChat(current.session)}
              onRemove={() => {
                remove(current);
                close();
              }}
              onClose={close}
            />
          )}
        </Sheet>
      )}
    </main>
  );
}

// MARK: The camera

/// The top of the page, like a viewfinder: the shutter takes a photo, the button beside it picks one.
function Finder({ blocked, onPhoto }) {
  const picked = (event) => {
    const file = event.target.files?.[0];
    event.target.value = '';
    onPhoto(file);
  };
  return (
    <section className="finder">
      <span className="corners" aria-hidden="true" />
      <div className="finder-text">
        <h1>{t.title}</h1>
        <p>{blocked || t.subtitle}</p>
      </div>
      <div className={`finder-controls${blocked ? ' off' : ''}`}>
        {blocked ? (
          <button className="library" disabled>
            <LibraryGlyph />
            <span>{t.pick}</span>
          </button>
        ) : (
          <label className="library">
            <LibraryGlyph />
            <span>{t.pick}</span>
            <input type="file" accept="image/*" hidden onChange={picked} />
          </label>
        )}
        {blocked ? (
          <button className="shutter" disabled aria-label={t.take}>
            <span />
          </button>
        ) : (
          <label className="shutter" aria-label={t.take}>
            <span />
            <input type="file" accept="image/*" capture="environment" hidden onChange={picked} />
          </label>
        )}
        <span className="shutter-label">{t.take}</span>
      </div>
    </section>
  );
}

function LibraryGlyph() {
  return (
    <svg viewBox="0 0 24 24" aria-hidden="true">
      <rect x="3" y="4.5" width="18" height="15" rx="3.5" fill="none" stroke="currentColor" strokeWidth="1.9" />
      <circle cx="9" cy="10" r="1.8" fill="currentColor" />
      <path d="M4 17.5l5-4.6 3.6 3.2 2.8-2.4 4.6 4" fill="none" stroke="currentColor" strokeWidth="1.9" strokeLinejoin="round" />
    </svg>
  );
}

// MARK: The history

function History({ shots, live, onOpen }) {
  if (!shots.length) return <p className="empty">{t.empty}</p>;
  return (
    <section className="history">
      <header>
        <h2>{t.history}</h2>
        <span>{t.count(shots.length)}</span>
      </header>
      <ul>
        {shots.map((shot) => {
          const first = shot.turns[0];
          const state = shot.turns.length === 1 ? live[shot.id]?.state : undefined;
          const busy = state === 'looking' || state === 'answering';
          const answer = first?.answer;
          return (
            <li key={shot.id}>
              <button className="row" onClick={() => onOpen(shot)}>
                {shot.thumb ? <img src={shot.thumb} alt="" /> : <span className="row-blank" />}
                <span className="row-body">
                  <span className="row-top">
                    <strong>{first ? first.question : '…'}</strong>
                    <time>{when(shot.at)}</time>
                  </span>
                  <span className={`row-answer${answer ? '' : ' quiet'}`}>
                    {busy ? (
                      <>
                        <Dots />
                        {live[shot.id].text ? flat(live[shot.id].text) : t.looking}
                      </>
                    ) : state === 'failed' ? (
                      live[shot.id].error
                    ) : (
                      flat(answer || '') || t.lost
                    )}
                  </span>
                </span>
              </button>
            </li>
          );
        })}
      </ul>
    </section>
  );
}

const flat = (text) => plain(text).replace(/^\s*(?:[-*•]|\d+[.)、])\s+/gm, '').replace(/\s+/g, ' ').trim();

// MARK: The sheet

/// A page that slides up over the list (or is there at once, `instant`). `children(close)` draws
/// it; `close` slides it away first. While `follow` changes (an answer coming in, a question
/// added), the page keeps its end in view, unless the user scrolled up to read.
function Sheet({ children, onClose, follow, instant }) {
  const [shown, setShown] = useState(!!instant);
  const scroller = useRef(null);
  useEffect(() => {
    const frame = requestAnimationFrame(() => setShown(true));
    return () => cancelAnimationFrame(frame);
  }, []);
  useLayoutEffect(() => {
    const element = scroller.current;
    if (!element || follow === undefined) return;
    if (element.scrollHeight - element.scrollTop - element.clientHeight < 160) element.scrollTop = element.scrollHeight;
  }, [follow]);
  const close = () => {
    setShown(false);
    setTimeout(onClose, 280);
  };
  return (
    <div className={`sheet-backdrop${shown ? ' shown' : ''}`}>
      <div className="sheet" ref={scroller}>
        {children(close)}
      </div>
    </div>
  );
}

function SheetBar({ onClose, middle }) {
  return (
    <header className="sheet-bar">
      <button className="sheet-close" onClick={onClose} aria-label={t.close}>
        <svg viewBox="0 0 24 24" aria-hidden="true"><path d="M6 9l6 6 6-6" fill="none" stroke="currentColor" strokeWidth="2.4" strokeLinecap="round" strokeLinejoin="round" /></svg>
      </button>
      <span className="sheet-title">{middle}</span>
      <span />
    </header>
  );
}

// MARK: Asking

const GLYPHS = {
  what: <><circle cx="10.5" cy="10.5" r="6" /><path d="M15 15l5 5" /></>,
  translate: <><path d="M4 6h9M8.5 4v2c0 4-2 7-5 8.5M6 10c1.5 2.5 3.5 4 6 4.6" /><path d="M13 20l3.5-8 3.5 8M14.2 17.4h4.6" /></>,
  calories: <path d="M12 3c.6 3.4 4.8 5.6 4.8 10.2A4.8 4.8 0 0 1 12 18a4.8 4.8 0 0 1-4.8-4.8c0-2.4 1.4-3.6 2.2-5.4.9 1.4 1 2.6 1 3.6C11.6 9 12.4 6.2 12 3z" />,
  homework: <><path d="M5 19l1-4L16 5a2.1 2.1 0 0 1 3 3L9 18l-4 1z" /><path d="M14 7l3 3" /></>,
};

function Glyph({ ask }) {
  return (
    <svg viewBox="0 0 24 24" aria-hidden="true" fill="none" stroke="currentColor" strokeWidth="1.9" strokeLinecap="round" strokeLinejoin="round">
      {GLYPHS[ask]}
    </svg>
  );
}

/// A photo not asked about yet: what to ask, from the ready-made questions or typed.
function Draft({ draft, onAsk, onClose }) {
  const [text, setText] = useState('');
  const submit = (event) => {
    event.preventDefault();
    const question = text.trim();
    if (question) onAsk('custom', question);
  };
  return (
    <>
      <SheetBar onClose={onClose} />
      <div className="sheet-page">
        <Photo src={draft.url} />
        <h2 className="ask-title">{t.whatToAsk}</h2>
        <div className="asks">
          {ASKS.map((ask) => (
            <button key={ask} className="ask" onClick={() => onAsk(ask, t.questions[ask])}>
              <Glyph ask={ask} />
              <span>{t.asks[ask]}</span>
            </button>
          ))}
        </div>
        <form className="composer" onSubmit={submit}>
          <input value={text} onChange={(event) => setText(event.target.value)} placeholder={t.askPlaceholder} enterKeyHint="send" aria-label={t.askPlaceholder} />
          <SendButton disabled={!text.trim()} />
        </form>
      </div>
    </>
  );
}

function SendButton({ disabled }) {
  return (
    <button className="send" type="submit" disabled={disabled} aria-label={t.send}>
      <svg viewBox="0 0 24 24" aria-hidden="true"><path d="M12 19V5M6 11l6-6 6 6" fill="none" stroke="currentColor" strokeWidth="2.4" strokeLinecap="round" strokeLinejoin="round" /></svg>
    </button>
  );
}

function Photo({ src, small }) {
  return (
    <div className={`photo${small ? ' small' : ''}`}>
      <img src={src} alt={t.photo} />
    </div>
  );
}

// MARK: A photo asked about

function Shot({ shot, live, photo, blocked, canRetry, onFollow, onRetry, onChat, onRemove, onClose }) {
  const [text, setText] = useState('');
  const [sure, setSure] = useState(false);
  const input = useRef(null);
  useEffect(() => {
    if (!sure) return undefined;
    const timer = setTimeout(() => setSure(false), 3000);
    return () => clearTimeout(timer);
  }, [sure]);

  const busy = live?.state === 'looking' || live?.state === 'answering';
  const submit = (event) => {
    event.preventDefault();
    const question = text.trim();
    if (!question || busy) return;
    setText('');
    input.current?.blur();
    onFollow(question);
  };
  const last = shot.turns.length - 1;

  return (
    <>
      <SheetBar onClose={onClose} middle={when(shot.at)} />
      <div className="sheet-page">
        {photo || shot.thumb ? <Photo src={photo || shot.thumb} small={!photo} /> : null}
        <ol className="turns">
          {shot.turns.map((turn, n) => (
            <li key={`${n}-${turn.at}`} className="turn">
              <p className="question">{turn.question}</p>
              <Reply turn={turn} live={n === last ? live : null} session={shot.session} canRetry={n === last && canRetry && !blocked} onRetry={onRetry} />
            </li>
          ))}
        </ol>

        {shot.session && !blocked && (
          <form className={`composer${busy ? ' busy' : ''}`} onSubmit={submit}>
            <input ref={input} value={text} onChange={(event) => setText(event.target.value)} placeholder={t.followPlaceholder} enterKeyHint="send" aria-label={t.followPlaceholder} />
            <SendButton disabled={busy || !text.trim()} />
          </form>
        )}

        <footer className="shot-foot">
          {shot.session && !blocked && (
            <button className="pill" onClick={onChat}>
              <svg viewBox="0 0 24 24" aria-hidden="true"><path d="M5 5.5h14a1.5 1.5 0 0 1 1.5 1.5v8.5A1.5 1.5 0 0 1 19 17h-8l-4.5 3.5V17H5a1.5 1.5 0 0 1-1.5-1.5V7A1.5 1.5 0 0 1 5 5.5z" fill="none" stroke="currentColor" strokeWidth="1.9" strokeLinejoin="round" /></svg>
              {t.openChat}
            </button>
          )}
          <button
            className={`remove${sure ? ' sure' : ''}`}
            onClick={() => {
              if (!sure) return setSure(true);
              onRemove();
            }}
          >
            {sure ? t.removeSure : t.remove}
          </button>
        </footer>
      </div>
    </>
  );
}

/// One answer: coming in, failed, kept, or never arrived.
function Reply({ turn, live, session, canRetry, onRetry }) {
  if (live?.state === 'looking') {
    return (
      <div className="reply waiting">
        <Dots />
        {t.looking}
      </div>
    );
  }
  if (live?.state === 'answering') return <Answer text={live.text} streaming />;
  if (live?.state === 'failed') {
    return (
      <div className="reply failed" role="alert">
        <p>{live.error}</p>
        {canRetry && <button className="pill" onClick={onRetry}>{t.retry}</button>}
      </div>
    );
  }
  if (turn.answer) return <Answer text={turn.answer} />;
  return (
    <div className="reply failed">
      <p>
        {t.lost}
        {session ? ` ${t.lostInChat}` : ''}
      </p>
    </div>
  );
}

function Dots() {
  return (
    <span className="dots" aria-hidden="true">
      <i />
      <i />
      <i />
    </span>
  );
}

// MARK: Showing an answer

/// The answer as plain text: the AI is asked for no Markdown, but a little often comes anyway.
function plain(text) {
  return text
    .replace(/\*\*(.+?)\*\*/g, '$1')
    .replace(/__(.+?)__/g, '$1')
    .replace(/`([^`]+)`/g, '$1')
    .replace(/^#{1,6}\s+/gm, '')
    .replace(/\\\(|\\\)|\\\[|\\\]|\$\$/g, '');
}

/// Paragraphs, and lines that start with "-", "*", "•" or "1." as a list.
function Answer({ text, streaming }) {
  const blocks = plain(text).trim().split(/\n\s*\n/);
  return (
    <div className="reply answer">
      {blocks.map((block, n) => {
        const lines = block.split('\n').filter((line) => line.trim());
        const items = lines.map((line) => line.match(/^\s*(?:[-*•]|(\d+)[.)、])\s+(.*)$/));
        const end = streaming && n === blocks.length - 1 ? <span className="caret" aria-hidden="true" /> : null;
        if (lines.length && items.every(Boolean)) {
          return (
            <ul key={n}>
              {items.map((item, i) => (
                <li key={i} data-number={item[1] ? `${item[1]}.` : undefined}>
                  {item[2]}
                  {i === items.length - 1 && end}
                </li>
              ))}
            </ul>
          );
        }
        return (
          <p key={n}>
            {lines.join('\n')}
            {end}
          </p>
        );
      })}
    </div>
  );
}
