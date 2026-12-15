import { useEffect, useRef, useState } from 'react';
import './style.css';
import { locale, message, t } from './i18n.js';
import { flash } from './flash.js';
import { useSaved } from './saved.js';

/// The phone's side of the app, where Fish Pocket offers it. Elsewhere the page still opens and
/// says what it needs.
const fp = window.fishpocket;
const can = (method) => !!(fp && fp.canUse && fp.canUse(method));
const buzz = (style) => { if (can('vibrate.short')) fp.vibrate.short(style).catch(() => {}); };

const MIXES_MAX = 12;
const MIXES_SHOWN = 4;
const COVER = 160;
// A wait the page was closed during is picked up again for this long.
const PENDING_FOR = 15 * 60000;

const plain = (value) => (typeof value === 'string' ? value.trim() : typeof value === 'number' ? String(value) : '');
const link = (value) => (typeof value === 'string' && /^https:\/\//.test(value) ? value : null);

/// What was saved, made safe to show: the agent may have written it.
/// `mixes`: newest first, at most 12 of `{"at": ms, "mood": …, "name": …, "session"?: …,
/// "songs": [{"id", "title", "artist", "album"?, "duration"?, "explicit"?, "artwork"?, "preview"?,
/// "url"?, "why"?}]}`. Only Apple Music's ids, names and links are kept, not its audio or covers.
function readMixes(saved) {
  if (!Array.isArray(saved)) return [];
  return saved
    .filter((mix) => mix && typeof mix === 'object' && Number.isFinite(Number(mix.at)) && Array.isArray(mix.songs))
    .map((mix) => ({
      at: Number(mix.at),
      mood: plain(mix.mood),
      name: plain(mix.name) || plain(mix.mood),
      session: plain(mix.session) || null,
      songs: mix.songs.map(readSong).filter(Boolean),
    }))
    .filter((mix) => mix.songs.length)
    .sort((a, b) => b.at - a.at)
    .slice(0, MIXES_MAX);
}

function readSong(song) {
  if (!song || typeof song !== 'object' || !plain(song.id) || !plain(song.title)) return null;
  return {
    id: plain(song.id),
    title: plain(song.title),
    artist: plain(song.artist),
    album: plain(song.album),
    duration: Number.isFinite(Number(song.duration)) ? Number(song.duration) : null,
    explicit: song.explicit === true,
    artwork: link(song.artwork),
    preview: link(song.preview),
    url: link(song.url),
    why: plain(song.why),
  };
}

/// `pending`: `{"session", "mood", "at"}` while the agent is choosing, so a page closed meanwhile
/// picks the answer up when it opens again.
function readPending(saved) {
  if (!saved || typeof saved !== 'object' || !plain(saved.session) || !Number.isFinite(Number(saved.at))) return null;
  return { session: plain(saved.session), mood: plain(saved.mood), at: Number(saved.at) };
}

/// The agent's answer as `{name, songs: [{title, artist, why}]}`, however it wrapped it: a code
/// block, words around the object, a bare list. Null when there is no list of songs in it.
function parsePicks(reply) {
  if (!reply) return null;
  const tries = [];
  for (const match of reply.matchAll(/```(?:json)?\s*([\s\S]*?)```/gi)) tries.push(match[1]);
  const brace = reply.indexOf('{');
  const end = reply.lastIndexOf('}');
  if (brace >= 0 && end > brace) tries.push(reply.slice(brace, end + 1));
  const open = reply.indexOf('[');
  const close = reply.lastIndexOf(']');
  if (open >= 0 && close > open) tries.push(reply.slice(open, close + 1));
  for (const text of tries) {
    let data;
    try {
      data = JSON.parse(text.trim().replace(/,\s*([\]}])/g, '$1'));
    } catch {
      continue;
    }
    const list = Array.isArray(data) ? data : data && typeof data === 'object' ? data.songs || Object.values(data).find(Array.isArray) : null;
    if (!Array.isArray(list)) continue;
    const songs = list
      .map((entry) => entry && typeof entry === 'object' && {
        title: plain(entry.title || entry.song || entry.name),
        artist: plain(entry.artist || entry.singer || entry.by),
        why: plain(entry.why || entry.reason || entry.note),
      })
      .filter((song) => song && song.title)
      .slice(0, 15);
    if (songs.length) return { name: Array.isArray(data) ? '' : plain(data.name || data.title), songs };
  }
  return null;
}

/// The titles written so far, while the answer streams in.
function titlesSoFar(text) {
  const titles = [];
  for (const match of (text || '').matchAll(/"title"\s*:\s*"((?:[^"\\]|\\.)*)"/g)) {
    try {
      titles.push(JSON.parse(`"${match[1]}"`));
    } catch {}
  }
  return titles;
}

const fold = (text) => (text || '').toLowerCase().normalize('NFKC').replace(/[\s'"’“”「」『』()（）\[\]【】.,，。·&＆-]+/g, '');

/// The catalogue's song for a pick: by the same artist if one comes up, else one whose title
/// matches; null when Apple Music has neither.
async function findSong(pick) {
  const query = [pick.title, pick.artist].filter(Boolean).join(' ');
  const found = await fp.music.catalog.search(query, { types: ['songs'], limit: 5, artwork: COVER });
  const songs = found?.songs || [];
  const artist = fold(pick.artist);
  const title = fold(pick.title);
  const byArtist = (song) => artist && (fold(song.artist).includes(artist) || artist.includes(fold(song.artist)));
  const byTitle = (song) => fold(song.title).includes(title) || title.includes(fold(song.title));
  const song = songs.find((one) => byArtist(one) && byTitle(one)) || songs.find(byArtist) || (artist ? null : songs.find(byTitle));
  return song ? { ...readSong(song), why: pick.why } : null;
}

/// Runs `work` over `items`, `width` at a time, keeping their order.
async function eachOf(items, width, work) {
  const results = new Array(items.length);
  let next = 0;
  const lane = async () => {
    while (next < items.length) {
      const index = next++;
      try {
        results[index] = await work(items[index], index);
      } catch (error) {
        results[index] = { error };
      }
    }
  };
  await Promise.all(Array.from({ length: Math.min(width, items.length) }, lane));
  return results;
}

const codeOf = (error) => (error && t.errors[error.code] ? error.code : 'failed');

function when(at) {
  const day = (date) => new Date(date.getFullYear(), date.getMonth(), date.getDate()).getTime();
  const days = Math.round((day(new Date()) - day(new Date(at))) / 86400000);
  if (days <= 0) return t.today;
  if (days === 1) return t.yesterday;
  if (days < 7) return t.daysAgo(days);
  return new Date(at).toLocaleDateString(locale, { month: 'short', day: 'numeric' });
}

const clockOf = (seconds) => {
  const whole = Math.max(0, Math.floor(seconds));
  return `${Math.floor(whole / 60)}:${String(whole % 60).padStart(2, '0')}`;
};
const minutes = (seconds) => (seconds ? `${Math.floor(seconds / 60)}:${String(Math.round(seconds % 60)).padStart(2, '0')}` : '');

export default function App() {
  const [mixes, setMixes, mixesReady] = useSaved('mixes', readMixes);
  const [pending, setPending, pendingReady] = useSaved('pending', readPending);
  return mixesReady && pendingReady ? <Player mixes={mixes} setMixes={setMixes} pending={pending} setPending={setPending} /> : <main className="page" />;
}

function Player({ mixes, setMixes, pending, setPending }) {
  const [mood, setMood] = useState('');
  // home → making (the agent, then the catalogue) → a mix open (`openAt`).
  const [making, setMaking] = useState(null);
  const [openAt, setOpenAt] = useState(null);
  const [note, setNote] = useState(null);
  const [blocked, setBlocked] = useState(fp ? null : 'notHere');
  const [plan, setPlan] = useState(null);
  const [charts, setCharts] = useState(null);
  const [toast, setToast] = useState(null);
  const job = useRef(0);
  const preview = usePreview();
  const now = useNowPlaying(plan !== null && !blocked);
  const [nowOpen, setNowOpen] = useState(false);

  // The subscription first: it is also where the card asks for music, once. Then the charts.
  useEffect(() => {
    if (!can('music.subscription')) {
      if (fp) setBlocked('unavailable');
      return;
    }
    let live = true;
    (async () => {
      try {
        const answer = await fp.music.subscription();
        if (!live) return;
        setPlan({ canPlay: !!answer?.canPlay, canSubscribe: !!answer?.canSubscribe });
        const top = await fp.music.catalog.charts({ types: ['songs'], limit: 10, artwork: COVER });
        if (live) setCharts((top?.songs?.[0]?.items || []).map(readSong).filter(Boolean));
      } catch (error) {
        console.error(error);
        if (live) setBlocked(codeOf(error));
      }
    })();
    return () => {
      live = false;
    };
  }, []);

  useEffect(() => {
    if (!toast) return undefined;
    const timer = setTimeout(() => setToast(null), 2600);
    return () => clearTimeout(timer);
  }, [toast]);

  // A choice the page was closed during: wait for its answer again.
  useEffect(() => {
    if (!pending) return;
    if (Date.now() - pending.at > PENDING_FOR || !can('agent.reply')) {
      setPending(null);
      return;
    }
    const mine = ++job.current;
    setMaking({ mood: pending.mood, stage: 'choosing', titles: [] });
    follow(pending.session, pending.mood, mine);
  }, []);

  const recent = () =>
    [...new Set(mixes.slice(0, 3).flatMap((mix) => mix.songs.map((song) => `${song.title} - ${song.artist}`)))].slice(0, 20).join('; ');

  const make = async (text, session = null) => {
    const wanted = plain(text);
    if (!wanted || making || blocked) return;
    const mine = ++job.current;
    preview.stop();
    setNote(null);
    setOpenAt(null);
    buzz('light');
    setMaking({ mood: wanted, stage: 'choosing', titles: [] });
    if (!can('agent.start') || !can('agent.reply')) {
      search(wanted, mine, t.noAgent);
      return;
    }
    try {
      const prompt = session ? t.prompt.more : message(t.prompt.make({ mood: wanted, recent: recent() }));
      const started = await fp.agent.start(prompt, session ? { session } : await flash());
      if (mine !== job.current) return;
      setPending({ session: started.session, mood: wanted, at: Date.now() });
      await follow(started.session, wanted, mine);
    } catch (error) {
      if (mine !== job.current) return;
      console.error(error);
      search(wanted, mine, t.agentFailed);
    }
  };

  /// The agent's answer in `session`, then each pick looked up on Apple Music.
  const follow = async (session, wanted, mine) => {
    let partial = '';
    let heard = 0;
    let picks = null;
    try {
      const answer = await fp.agent.reply(session, {
        onProgress: (text) => {
          if (mine !== job.current) return;
          partial = text || '';
          const titles = titlesSoFar(partial);
          if (titles.length > heard) {
            heard = titles.length;
            setMaking((current) => (current ? { ...current, titles } : current));
          }
        },
      });
      picks = parsePicks(answer?.reply || partial);
    } catch (error) {
      console.error(error);
      picks = parsePicks(partial);
    }
    if (mine !== job.current) return;
    setPending(null);
    if (!picks) {
      search(wanted, mine, t.agentFailed);
      return;
    }
    setMaking((current) => (current ? { ...current, stage: 'finding', titles: picks.songs.map((song) => song.title) } : current));
    const found = await eachOf(picks.songs, 4, findSong);
    if (mine !== job.current) return;
    const failure = found.find((one) => one && one.error)?.error;
    const seen = new Set();
    const songs = found.filter((song) => song && !song.error && !seen.has(song.id) && seen.add(song.id));
    if (!songs.length) {
      finish(null, failure ? t.errors[codeOf(failure)] : t.noSongs);
      return;
    }
    const missing = picks.songs.length - songs.length;
    finish({ at: Date.now(), mood: wanted, name: picks.name || wanted, session, songs }, missing > 0 ? t.missing(missing) : null);
  };

  /// Without the agent: Apple Music's own search for the words.
  const search = async (wanted, mine, why) => {
    setMaking((current) => (current ? { ...current, stage: 'finding', titles: [] } : current));
    try {
      const found = await fp.music.catalog.search(wanted, { types: ['songs'], limit: 15, artwork: COVER });
      if (mine !== job.current) return;
      const songs = (found?.songs || []).map(readSong).filter(Boolean);
      if (songs.length) finish({ at: Date.now(), mood: wanted, name: wanted, session: null, songs }, why);
      else finish(null, t.noSongs);
    } catch (error) {
      if (mine !== job.current) return;
      console.error(error);
      finish(null, t.errors[codeOf(error)]);
    }
  };

  const finish = (mix, said) => {
    setMaking(null);
    setNote(said);
    if (!mix) return;
    setMixes((list) => [mix, ...list.filter((old) => old.at !== mix.at)].slice(0, MIXES_MAX));
    setOpenAt(mix.at);
    setMood('');
    buzz('medium');
  };

  const stopWaiting = () => {
    job.current++;
    setPending(null);
    setMaking(null);
  };

  /// Hands songs to the Music app; with no subscription, offers one instead. `from` is the song
  /// tapped in the list: the whole list goes with it, so next and previous have songs to go to.
  const playInMusic = async (songs, from) => {
    preview.stop();
    buzz('light');
    try {
      const answer = await fp.music.catalog.play({ songs: songs.map((song) => song.id), start: from?.id });
      if (answer?.played !== false) setToast(t.played);
    } catch (error) {
      console.error(error);
      if (error?.code === 'no-subscription') setPlan((current) => ({ ...(current || {}), canPlay: false }));
      setToast(t.errors[codeOf(error)]);
    }
  };

  const subscribe = async () => {
    try {
      const answer = await fp.music.subscribe();
      if (answer) setPlan((current) => ({ ...(current || {}), canPlay: !!answer.canPlay }));
    } catch (error) {
      console.error(error);
      setToast(t.errors[codeOf(error)]);
    }
  };

  const removeMix = (mix) => {
    if (!confirm(t.removeSure(mix.name))) return;
    setMixes((list) => list.filter((one) => one.at !== mix.at));
    if (openAt === mix.at) setOpenAt(null);
  };

  const open = mixes.find((mix) => mix.at === openAt);
  const shared = { plan, preview, onPlay: playInMusic, onSubscribe: subscribe };

  return (
    <main className={`page${now?.item ? ' with-now' : ''}`}>
      {making ? (
        <Making making={making} onStop={stopWaiting} />
      ) : open ? (
        <Mix
          mix={open}
          {...shared}
          note={note}
          onBack={() => { preview.stop(); setOpenAt(null); setNote(null); }}
          onMore={open.session && can('agent.start') ? () => make(open.mood, open.session) : null}
        />
      ) : (
        <>
          <header className="hero">
            <Record />
            <h1>{t.title}</h1>
            <p className="hint">{t.hint}</p>
          </header>

          <form className="ask" onSubmit={(event) => { event.preventDefault(); make(mood); }}>
            <textarea
              value={mood}
              onChange={(event) => setMood(event.target.value)}
              placeholder={t.placeholder}
              rows={2}
              maxLength={200}
              enterKeyHint="go"
              onKeyDown={(event) => {
                if (event.key === 'Enter' && !event.shiftKey && !event.nativeEvent.isComposing) {
                  event.preventDefault();
                  make(mood);
                }
              }}
            />
            <button className="go" disabled={!plain(mood) || !!blocked}>{t.go}</button>
          </form>

          <div className="moods">
            {t.moods.map((one) => (
              <button key={one.text} className="mood" disabled={!!blocked} onClick={() => make(one.text)}>
                <span aria-hidden="true">{one.emoji}</span>
                {one.text}
              </button>
            ))}
          </div>

          {(blocked || note) && <p className={`note${blocked ? ' blocked' : ''}`}>{blocked ? t.errors[blocked] : note}</p>}

          <Mixes mixes={mixes} onOpen={(mix) => { setNote(null); setOpenAt(mix.at); }} onRemove={removeMix} />

          {charts?.length > 0 && (
            <section className="list-section">
              <h2>{t.charts}</h2>
              <Songs songs={charts} {...shared} ranked />
            </section>
          )}
        </>
      )}

      {now?.item && !nowOpen && <NowPlaying now={now} open={() => { buzz('light'); setNowOpen(true); }} />}
      {now?.item && nowOpen && <NowSheet now={now} close={() => setNowOpen(false)} />}
      {toast && <div className="toast" role="status">{toast}</div>}
    </main>
  );
}

/// The record spinning, a line that changes, and the songs as they are written.
function Making({ making, onStop }) {
  const [line, setLine] = useState(() => Math.floor(Math.random() * t.making.length));
  useEffect(() => {
    if (making.stage !== 'choosing') return undefined;
    const timer = setInterval(() => setLine((n) => (n + 1) % t.making.length), 2200);
    return () => clearInterval(timer);
  }, [making.stage]);
  return (
    <section className="making" aria-live="polite">
      <Record spinning />
      <p className="mood-said">“{making.mood}”</p>
      <p className="status" key={making.stage === 'finding' ? 'finding' : line}>
        {making.stage === 'finding' ? t.finding : t.making[line]}
      </p>
      <ol className="heard">
        {making.titles.map((title, n) => (
          <li key={`${n}-${title}`} style={{ '--order': n }}>{title}</li>
        ))}
      </ol>
      <button className="text-button" onClick={onStop}>{t.stop}</button>
    </section>
  );
}

/// A mix: what it is for, how to play it, and its songs.
function Mix({ mix, plan, preview, note, onPlay, onSubscribe, onBack, onMore }) {
  const covers = mix.songs.map((song) => song.artwork).filter(Boolean).slice(0, 4);
  return (
    <section className="mix">
      <button className="back" onClick={onBack}>
        <svg viewBox="0 0 24 24" aria-hidden="true"><path d="M15 5l-7 7 7 7" /></svg>
        {t.back}
      </button>
      <header className="mix-head">
        <div className={`collage n${covers.length}`} aria-hidden="true">
          {covers.map((src) => <img key={src} src={src} alt="" />)}
        </div>
        <div>
          <h1>{mix.name}</h1>
          {mix.mood && mix.mood !== mix.name && <p className="mix-mood">{mix.mood}</p>}
          <p className="mix-meta">{`${t.songs(mix.songs.length)} · ${when(mix.at)}`}</p>
        </div>
      </header>

      <PlayAll songs={mix.songs} plan={plan} onPlay={onPlay} onSubscribe={onSubscribe} />
      {note && <p className="note">{note}</p>}

      <Songs songs={mix.songs} plan={plan} preview={preview} onPlay={onPlay} />

      {onMore && (
        <button className="go wide quiet" onClick={onMore}>{t.again}</button>
      )}
    </section>
  );
}

/// Full songs when the account can play Apple Music; otherwise Apple's own offer, where it has
/// one, and the previews.
function PlayAll({ songs, plan, onPlay, onSubscribe }) {
  if (!plan) return null;
  if (plan.canPlay) {
    return (
      <button className="go wide" onClick={() => onPlay(songs)}>
        <PlayGlyph />
        {t.playAll}
      </button>
    );
  }
  return (
    <div className="plan">
      <p>{t.previewOnly}</p>
      {plan.canSubscribe && <button className="go wide" onClick={onSubscribe}>{t.subscribe}</button>}
    </div>
  );
}

function Songs({ songs, plan, preview, onPlay, ranked }) {
  return (
    <ol className="songs">
      {songs.map((song, index) => {
        const hearing = preview.id === song.id;
        return (
          <li key={song.id} className={`song${hearing ? ' hearing' : ''}`} style={{ '--order': index }}>
            {ranked && <span className="rank">{index + 1}</span>}
            <button
              className="cover"
              disabled={!song.preview}
              onClick={() => preview.toggle(song)}
              aria-label={hearing ? t.stopPreview : t.preview(song.title)}
            >
              {song.artwork ? <img src={song.artwork} alt="" /> : <span className="blank" />}
              {song.preview && (
                <span className="cover-play" aria-hidden="true">
                  {hearing ? <StopGlyph /> : <PlayGlyph />}
                  {hearing && <Ring progress={preview.progress} />}
                </span>
              )}
              {song.preview && <span className="cover-tag" aria-hidden="true">{t.previewTag}</span>}
            </button>
            <div className="song-text">
              <b>
                {song.title}
                {song.explicit && <span className="explicit" aria-label="Explicit">E</span>}
              </b>
              <span className="artist">{song.artist}</span>
              {song.why && <span className="why">{song.why}</span>}
            </div>
            <div className="song-side">
              {plan?.canPlay ? (
                <button className="round" onClick={() => onPlay(songs, song)} aria-label={`${t.playAll}: ${song.title}`}>
                  <PlayGlyph />
                </button>
              ) : (
                song.duration && <span className="length">{minutes(song.duration)}</span>
              )}
              {song.url && (
                <a className="apple-music" href={song.url} aria-label={t.appleMusic(song.title)}>
                  <NoteGlyph />
                </a>
              )}
            </div>
          </li>
        );
      })}
    </ol>
  );
}

function Mixes({ mixes, onOpen, onRemove }) {
  const [all, setAll] = useState(false);
  if (!mixes.length) return null;
  const shown = all ? mixes : mixes.slice(0, MIXES_SHOWN);
  return (
    <section className="list-section">
      <h2>{t.mixes}</h2>
      <ul className="mixes">
        {shown.map((mix) => (
          <li key={mix.at}>
            <button className="mix-row" onClick={() => onOpen(mix)}>
              <span className="mini-collage" aria-hidden="true">
                {mix.songs.slice(0, 4).map((song) => (song.artwork ? <img key={song.id} src={song.artwork} alt="" /> : <span key={song.id} />))}
              </span>
              <span className="mix-row-text">
                <b>{mix.name}</b>
                <small>{`${t.songs(mix.songs.length)} · ${when(mix.at)}`}</small>
              </span>
            </button>
            <button className="text-button remove" onClick={() => onRemove(mix)}>{t.remove}</button>
          </li>
        ))}
      </ul>
      {mixes.length > MIXES_SHOWN && (
        <button className="text-button more" onClick={() => setAll(!all)}>{all ? t.showLess : t.showAll(mixes.length)}</button>
      )}
    </section>
  );
}

/// What the Music app is playing, with its controls: whoever started it, here or anywhere else.
const control = (action) => {
  buzz('light');
  fp.music.control(action).catch((error) => console.error(error));
};

function NowPlaying({ now, open }) {
  const playing = now.state === 'playing';
  return (
    <aside className="now" aria-label={t.nowLabel}>
      <button className="now-open" onClick={open} aria-label={t.nowOpen}>
        {now.item.artwork ? <img src={now.item.artwork} alt="" /> : <span className="blank" />}
        <span className="now-text">
          <b>{now.item.title}</b>
          <span>{now.item.artist}</span>
        </span>
      </button>
      <button className="round ghost" onClick={() => control('previous')} aria-label={t.previous}><SkipGlyph back /></button>
      <button className="round" onClick={() => control(playing ? 'pause' : 'resume')} aria-label={playing ? t.pause : t.resume}>
        {playing ? <PauseGlyph /> : <PlayGlyph />}
      </button>
      <button className="round ghost" onClick={() => control('next')} aria-label={t.next}><SkipGlyph /></button>
    </aside>
  );
}

/// The song in the Music app's player, large: cover, where it is in the song, and the controls.
/// Its own read of the player, for a bigger cover, again whenever the player changes.
function NowSheet({ now, close }) {
  const [big, setBig] = useState(null);
  const [tick, setTick] = useState(Date.now());
  const playing = now.state === 'playing';
  useEffect(() => {
    let live = true;
    fp.music
      .nowPlaying({ artwork: 600 })
      .then((answer) => live && answer?.item && setBig({ ...answer, at: Date.now() }))
      .catch(() => {});
    return () => { live = false; };
  }, [now]);
  useEffect(() => {
    if (!playing) return undefined;
    const timer = setInterval(() => setTick(Date.now()), 500);
    return () => clearInterval(timer);
  }, [playing]);
  useEffect(() => {
    const onKey = (event) => event.key === 'Escape' && close();
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, []);
  const item = big?.item || now.item;
  const duration = Number(item.duration) || 0;
  const read = Number(item.position);
  // The player's position when it was read, moved on by the time since while it plays.
  const position = Number.isFinite(read)
    ? Math.min(duration || Infinity, read + (playing && big ? (tick - big.at) / 1000 : 0))
    : null;
  return (
    <div className="sheet-shade" onClick={close}>
      <section className="sheet" role="dialog" aria-label={t.nowLabel} onClick={(event) => event.stopPropagation()}>
        <button className="sheet-grip" onClick={close} aria-label={t.close}><span /></button>
        {item.artwork ? <img className="sheet-cover" src={item.artwork} alt="" /> : <div className="sheet-cover blank" />}
        <div className="sheet-text">
          <h2>{item.title}</h2>
          <p>{[item.artist, item.album].filter(Boolean).join(' · ')}</p>
        </div>
        {duration > 0 && position != null && (
          <div className="sheet-time">
            <div className="sheet-track"><span style={{ width: `${(position / duration) * 100}%` }} /></div>
            <div className="sheet-clock"><span>{clockOf(position)}</span><span>-{clockOf(duration - position)}</span></div>
          </div>
        )}
        <div className="sheet-controls">
          <button className="round ghost big" onClick={() => control('previous')} aria-label={t.previous}><SkipGlyph back /></button>
          <button className="round huge" onClick={() => control(playing ? 'pause' : 'resume')} aria-label={playing ? t.pause : t.resume}>
            {playing ? <PauseGlyph /> : <PlayGlyph />}
          </button>
          <button className="round ghost big" onClick={() => control('next')} aria-label={t.next}><SkipGlyph /></button>
        </div>
        <p className="sheet-note">{t.nowLabel}</p>
      </section>
    </div>
  );
}

/// The Music app's player, kept current through `music.onChange`. Starts once music is allowed.
function useNowPlaying(on) {
  const [now, setNow] = useState(null);
  useEffect(() => {
    if (!on || !can('music.nowPlaying')) return undefined;
    let live = true;
    const read = () =>
      fp.music
        .nowPlaying({ artwork: 120 })
        .then((answer) => live && setNow(answer?.item ? answer : null))
        .catch(() => {});
    read();
    const stop = can('music.onChange') ? fp.music.onChange(read) : () => {};
    return () => {
      live = false;
      stop();
    };
  }, [on]);
  return now;
}

/// One 30-second preview at a time, from the catalogue's `preview` link.
function usePreview() {
  const audio = useRef(null);
  const [id, setId] = useState(null);
  const [progress, setProgress] = useState(0);
  useEffect(() => () => audio.current?.pause(), []);
  const stop = () => {
    audio.current?.pause();
    setId(null);
    setProgress(0);
  };
  const toggle = (song) => {
    if (id === song.id) {
      stop();
      return;
    }
    if (!audio.current) {
      audio.current = new Audio();
      audio.current.addEventListener('timeupdate', () => {
        const player = audio.current;
        setProgress(player.duration ? player.currentTime / player.duration : 0);
      });
      audio.current.addEventListener('ended', () => {
        setId(null);
        setProgress(0);
      });
    }
    audio.current.src = song.preview;
    audio.current.play().catch((error) => {
      console.error(error);
      setId(null);
    });
    setId(song.id);
    setProgress(0);
    buzz('light');
  };
  return { id, progress, toggle, stop };
}

function Ring({ progress }) {
  const length = 2 * Math.PI * 21;
  return (
    <svg className="ring" viewBox="0 0 48 48" aria-hidden="true">
      <circle cx="24" cy="24" r="21" strokeDasharray={length} strokeDashoffset={length * (1 - progress)} />
    </svg>
  );
}

/// A record, with the label in the app's colours. `spinning` while the songs are chosen.
function Record({ spinning }) {
  return (
    <div className={`record-wrap${spinning ? ' spinning' : ''}`} aria-hidden="true">
      <svg className="record" viewBox="0 0 200 200">
        <defs>
          <radialGradient id="vinyl" cx="0.5" cy="0.5" r="0.5">
            <stop offset="0.3" stopColor="#2a1f2b" />
            <stop offset="1" stopColor="#120c13" />
          </radialGradient>
          <linearGradient id="label" x1="0" y1="0" x2="1" y2="1">
            <stop offset="0" style={{ stopColor: 'var(--rose)' }} />
            <stop offset="1" style={{ stopColor: 'var(--amber)' }} />
          </linearGradient>
        </defs>
        <circle cx="100" cy="100" r="96" fill="url(#vinyl)" />
        <g fill="none" stroke="rgba(255,255,255,0.07)" strokeWidth="1.2">
          <circle cx="100" cy="100" r="86" />
          <circle cx="100" cy="100" r="76" />
          <circle cx="100" cy="100" r="66" />
          <circle cx="100" cy="100" r="56" />
          <circle cx="100" cy="100" r="46" />
        </g>
        <path d="M40 52 A76 76 0 0 1 98 24" fill="none" stroke="rgba(255,255,255,0.22)" strokeWidth="5" strokeLinecap="round" />
        <circle cx="100" cy="100" r="34" fill="url(#label)" />
        <path d="M100 82v26a7 7 0 1 1-4-6.3V86l14-3v6z" fill="#fff" opacity="0.9" />
        <circle cx="100" cy="100" r="3.5" fill="#120c13" />
      </svg>
      <span className="notes">
        <i>♪</i>
        <i>♫</i>
        <i>♪</i>
      </span>
    </div>
  );
}

function PlayGlyph() {
  return <svg viewBox="0 0 24 24" aria-hidden="true"><path className="fill" d="M8 5.5v13l10.5-6.5z" /></svg>;
}
function PauseGlyph() {
  return <svg viewBox="0 0 24 24" aria-hidden="true"><path className="fill" d="M7 5h3.5v14H7zM13.5 5H17v14h-3.5z" /></svg>;
}
function StopGlyph() {
  return <svg viewBox="0 0 24 24" aria-hidden="true"><rect className="fill" x="7" y="7" width="10" height="10" rx="2" /></svg>;
}
function SkipGlyph({ back }) {
  return (
    <svg viewBox="0 0 24 24" aria-hidden="true" style={back ? { transform: 'scaleX(-1)' } : undefined}>
      <path className="fill" d="M5 6v12l8.5-6zM13 6v12l8.5-6z" />
    </svg>
  );
}
function NoteGlyph() {
  return (
    <svg viewBox="0 0 24 24" aria-hidden="true">
      <path className="fill" d="M17 3.5v11.3a3.2 3.2 0 1 1-2-3V7.2l-6 1.3v8.3a3.2 3.2 0 1 1-2-3V5.6z" />
    </svg>
  );
}
