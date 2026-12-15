import { useEffect, useMemo, useRef, useState } from 'react';
import './style.css';
import { CURRENCIES, currencyName, defaultCurrency, locale, money, t } from './i18n.js';
import {
  CATEGORIES, categoryOf, digitsOf, newId, parseDay, readEntries, readEntry, readSettings, round,
  shiftDay, shiftMonth, toAmount, todayKey,
} from './ledger.js';
import { answerOf, readPending, readReply, receiptBlocker, sendReceipt, thumbnailOf } from './receipt.js';
import { useSaved } from './saved.js';

const monthTitle = new Intl.DateTimeFormat(locale, { year: 'numeric', month: 'long' });
const dayTitle = new Intl.DateTimeFormat(locale, { month: 'long', day: 'numeric', weekday: 'short' });

const listComma = /^(zh|ja)/.test(locale) ? '、' : ', ';

const readSettingsHere = (saved) => readSettings(saved, defaultCurrency);

export default function App() {
  const [entries, setEntries, entriesReady] = useSaved('entries', readEntries);
  const [settings, setSettings, settingsReady] = useSaved('settings', readSettingsHere);
  // A receipt the agent is reading, kept so a page opened again picks the answer up.
  const [pending, setPending, pendingReady] = useSaved('reading', readPending);
  return entriesReady && settingsReady && pendingReady ? (
    <Ledger raw={entries} setRaw={setEntries} settings={settings} setSettings={setSettings} pending={pending} setPending={setPending} />
  ) : null;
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

/// Sums by currency, the default one first: `[[currency, total], …]`.
function totalsOf(list, main) {
  const sums = new Map([[main, 0]]);
  for (const entry of list) sums.set(entry.currency, (sums.get(entry.currency) || 0) + entry.amount);
  return [...sums].filter(([currency, sum], index) => index === 0 || sum !== 0);
}
const othersText = (totals) => totals.slice(1).map(([currency, sum]) => money(sum, currency)).join(' · ');

function vibrate() {
  const fp = window.fishpocket;
  if (fp && fp.canUse('vibrate.short')) window.fishpocket.vibrate.short('light').catch(() => {});
}

function Ledger({ raw, setRaw, settings, setSettings, pending, setPending }) {
  const today = useToday();
  const main = settings.currency;
  const [month, setMonth] = useState(() => today.slice(0, 7));
  const [editing, setEditing] = useState(null);
  const [reading, setReading] = useState(null);
  const [picking, setPicking] = useState(false);
  const [toast, setToast] = useState(null);
  const asking = useRef(null);
  const photoUrl = useRef(null);

  const entries = useMemo(() => raw.map((item, index) => readEntry(item, index, main)).filter(Boolean), [raw, main]);
  const latest = entries.reduce((last, entry) => (entry.date > last ? entry.date : last), today).slice(0, 7);

  const shown = useMemo(
    () =>
      entries
        .filter((entry) => entry.date.startsWith(month))
        .sort((a, b) => (a.date !== b.date ? (a.date < b.date ? 1 : -1) : b.created.localeCompare(a.created) || b.index - a.index)),
    [entries, month],
  );

  useEffect(() => {
    if (!toast) return;
    const timer = setTimeout(() => setToast(null), toast.long ? 5200 : 2400);
    return () => clearTimeout(timer);
  }, [toast]);

  // MARK: Keeping

  const save = (entry, original) => {
    setRaw((current) => {
      if (!original) return [...current, entry];
      const at = current[original.index] === original.raw ? original.index : current.findIndex((item) => item && item.id === original.id);
      if (at < 0) return [...current, entry];
      const next = [...current];
      next[at] = entry;
      return next;
    });
    vibrate();
    setToast({ text: t.saved(money(entry.amount, entry.currency)) });
    if (entry.date.slice(0, 7) !== month) setMonth(entry.date.slice(0, 7));
  };
  const remove = (original) => {
    setRaw((current) => current.filter((item, index) => (current[original.index] === original.raw ? index !== original.index : !(item && item.id === original.id))));
  };

  // MARK: Receipts

  const blocker = receiptBlocker();

  const read = async (photo) => {
    const token = {};
    asking.current = token;
    if (photoUrl.current) URL.revokeObjectURL(photoUrl.current);
    photoUrl.current = URL.createObjectURL(photo);
    const url = photoUrl.current;
    const started = Date.now();
    setReading({ token, photo, url, started, answering: false });
    const mine = () => asking.current === token;
    try {
      const thumb = await thumbnailOf(photo).catch(() => null);
      const { session } = await sendReceipt(photo, { today, currency: main });
      if (!mine()) return;
      setPending({ session, started, thumb });
      setReading((now) => (now && now.token === token ? { ...now, session } : now));
      await follow(token, session, url, photo);
    } catch (error) {
      failedWith(token, error, { photo, url });
    }
  };

  /// Waits for the answer in `session` and opens it to check, or says what went wrong.
  const follow = async (token, session, url, photo) => {
    const mine = () => asking.current === token;
    try {
      const { reply } = await answerOf(session, {
        onProgress: () => mine() && setReading((now) => (now && now.token === token && !now.answering ? { ...now, answering: true } : now)),
      });
      if (!mine()) return;
      // The saved reading stays until the answer is dealt with (kept, dropped or filled in by
      // hand): a page closed before then opens on the same answer again.
      const result = readReply(reply, { today, currency: main });
      if (result.complete) {
        asking.current = null;
        setReading(null);
        setEditing({ mode: 'receipt', draft: result.draft, photo: url, source: 'receipt' });
      } else {
        setReading({
          token, photo, url, session,
          failed: result.notReceipt ? t.notReceipt : t.unreadable,
          reason: result.notReceipt ? result.reason : '',
          draft: result.draft,
          source: result.anything ? 'receipt' : 'manual',
        });
      }
    } catch (error) {
      setPending(null);
      failedWith(token, error, { photo, url, session });
    }
  };
  const failedWith = (token, error, { photo, url, session }) => {
    if (asking.current !== token) return;
    console.error(error);
    const code = error && error.code;
    const failed = code === 'engine-unavailable' ? t.engine : code === 'invalid-argument' ? t.badPhoto : code === 'unavailable' ? t.notHere : t.failed;
    setReading({ token, photo, url, session, failed, draft: null, source: 'manual' });
  };

  // A reading the page was closed during: wait for its answer again (an hour at most).
  useEffect(() => {
    if (!pending || blocker || asking.current) return;
    if (Date.now() - pending.started > 3600000) {
      setPending(null);
      return;
    }
    const token = {};
    asking.current = token;
    setReading({ token, photo: null, url: pending.thumb, session: pending.session, started: pending.started, answering: false });
    follow(token, pending.session, pending.thumb, null);
  }, []);

  const stopReading = () => {
    asking.current = null;
    setReading(null);
    setPending(null);
  };
  const fillIn = () => {
    const { draft, url, source } = reading;
    asking.current = null;
    setReading(null);
    setEditing({ mode: 'receipt', draft: draft || blankDraft(today, main), photo: url, source });
  };
  const pick = (event) => {
    const photo = event.target.files && event.target.files[0];
    event.target.value = '';
    if (photo) read(photo);
  };

  // MARK: The page

  const totals = totalsOf(shown, main);
  const days = [];
  for (const entry of shown) {
    if (days.at(-1)?.date !== entry.date) days.push({ date: entry.date, entries: [] });
    days.at(-1).entries.push(entry);
  }

  return (
    <main className="page">
      <MonthCard
        month={month}
        setMonth={setMonth}
        thisMonth={today.slice(0, 7)}
        latest={latest}
        totals={totals}
        count={shown.length}
        byCategory={shown.filter((entry) => entry.currency === main)}
        main={main}
        onCurrency={() => setPicking(true)}
      />

      {days.length ? (
        days.map((day) => (
          <Day key={day.date} day={day} today={today} main={main} onOpen={(entry) => setEditing({ mode: 'edit', entry, draft: draftOf(entry) })} />
        ))
      ) : (
        <p className="empty">{t.empty}</p>
      )}

      <nav className="dock">
        {blocker ? (
          <>
            <button className="dock-side" onClick={() => setToast({ text: t[blocker], long: true })} aria-label={t.album}>
              <PhotosGlyph />
            </button>
            <button className="dock-main unavailable" onClick={() => setToast({ text: t[blocker], long: true })}>
              <CameraGlyph />
              {t.scan}
            </button>
          </>
        ) : (
          <>
            <label className="dock-side" aria-label={t.album}>
              <PhotosGlyph />
              <input type="file" accept="image/*" hidden onChange={pick} />
            </label>
            <label className="dock-main">
              <CameraGlyph />
              {t.scan}
              <input type="file" accept="image/*" capture="environment" hidden onChange={pick} />
            </label>
          </>
        )}
        <button className="dock-side" onClick={() => setEditing({ mode: 'new', draft: blankDraft(today, main) })} aria-label={t.manual}>
          <PencilGlyph />
        </button>
      </nav>

      {toast && (
        <div className={`toast${toast.long ? ' long' : ''}`} key={toast.text} role="status" onClick={() => setToast(null)}>
          {toast.text}
        </div>
      )}

      {reading && <ReadingSheet reading={reading} onStop={stopReading} onRetry={reading.photo ? () => read(reading.photo) : null} onFillIn={fillIn} />}

      {editing && (
        <Editor
          key={editing.entry?.id || editing.mode}
          editing={editing}
          main={main}
          onSave={(entry) => save(entry, editing.entry)}
          onRemove={() => remove(editing.entry)}
          onClose={() => {
            if (editing.mode === 'receipt') setPending(null);
            setEditing(null);
          }}
        />
      )}

      {picking && (
        <CurrencySheet
          current={main}
          used={entries.map((entry) => entry.currency)}
          onPick={(currency) => setSettings((now) => ({ ...now, currency }))}
          onClose={() => setPicking(false)}
        />
      )}
    </main>
  );
}

const blankDraft = (today, currency) => ({ amount: null, currency, date: today, category: 'other', merchant: '', note: '', items: [] });
const draftOf = (entry) => ({
  amount: entry.amount,
  currency: entry.currency,
  date: entry.date,
  category: entry.category,
  merchant: entry.merchant,
  note: entry.note,
  items: entry.items,
});

// MARK: The month

function MonthCard({ month, setMonth, thisMonth, latest, totals, count, byCategory, main, onCurrency }) {
  const total = totals[0][1];
  const sums = new Map();
  for (const entry of byCategory) sums.set(entry.category, (sums.get(entry.category) || 0) + entry.amount);
  const rows = [...sums].filter(([, sum]) => sum > 0).sort((a, b) => b[1] - a[1]);
  const top = rows.length ? rows[0][1] : 0;
  const positive = rows.reduce((all, [, sum]) => all + sum, 0);
  const others = othersText(totals);
  return (
    <section className="month">
      <header>
        <h1 key={month}>{monthTitle.format(parseDay(`${month}-01`))}</h1>
        {month !== thisMonth && (
          <button className="month-back" onClick={() => setMonth(thisMonth)}>{t.backToThisMonth}</button>
        )}
        <button className="month-step" onClick={() => setMonth(shiftMonth(month, -1))} aria-label={t.prevMonth}>
          <svg viewBox="0 0 24 24" aria-hidden="true"><path d="M15 5l-7 7 7 7" fill="none" stroke="currentColor" strokeWidth="2.4" strokeLinecap="round" strokeLinejoin="round" /></svg>
        </button>
        <button className="month-step" onClick={() => setMonth(shiftMonth(month, 1))} disabled={month >= latest} aria-label={t.nextMonth}>
          <svg viewBox="0 0 24 24" aria-hidden="true"><path d="M9 5l7 7-7 7" fill="none" stroke="currentColor" strokeWidth="2.4" strokeLinecap="round" strokeLinejoin="round" /></svg>
        </button>
      </header>

      <div className="month-total">
        <span>{t.spent}</span>
        <b key={`${month}${total}`}>{money(total, main)}</b>
        <span className="month-meta">
          {t.count(count)}
          <button className="currency-pill" onClick={onCurrency}>
            {main}
            <svg viewBox="0 0 24 24" aria-hidden="true"><path d="M7 10l5 5 5-5" fill="none" stroke="currentColor" strokeWidth="2.6" strokeLinecap="round" strokeLinejoin="round" /></svg>
          </button>
        </span>
        {others && <span className="month-others">{t.also(others)}</span>}
      </div>

      {rows.length > 0 && (
        <>
          <div className="stack" aria-hidden="true">
            {rows.map(([id, sum]) => (
              <i key={id} style={{ flexGrow: sum, background: categoryOf(id).color }} />
            ))}
          </div>
          <h2>{t.byCategory}</h2>
          <ul className="shares">
            {rows.map(([id, sum]) => {
              const category = categoryOf(id);
              return (
                <li key={id} style={{ '--tone': category.color }}>
                  <span className="share-emoji">{category.emoji}</span>
                  <span className="share-body">
                    <span className="share-line">
                      <span className="share-name">{t.categories[id]}</span>
                      <span className="share-sum">{money(sum, main)}</span>
                      <span className="share-percent">{Math.round((sum / positive) * 100)}%</span>
                    </span>
                    <span className="share-bar"><i style={{ width: `${(sum / top) * 100}%` }} /></span>
                  </span>
                </li>
              );
            })}
          </ul>
        </>
      )}
    </section>
  );
}

// MARK: The days

function Day({ day, today, main, onOpen }) {
  const label = day.date === today ? t.today : day.date === shiftDay(today, -1) ? t.yesterday : '';
  const totals = totalsOf(day.entries, main);
  const sum = [totals[0][1] ? money(totals[0][1], main) : '', othersText(totals)].filter(Boolean).join(' · ');
  return (
    <section className="day">
      <h3>
        <span>{label && <b>{label}</b>}{dayTitle.format(parseDay(day.date))}</span>
        <span className="day-sum">{sum}</span>
      </h3>
      <ul>
        {day.entries.map((entry) => (
          <li key={`${entry.id}-${entry.index}`}>
            <Row entry={entry} onOpen={() => onOpen(entry)} />
          </li>
        ))}
      </ul>
    </section>
  );
}

function Row({ entry, onOpen }) {
  const category = categoryOf(entry.category);
  const title = entry.merchant || t.categories[category.id];
  const detail = entry.note || entry.items.slice(0, 3).map((item) => item.name).join(listComma) || (entry.merchant ? t.categories[category.id] : '');
  return (
    <button className="row" onClick={onOpen} style={{ '--tone': category.color }}>
      <span className="row-emoji">{category.emoji}</span>
      <span className="row-body">
        <span className="row-title">{title}</span>
        {(detail || entry.source === 'receipt') && (
          <span className="row-detail">
            {entry.source === 'receipt' && <span className="row-tag"><ReceiptGlyph />{t.fromReceipt}</span>}
            {detail && <span className="row-text">{detail}</span>}
          </span>
        )}
      </span>
      <span className="row-amount">{money(entry.amount, entry.currency)}</span>
    </button>
  );
}

// MARK: Sheets

function Sheet({ onClose, children, tall, className = '' }) {
  const [shown, setShown] = useState(false);
  const [pull, setPull] = useState(0);
  const grab = useRef(null);
  useEffect(() => {
    const frame = requestAnimationFrame(() => setShown(true));
    return () => cancelAnimationFrame(frame);
  }, []);
  const leave = (then) => {
    setShown(false);
    setTimeout(then, 260);
  };
  const close = () => leave(onClose);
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
      <div
        className={`sheet${tall ? ' tall' : ''}${pull ? ' pulled' : ''} ${className}`}
        style={pull ? { transform: `translateY(${pull}px)` } : undefined}
        onClick={(e) => e.stopPropagation()}
      >
        <div className="sheet-grab" onPointerDown={down} onPointerMove={move} onPointerUp={up} onPointerCancel={up}>
          <span />
        </div>
        {children({ leave, close })}
      </div>
    </div>
  );
}

/// Waiting for the agent, with the photo, and what went wrong if it did.
function ReadingSheet({ reading, onStop, onRetry, onFillIn }) {
  const [now, setNow] = useState(Date.now());
  useEffect(() => {
    if (reading.failed) return;
    const timer = setInterval(() => setNow(Date.now()), 1000);
    return () => clearInterval(timer);
  }, [reading.failed]);
  const seconds = Math.max(0, Math.floor((now - (reading.started || now)) / 1000));
  return (
    <Sheet onClose={onStop} className="reading-sheet">
      {({ leave }) => (
        <div className="reading">
          <div className={`reading-photo${reading.failed ? ' failed' : ''}`}>
            {reading.url && <img src={reading.url} alt="" />}
            {!reading.failed && <i className="reading-scan" />}
          </div>
          {reading.failed ? (
            <>
              <p className="reading-title">{reading.failed}</p>
              {reading.reason && <p className="reading-note">{reading.reason}</p>}
              <div className="reading-actions">
                <button className="button strong" onClick={() => leave(onFillIn)}>{t.fillIn}</button>
                {onRetry && <button className="button" onClick={onRetry}>{t.retry}</button>}
                {reading.session && window.fishpocket && (
                  <button className="button quiet" onClick={() => window.fishpocket.agent.open(reading.session).catch(() => {})}>{t.seeReply}</button>
                )}
              </div>
            </>
          ) : (
            <>
              <p className="reading-title waiting">{reading.answering ? t.replying : t.reading}</p>
              <p className="reading-note">{t.waited(seconds)} · {t.readingNote}</p>
              <div className="reading-actions">
                <button className="button" onClick={() => leave(onStop)}>{t.stopWaiting}</button>
              </div>
            </>
          )}
        </div>
      )}
    </Sheet>
  );
}

/// One expense: a new one, one being changed, or one read off a receipt to check before keeping.
function Editor({ editing, main, onSave, onRemove, onClose }) {
  const { mode, draft: start, photo } = editing;
  const [amount, setAmount] = useState(() => (start.amount != null ? round(start.amount, start.currency).toFixed(digitsOf(start.currency)) : ''));
  const [currency, setCurrency] = useState(start.currency || main);
  const [category, setCategory] = useState(start.category);
  const [merchant, setMerchant] = useState(start.merchant);
  const [date, setDate] = useState(start.date);
  const [note, setNote] = useState(start.note);
  const [problem, setProblem] = useState(false);
  const [sure, setSure] = useState(false);
  const [bigPhoto, setBigPhoto] = useState(false);
  const field = useRef(null);

  useEffect(() => {
    if (mode !== 'new') return;
    const timer = setTimeout(() => field.current?.focus(), 380);
    return () => clearTimeout(timer);
  }, [mode]);
  useEffect(() => {
    if (!sure) return;
    const timer = setTimeout(() => setSure(false), 3000);
    return () => clearTimeout(timer);
  }, [sure]);

  const title = mode === 'edit' ? t.editEntry : mode === 'receipt' ? t.checkReceipt : t.newEntry;
  const items = start.items || [];
  const currencies = [...new Set([currency, main, ...CURRENCIES])];

  const keep = (leave) => {
    const value = toAmount(amount);
    if (value == null || value <= 0) {
      setProblem(true);
      field.current?.focus();
      return;
    }
    const before = editing.entry?.raw || {};
    const entry = {
      ...before,
      id: editing.entry?.raw?.id || newId(),
      date,
      amount: round(value, currency),
      currency,
      category,
      merchant: merchant.trim(),
      note: note.trim(),
      source: before.source === 'receipt' || before.source === 'manual' ? before.source : editing.source || 'manual',
      created: typeof before.created === 'string' ? before.created : new Date().toISOString(),
    };
    if (items.length) entry.items = items.map((item) => (item.amount != null ? { name: item.name, amount: item.amount } : { name: item.name }));
    else delete entry.items;
    leave(() => {
      onSave(entry);
      onClose();
    });
  };

  return (
    <Sheet onClose={onClose} tall className="editor">
      {({ leave, close }) => (
        <>
          <div className="sheet-bar">
            <button className="link" onClick={close}>{t.cancel}</button>
            <span className="sheet-title">{title}</span>
            <button className="link strong" onClick={() => keep(leave)}>{mode === 'edit' ? t.save : t.add}</button>
          </div>

          {photo && (
            <button className={`editor-photo${bigPhoto ? ' big' : ''}`} onClick={() => setBigPhoto((now) => !now)} aria-label={t.fromReceipt}>
              <img src={photo} alt="" />
            </button>
          )}

          <label className={`amount${problem ? ' problem' : ''}`} style={{ '--tone': categoryOf(category).color }}>
            <span className="amount-label">{problem ? t.amountMissing : t.amount}</span>
            <span className="amount-line">
              <input
                ref={field}
                value={amount}
                onChange={(e) => {
                  setAmount(e.target.value);
                  setProblem(false);
                }}
                inputMode={digitsOf(currency) ? 'decimal' : 'numeric'}
                placeholder={(0).toFixed(digitsOf(currency))}
                enterKeyHint="done"
                aria-label={t.amount}
              />
              <span className="currency-select">
                {currency}
                <svg viewBox="0 0 24 24" aria-hidden="true"><path d="M7 10l5 5 5-5" fill="none" stroke="currentColor" strokeWidth="2.6" strokeLinecap="round" strokeLinejoin="round" /></svg>
                <select value={currency} onChange={(e) => setCurrency(e.target.value)} aria-label={t.currencyTitle}>
                  {currencies.map((code) => (
                    <option key={code} value={code}>{code} · {currencyName(code)}</option>
                  ))}
                </select>
              </span>
            </span>
          </label>

          <h4>{t.category}</h4>
          <div className="categories" role="radiogroup" aria-label={t.category}>
            {CATEGORIES.map((item) => (
              <button
                key={item.id}
                role="radio"
                aria-checked={category === item.id}
                className={category === item.id ? 'on' : ''}
                style={{ '--tone': item.color }}
                onClick={() => setCategory(item.id)}
              >
                <span>{item.emoji}</span>
                <i>{t.categories[item.id]}</i>
              </button>
            ))}
          </div>

          <div className="fields">
            <label>
              <span>{t.merchant}</span>
              <input value={merchant} onChange={(e) => setMerchant(e.target.value)} placeholder={t.merchantPlaceholder} enterKeyHint="next" />
            </label>
            <label>
              <span>{t.date}</span>
              <input type="date" value={date} onChange={(e) => e.target.value && setDate(e.target.value)} />
            </label>
            <label className="note">
              <span>{t.note}</span>
              <textarea value={note} onChange={(e) => setNote(e.target.value)} placeholder={t.notePlaceholder} rows={2} />
            </label>
          </div>

          {items.length > 0 && (
            <>
              <h4>{t.items}</h4>
              <ul className="items">
                {items.map((item, index) => (
                  <li key={index}>
                    <span>{item.name}</span>
                    {item.amount != null && <b>{money(item.amount, currency)}</b>}
                  </li>
                ))}
              </ul>
            </>
          )}

          <button className="button strong wide" onClick={() => keep(leave)}>{mode === 'edit' ? t.save : t.add}</button>

          {mode === 'edit' && (
            <button
              className={`remove${sure ? ' sure' : ''}`}
              onClick={() => {
                if (!sure) return setSure(true);
                leave(() => {
                  onRemove();
                  onClose();
                });
              }}
            >
              {sure ? t.removeSure : t.remove}
            </button>
          )}
        </>
      )}
    </Sheet>
  );
}

function CurrencySheet({ current, used, onPick, onClose }) {
  const codes = [...new Set([current, ...used, ...CURRENCIES])];
  return (
    <Sheet onClose={onClose}>
      {({ leave }) => (
        <>
          <div className="sheet-bar single">
            <span className="sheet-title">{t.currencyTitle}</span>
          </div>
          <p className="sheet-note">{t.currencyNote}</p>
          <ul className="currencies">
            {codes.map((code) => (
              <li key={code}>
                <button
                  className={code === current ? 'on' : ''}
                  onClick={() => {
                    onPick(code);
                    leave(onClose);
                  }}
                >
                  <b>{code}</b>
                  <span>{currencyName(code)}</span>
                  {code === current && (
                    <svg viewBox="0 0 24 24" aria-hidden="true"><path d="M5 12.5l4.5 4.5L19 7.5" fill="none" stroke="currentColor" strokeWidth="2.6" strokeLinecap="round" strokeLinejoin="round" /></svg>
                  )}
                </button>
              </li>
            ))}
          </ul>
        </>
      )}
    </Sheet>
  );
}

// MARK: Glyphs

function CameraGlyph() {
  return (
    <svg viewBox="0 0 24 24" aria-hidden="true">
      <path d="M4 8.5A2.5 2.5 0 0 1 6.5 6h1.7l1.3-2h5l1.3 2h1.7A2.5 2.5 0 0 1 20 8.5v8a2.5 2.5 0 0 1-2.5 2.5h-11A2.5 2.5 0 0 1 4 16.5z" fill="none" stroke="currentColor" strokeWidth="2" strokeLinejoin="round" />
      <circle cx="12" cy="12.5" r="3.4" fill="none" stroke="currentColor" strokeWidth="2" />
    </svg>
  );
}
function PhotosGlyph() {
  return (
    <svg viewBox="0 0 24 24" aria-hidden="true">
      <rect x="3.5" y="5" width="17" height="14" rx="3" fill="none" stroke="currentColor" strokeWidth="2" />
      <path d="M4 16.5l4.6-4.6a1.5 1.5 0 0 1 2.1 0L16 17.2M14 15l1.6-1.6a1.5 1.5 0 0 1 2.1 0L20 15.7" fill="none" stroke="currentColor" strokeWidth="2" strokeLinejoin="round" />
      <circle cx="15.5" cy="9.5" r="1.5" fill="currentColor" />
    </svg>
  );
}
function PencilGlyph() {
  return (
    <svg viewBox="0 0 24 24" aria-hidden="true">
      <path d="M4 20h4L19 9a2.8 2.8 0 0 0-4-4L4 16v4z" fill="none" stroke="currentColor" strokeWidth="2" strokeLinejoin="round" />
    </svg>
  );
}
function ReceiptGlyph() {
  return (
    <svg viewBox="0 0 24 24" aria-hidden="true">
      <path d="M6 3h12v18l-2-1.5-2 1.5-2-1.5-2 1.5-2-1.5L6 21z" fill="none" stroke="currentColor" strokeWidth="2.2" strokeLinejoin="round" />
      <path d="M9.5 8h5M9.5 12h5" stroke="currentColor" strokeWidth="2.2" strokeLinecap="round" />
    </svg>
  );
}
