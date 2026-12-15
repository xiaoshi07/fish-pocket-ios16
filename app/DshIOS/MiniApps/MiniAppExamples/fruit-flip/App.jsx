import { useEffect, useMemo, useRef, useState } from 'react';
import './style.css';
import { t } from './i18n.js';
import { play, sound } from './sound.js';
import { useSaved } from './saved.js';

const FRUIT = ['🍎', '🍊', '🍋', '🍉', '🍇', '🍓', '🍑', '🍍', '🥝', '🍌', '🍒', '🫐'];
const PAIRS = 6;
const BEST_KEY = 'fruit-flip.best';

/// The phone's side of the app, where Fish Pocket offers it: nothing happens elsewhere.
const fp = window.fishpocket;
const can = (method) => !!(fp && fp.canUse && fp.canUse(method));
const tap = (style) => { if (can('vibrate.short')) fp.vibrate.short(style).catch(() => {}); };

function deal() {
  const fruit = [...FRUIT].sort(() => Math.random() - 0.5).slice(0, PAIRS);
  const cards = [...fruit, ...fruit].map((face, index) => ({ id: index, face, matched: false }));
  for (let i = cards.length - 1; i > 0; i--) {
    const j = Math.floor(Math.random() * (i + 1));
    [cards[i], cards[j]] = [cards[j], cards[i]];
  }
  return cards;
}

/// The fewest moves so far. An earlier version kept one per level: its first level was this board.
function readBest(saved) {
  if (typeof saved === 'number') return saved;
  const moves = saved && typeof saved === 'object' ? saved[0]?.moves : null;
  return typeof moves === 'number' ? moves : null;
}

/// Three stars for close to perfect play, fewer as moves pile up.
const stars = (moves) => (moves <= PAIRS * 1.5 ? 3 : moves <= PAIRS * 2.4 ? 2 : 1);

export default function App() {
  // A new round is a new deck: the cards are dealt in again.
  const [round, setRound] = useState(0);
  const [cards, setCards] = useState(deal);
  const [open, setShown] = useState([]);
  // Two quick taps land before a render: the second must see the first.
  const openRef = useRef([]);
  const setOpen = (next) => {
    openRef.current = next;
    setShown(next);
  };
  const [miss, setMiss] = useState([]);
  const [moves, setMoves] = useState(0);
  const [best, setBest] = useSaved(BEST_KEY, readBest);
  const [result, setResult] = useState(null);
  const busy = useRef(false);
  const timers = useRef([]);
  const later = (run, delay) => timers.current.push(setTimeout(run, delay));

  useEffect(() => () => timers.current.forEach(clearTimeout), []);

  const start = () => {
    timers.current.forEach(clearTimeout);
    timers.current = [];
    busy.current = false;
    setCards(deal());
    setOpen([]);
    setMiss([]);
    setMoves(0);
    setResult(null);
    setRound((count) => count + 1);
    play('restart');
    play('deal', PAIRS * 2);
  };

  const flip = (index) => {
    const current = openRef.current;
    if (busy.current || current.includes(index) || cards[index].matched) return;
    const next = [...current, index];
    setOpen(next);
    play('flip');
    if (next.length < 2) return;

    const total = moves + 1;
    setMoves(total);
    const [a, b] = next;
    busy.current = true;
    if (cards[a].face === cards[b].face) {
      later(() => {
        const updated = cards.map((card, i) => (i === a || i === b ? { ...card, matched: true } : card));
        setCards(updated);
        setOpen([]);
        busy.current = false;
        play('match', updated.filter((card) => card.matched).length / 2);
        tap('medium');
        if (updated.every((card) => card.matched)) later(() => finish(total), 520);
      }, 380);
    } else {
      later(() => {
        setMiss(next);
        play('miss');
        tap('light');
      }, 420);
      later(() => {
        setMiss([]);
        setOpen([]);
        busy.current = false;
      }, 900);
    }
  };

  const finish = (total) => {
    const record = best == null || total < best;
    if (record) {
      setBest(total);
    }
    setResult({ moves: total, record });
    play('win', stars(total), record);
    tap('heavy');
  };

  const found = cards.filter((card) => card.matched).length / 2;

  return (
    <main className="table">
      <header className="score">
        <div>
          <span>{t.moves}</span>
          <b key={moves} className={moves ? 'tick' : ''}>{moves}</b>
        </div>
        <ol className="found" aria-label={`${found}/${PAIRS}`}>
          {Array.from({ length: PAIRS }, (_, n) => <li key={n} className={n < found ? 'on' : ''} />)}
        </ol>
        <div>
          <span>{t.best}</span>
          <b>{best ?? '–'}</b>
        </div>
      </header>

      <div className="board" key={round}>
        {cards.map((card, index) => {
          const up = card.matched || open.includes(index);
          return (
            <button
              key={card.id}
              className={`card${up ? ' up' : ''}${card.matched ? ' matched' : ''}${miss.includes(index) ? ' miss' : ''}`}
              style={{ '--order': index }}
              onPointerDown={() => flip(index)}
              aria-label={up ? card.face : t.hidden}
            >
              <span className="card-inner">
                <span className="card-back" aria-hidden="true" />
                <span className="card-face" aria-hidden="true">{card.face}</span>
              </span>
            </button>
          );
        })}
      </div>

      <footer className="foot">
        <span aria-hidden="true" />
        {moves === 0 ? (
          <p className="hint">{t.hint}</p>
        ) : (
          <button className="restart" onClick={start}>
            <svg viewBox="0 0 24 24" aria-hidden="true"><path d="M4 12a8 8 0 1 0 2.4-5.7M4 4v4.5h4.5" stroke="currentColor" strokeWidth="2.4" strokeLinecap="round" strokeLinejoin="round" fill="none" /></svg>
            {t.restart}
          </button>
        )}
        <SoundSwitch />
      </footer>

      {result && <Won result={result} fruit={cards.map((card) => card.face)} onAgain={start} />}
    </main>
  );
}

/// Sound on or off, at the end of the line under the cards.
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

/// The round's end: fruit rains down behind a card with the score.
/// The result as a picture to keep: drawn on a canvas, saved to Photos.
function scoreCard(result, fruit) {
  const size = 1080;
  const canvas = document.createElement('canvas');
  canvas.width = size;
  canvas.height = size;
  const g = canvas.getContext('2d');
  const sky = g.createLinearGradient(0, 0, size, size);
  sky.addColorStop(0, '#ffb35c');
  sky.addColorStop(1, '#ff6a4d');
  g.fillStyle = sky;
  g.fillRect(0, 0, size, size);
  // Fruit scattered around the edge. An emoji needs a plain fill, or the gradient paints over it.
  g.fillStyle = '#fff';
  g.textAlign = 'center';
  g.textBaseline = 'middle';
  const ring = [[150, 160], [930, 170], [120, 930], [950, 910], [540, 110], [90, 540], [990, 560]];
  ring.forEach(([x, y], n) => {
    g.font = `${n % 2 ? 120 : 150}px system-ui`;
    g.fillText(fruit[n % fruit.length], x, y);
  });
  // The card.
  const round = (x, y, w, h, r) => {
    g.beginPath();
    g.moveTo(x + r, y);
    g.arcTo(x + w, y, x + w, y + h, r);
    g.arcTo(x + w, y + h, x, y + h, r);
    g.arcTo(x, y + h, x, y, r);
    g.arcTo(x, y, x + w, y, r);
    g.closePath();
  };
  g.fillStyle = 'rgba(255, 255, 255, 0.94)';
  round(200, 240, 680, 600, 72);
  g.fill();
  const earned = stars(result.moves);
  [0, 1, 2].forEach((n) => {
    g.font = `${n === 1 ? 140 : 110}px system-ui`;
    g.globalAlpha = n < earned ? 1 : 0.18;
    g.fillText('⭐', 380 + n * 160, n === 1 ? 390 : 410);
  });
  g.globalAlpha = 1;
  g.fillStyle = '#2a1712';
  g.font = '800 72px system-ui';
  g.fillText(t.won, 540, 560);
  g.fillStyle = '#8a6a60';
  g.font = '600 48px system-ui';
  g.fillText(t.inMoves(result.moves), 540, 650);
  if (result.record) {
    g.fillStyle = '#20a36b';
    g.font = '800 40px system-ui';
    g.fillText(t.newBest, 540, 730);
  }
  g.fillStyle = 'rgba(255, 255, 255, 0.92)';
  g.font = '700 40px system-ui';
  g.fillText(`🍉 ${t.title} · ${new Date().toLocaleDateString(navigator.language)}`, 540, 1000);
  return canvas;
}

function SaveCard({ result, fruit }) {
  const [state, setState] = useState('idle');
  if (!can('photos.save')) return null;
  const save = async () => {
    setState('saving');
    play('flip');
    try {
      const done = await fp.photos.save(scoreCard(result, fruit));
      setState(done ? 'saved' : 'idle');
      if (done) tap('light');
    } catch (error) {
      console.error(error);
      setState('failed');
    }
  };
  return (
    <button className="keep" onClick={save} disabled={state === 'saving' || state === 'saved'}>
      {state === 'saved' ? t.cardSaved : state === 'failed' ? t.cardFailed : t.saveCard}
    </button>
  );
}

function Won({ result, fruit, onAgain }) {
  const rain = useMemo(
    () => Array.from({ length: 18 }, (_, n) => ({
      face: fruit[n % fruit.length],
      left: 4 + ((n * 37) % 92),
      delay: (n % 9) * 0.12,
      length: 2.2 + ((n * 7) % 10) / 8,
      size: 26 + ((n * 13) % 22),
    })),
    [],
  );
  const earned = stars(result.moves);
  return (
    <div className="won" role="dialog" aria-label={t.won}>
      <div className="rain" aria-hidden="true">
        {rain.map((drop, n) => (
          <span key={n} style={{ left: `${drop.left}%`, fontSize: drop.size, animationDelay: `${drop.delay}s`, animationDuration: `${drop.length}s` }}>{drop.face}</span>
        ))}
      </div>
      <div className="won-card">
        <div className="stars" aria-label={`${earned}/3`}>
          {[1, 2, 3].map((n) => (
            <svg key={n} viewBox="0 0 24 24" className={n <= earned ? 'lit' : ''} style={{ '--order': n }} aria-hidden="true">
              <path d="M12 2.6l2.8 5.9 6.4.8-4.7 4.4 1.2 6.4L12 17l-5.7 3.1 1.2-6.4-4.7-4.4 6.4-.8z" strokeLinejoin="round" />
            </svg>
          ))}
        </div>
        <h2>{t.won}</h2>
        <p className="won-line">{t.inMoves(result.moves)}</p>
        {result.record && <p className="won-best">{t.newBest}</p>}
        <button className="again" onClick={onAgain}>{t.again}</button>
        <SaveCard result={result} fruit={fruit} />
      </div>
    </div>
  );
}
