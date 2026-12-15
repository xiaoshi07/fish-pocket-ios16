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

/// Cities to look at instead of where the phone is: when location is off, or out of curiosity.
// Times show in the city's own zone. The SDK writes every time in UTC (its `timeZone` says so),
// because WeatherKit doesn't say where a place's clock is; where you are, the phone's zone is right.
const CITIES = [
  { id: 'beijing', latitude: 39.9042, longitude: 116.4074, timeZone: 'Asia/Shanghai' },
  { id: 'shanghai', latitude: 31.2304, longitude: 121.4737, timeZone: 'Asia/Shanghai' },
  { id: 'hongkong', latitude: 22.3193, longitude: 114.1694, timeZone: 'Asia/Hong_Kong' },
  { id: 'taipei', latitude: 25.033, longitude: 121.5654, timeZone: 'Asia/Taipei' },
  { id: 'tokyo', latitude: 35.6762, longitude: 139.6503, timeZone: 'Asia/Tokyo' },
  { id: 'seoul', latitude: 37.5665, longitude: 126.978, timeZone: 'Asia/Seoul' },
  { id: 'newyork', latitude: 40.7128, longitude: -74.006, timeZone: 'America/New_York' },
  { id: 'london', latitude: 51.5074, longitude: -0.1278, timeZone: 'Europe/London' },
  { id: 'madrid', latitude: 40.4168, longitude: -3.7038, timeZone: 'Europe/Madrid' },
];
const HOURS = 12;
const DAYS = 7;
// A question the page was closed during is picked up again for this long.
const ASKING_FOR = 10 * 60000;

const plain = (value) => (typeof value === 'string' ? value.trim() : typeof value === 'number' ? String(value) : '');
const number = (value) => (Number.isFinite(Number(value)) && value !== null && value !== '' ? Number(value) : null);
const round = (value) => (value == null ? '–' : Math.round(value));
const percent = (value) => (value == null ? null : Math.round(value * 100));
const sleep = (ms) => new Promise((done) => setTimeout(done, ms));

/// `place`: `{"city": "tokyo"}`, or `{"city": null}` for where the phone is.
function readPlace(saved) {
  const city = saved && typeof saved === 'object' ? saved.city : null;
  return { city: CITIES.some((one) => one.id === city) ? city : null };
}

/// `advice`: the last answer, `{"key", "at", "wear", "carry", "tip"}`; `key` is the place, the
/// day and the three-hour stretch it was for.
function readAdvice(saved) {
  if (!saved || typeof saved !== 'object' || !plain(saved.key)) return null;
  const advice = { key: plain(saved.key), at: number(saved.at) || 0, wear: plain(saved.wear), carry: plain(saved.carry), tip: plain(saved.tip) };
  return advice.wear || advice.carry || advice.tip ? advice : null;
}

/// `asking`: `{"session", "at", "key"}` while the agent answers, so a page closed meanwhile picks
/// the answer up when it opens again.
function readAsking(saved) {
  if (!saved || typeof saved !== 'object' || !plain(saved.session) || !plain(saved.key)) return null;
  return { session: plain(saved.session), at: number(saved.at) || 0, key: plain(saved.key) };
}

/// The agent's answer as `{wear, carry, tip}`, however it wrapped it; the plain text as the tip
/// when it is not the object it was asked for.
function parseAdvice(reply) {
  const text = plain(reply);
  if (!text) return null;
  const tries = [];
  for (const match of text.matchAll(/```(?:json)?\s*([\s\S]*?)```/gi)) tries.push(match[1]);
  const brace = text.indexOf('{');
  const end = text.lastIndexOf('}');
  if (brace >= 0 && end > brace) tries.push(text.slice(brace, end + 1));
  for (const one of tries) {
    try {
      const data = JSON.parse(one.trim().replace(/,\s*([\]}])/g, '$1'));
      const advice = { wear: plain(data.wear), carry: plain(data.carry || data.take || data.bring), tip: plain(data.tip || data.note) };
      if (advice.wear || advice.carry || advice.tip) return advice;
    } catch {}
  }
  return { wear: '', carry: '', tip: text.slice(0, 300) };
}

function within(promise, ms) {
  return Promise.race([promise, sleep(ms).then(() => Promise.reject(Object.assign(new Error('timed out'), { code: 'timeout' })))]);
}

/// A found place as the user would say it: the city and the district in it.
function spotName(named) {
  if (!named) return null;
  const town = named.locality || named.administrativeArea;
  const parts = [town, named.subLocality !== town ? named.subLocality : null].filter(Boolean);
  if (!parts.length) return named.name || null;
  // Big to small, run together, in Chinese, Japanese and Korean; small to big elsewhere.
  return /^(zh|ja|ko)/.test(locale) ? parts.join(/^ko/.test(locale) ? ' ' : '') : parts.reverse().join(', ');
}

/// WeatherKit's condition as a picture, and the sky behind the page.
function look(condition, daylight = true) {
  const name = condition || '';
  if (/thunder|storm|hurricane/i.test(name)) return { emoji: '⛈️', sky: 'storm' };
  if (/snow|flurr|blizzard|sleet|wintry|hail|freezing|frigid/i.test(name)) return { emoji: '🌨️', sky: 'snow' };
  if (/sunShowers/i.test(name)) return { emoji: daylight ? '🌦️' : '🌧️', sky: 'rain' };
  if (/rain|drizzle|showers/i.test(name)) return { emoji: '🌧️', sky: 'rain' };
  if (/fog|haze|smok|dust/i.test(name)) return { emoji: '🌫️', sky: 'fog' };
  if (/wind|breezy/i.test(name)) return { emoji: '💨', sky: daylight ? 'clear' : 'night' };
  if (name === 'cloudy') return { emoji: '☁️', sky: 'cloudy' };
  if (/mostlyCloudy/i.test(name)) return { emoji: daylight ? '🌥️' : '☁️', sky: daylight ? 'cloudy' : 'night' };
  if (/partlyCloudy/i.test(name)) return { emoji: daylight ? '⛅️' : '☁️', sky: daylight ? 'clear' : 'night' };
  if (/mostlyClear/i.test(name)) return { emoji: daylight ? '🌤️' : '🌙', sky: daylight ? 'clear' : 'night' };
  return { emoji: daylight ? '☀️' : '🌙', sky: daylight ? 'clear' : 'night' };
}

const uvWord = (index) => (index == null ? '' : t.uvWords[index <= 2 ? 0 : index <= 5 ? 1 : index <= 7 ? 2 : index <= 10 ? 3 : 4]);

export default function App() {
  const [place, setPlace, placeReady] = useSaved('place', readPlace);
  const [advice, setAdvice, adviceReady] = useSaved('advice', readAdvice);
  const [asking, setAsking, askingReady] = useSaved('asking', readAsking);
  return placeReady && adviceReady && askingReady ? (
    <Forecast place={place} setPlace={setPlace} advice={advice} setAdvice={setAdvice} asking={asking} setAsking={setAsking} />
  ) : (
    <main className="page sky-clear" />
  );
}

function Forecast({ place, setPlace, advice, setAdvice, asking, setAsking }) {
  // locating → loading → shown, or a problem (`error`).
  const [phase, setPhase] = useState('loading');
  const [error, setError] = useState(fp ? null : 'notHere');
  const [weather, setWeather] = useState(null);
  // What the place the phone found is called, so the user can see it found the right one.
  const [spot, setSpot] = useState(null);
  const [picking, setPicking] = useState(false);
  const [thinking, setThinking] = useState(false);
  const [adviceNote, setAdviceNote] = useState(null);
  const job = useRef(0);
  const askJob = useRef(0);

  const load = async (choice = place) => {
    if (!fp) return;
    const mine = ++job.current;
    setError(null);
    setSpot(null);
    let where;
    let key;
    if (choice.city) {
      where = CITIES.find((one) => one.id === choice.city);
      key = choice.city;
    } else {
      if (!can('location.getCurrent')) {
        setError('noPlace');
        setPhase('error');
        setPicking(true);
        return;
      }
      setPhase('locating');
      try {
        const found = await within(fp.location.getCurrent({ accuracy: 'approximate' }), 30000);
        if (mine !== job.current) return;
        if (!found || number(found.latitude) == null) throw Object.assign(new Error('no place'), { code: 'noPlace' });
        where = found;
        if (can('location.reverse')) {
          fp.location.reverse(found).then((named) => { if (mine === job.current) setSpot(spotName(named)); }, () => {});
        }
        // Rounded: the same stretch of town is the same place for the advice.
        key = `${found.latitude.toFixed(1)},${found.longitude.toFixed(1)}`;
      } catch (problem) {
        if (mine !== job.current) return;
        console.error(problem);
        setError(problem?.code === 'denied' ? 'denied' : 'noPlace');
        setPhase('error');
        setPicking(true);
        return;
      }
    }
    setPhase('loading');
    const point = { latitude: where.latitude, longitude: where.longitude };
    try {
      // Only the weather now is a must; the forecasts show if they come.
      const [now, hourly, daily] = await Promise.all([
        within(fp.weather.current(point), 30000),
        within(fp.weather.hourly(point, { hours: HOURS }), 30000).catch(() => null),
        within(fp.weather.daily(point, { days: DAYS }), 30000).catch(() => null),
      ]);
      if (mine !== job.current) return;
      if (!now?.current) throw new Error('no current weather');
      setWeather({
        key,
        city: choice.city,
        timeZone: where.timeZone,
        attribution: now.attribution || hourly?.attribution || null,
        current: now.current,
        hours: Array.isArray(hourly?.hours) ? hourly.hours : [],
        days: Array.isArray(daily?.days) ? daily.days : [],
        at: Date.now(),
      });
      setPhase('shown');
    } catch (problem) {
      if (mine !== job.current) return;
      console.error(problem);
      setError(problem?.code === 'unavailable' ? 'unavailable' : 'failed');
      setPhase('error');
    }
  };

  useEffect(() => {
    load();
  }, []);

  // The weather again when the app comes back after a while.
  useEffect(() => {
    const onShow = () => {
      if (!document.hidden && weather && Date.now() - weather.at > 15 * 60000) load();
    };
    document.addEventListener('visibilitychange', onShow);
    return () => document.removeEventListener('visibilitychange', onShow);
  }, [weather, place]);

  const choose = (city) => {
    const next = { city };
    setPlace(next);
    setPicking(false);
    setAdviceNote(null);
    buzz('light');
    load(next);
  };

  const zone = weather?.timeZone;
  const clock = (date, options) => {
    try {
      return new Intl.DateTimeFormat(locale, { timeZone: zone, ...options }).format(date);
    } catch {
      return new Intl.DateTimeFormat(locale, options).format(date);
    }
  };
  const hourOf = (date) => Number(clock(date, { hour: 'numeric', hourCycle: 'h23' }).replace(/\D/g, '')) || 0;
  const adviceKey = weather ? `${weather.key}|${clock(new Date(), { year: 'numeric', month: '2-digit', day: '2-digit' })}|${Math.floor(hourOf(new Date()) / 3)}` : null;

  // A question the page was closed during: wait for its answer again.
  useEffect(() => {
    if (!asking) return;
    if (Date.now() - asking.at > ASKING_FOR || !can('agent.reply')) {
      setAsking(null);
      return;
    }
    follow(asking.session, asking.key, ++askJob.current);
  }, []);

  const placeName = (city) => (city ? t.cities[city] : spot || t.hereIn);

  const ask = async () => {
    if (!weather || thinking) return;
    if (!can('agent.start') || !can('agent.reply')) {
      setAdviceNote(t.noAgent);
      return;
    }
    const mine = ++askJob.current;
    buzz('light');
    setAdviceNote(null);
    const { current, hours, days } = weather;
    const today = days[0] || {};
    const prompt = message(t.prompt.advice({
      place: placeName(weather.city),
      time: clock(new Date(), { weekday: 'long', hour: '2-digit', minute: '2-digit' }),
      temp: round(current.temperature),
      feel: round(current.apparentTemperature),
      desc: current.conditionDescription || current.condition,
      humidity: percent(current.humidity) ?? '–',
      wind: round(current.wind?.speed),
      uv: current.uvIndex ?? '–',
      high: round(today.high),
      low: round(today.low),
      rain: percent(today.precipitationChance) ?? 0,
      hours: hours
        .slice(0, 8)
        .map((hour) => `${clock(new Date(hour.date), { hour: '2-digit', minute: '2-digit' })} ${round(hour.temperature)}° ${hour.conditionDescription || ''} ${t.prompt.rainShort(percent(hour.precipitationChance) ?? 0)}`)
        .join('; '),
    }));
    setThinking(true);
    try {
      const started = await fp.agent.start(prompt, await flash());
      if (mine !== askJob.current) return;
      setAsking({ session: started.session, at: Date.now(), key: adviceKey });
      await follow(started.session, adviceKey, mine);
    } catch (problem) {
      if (mine !== askJob.current) return;
      console.error(problem);
      setThinking(false);
      setAdviceNote(t.adviceFailed);
    }
  };

  const follow = async (session, key, mine) => {
    setThinking(true);
    let partial = '';
    let answer = null;
    try {
      const done = await fp.agent.reply(session, { onProgress: (text) => { partial = text || ''; } });
      answer = parseAdvice(done?.reply || partial);
    } catch (problem) {
      console.error(problem);
      answer = partial ? parseAdvice(partial) : null;
    }
    if (mine !== askJob.current) return;
    setAsking(null);
    setThinking(false);
    if (!answer) {
      setAdviceNote(t.adviceFailed);
      return;
    }
    setAdvice({ key, at: Date.now(), ...answer });
    buzz('medium');
  };

  const current = weather?.current;
  const daylight = current ? current.isDaylight !== false : true;
  const sky = current ? look(current.condition, daylight).sky : 'clear';
  // The sky also colours the page behind everything, so the app's top bar matches it.
  useEffect(() => { document.documentElement.className = `sky-${sky}`; }, [sky]);
  const busy = phase === 'locating' || phase === 'loading';
  const freshAdvice = advice && advice.key === adviceKey ? advice : null;
  // Sunrise to sunset, each day: an hour between them shows the sun, any other the moon.
  const suns = (weather?.days || []).filter((day) => day.sunrise && day.sunset).map((day) => [new Date(day.sunrise), new Date(day.sunset)]);

  return (
    <main className={`page sky-${sky}`}>
      <header className="bar">
        <button className="place" onClick={() => setPicking(!picking)} aria-expanded={picking}>
          {place.city ? null : <PinGlyph />}
          <span>{place.city ? t.cities[place.city] : spot || t.here}</span>
          <svg className="chevron" viewBox="0 0 24 24" aria-hidden="true"><path d="M6 9l6 6 6-6" /></svg>
        </button>
        <button className={`refresh${busy ? ' turning' : ''}`} onClick={() => { buzz('light'); load(); }} disabled={busy || !fp} aria-label={t.refresh}>
          <svg viewBox="0 0 24 24" aria-hidden="true"><path d="M4 12a8 8 0 1 0 2.4-5.7M4 4v4.5h4.5" /></svg>
        </button>
      </header>

      {picking && (
        <section className="picker" aria-label={t.places}>
          <h2>{t.places}</h2>
          <div className="chips">
            <button className={`chip${!place.city ? ' on' : ''}`} onClick={() => choose(null)}>
              <PinGlyph />
              {t.here}
            </button>
            {CITIES.map((city) => (
              <button key={city.id} className={`chip${place.city === city.id ? ' on' : ''}`} onClick={() => choose(city.id)}>{t.cities[city.id]}</button>
            ))}
          </div>
        </section>
      )}

      {error && <p className="problem">{t.errors[error]}</p>}

      {busy && !weather && (
        <section className="waiting" aria-live="polite">
          <span className="big-emoji floating" aria-hidden="true">🌤️</span>
          <p>{phase === 'locating' ? t.locating : t.loading}</p>
        </section>
      )}

      {weather && current && (
        <>
          <section className={`now${busy ? ' dim' : ''}`}>
            <span className="big-emoji floating" aria-hidden="true">{look(current.condition, daylight).emoji}</span>
            <p className="temperature">{round(current.temperature)}°</p>
            <p className="condition">{current.conditionDescription}</p>
            <p className="feels">
              {t.feels(round(current.apparentTemperature))}
              {weather.days[0] && ` · ${t.highLow(round(weather.days[0].high), round(weather.days[0].low))}`}
            </p>
            <div className="stats">
              <Stat label={t.humidity} value={`${percent(current.humidity) ?? '–'}%`} />
              <Stat label={t.wind} value={`${round(current.wind?.speed)} km/h`} />
              <Stat label={t.uv} value={`${current.uvIndex ?? '–'} ${uvWord(current.uvIndex)}`} />
            </div>
          </section>

          <Advice
            advice={freshAdvice}
            thinking={thinking}
            note={adviceNote}
            onAsk={ask}
            when={(at) => clock(new Date(at), { hour: '2-digit', minute: '2-digit' })}
          />

          {weather.hours.length > 0 && (
            <section className="card">
              <h2>{t.hours}</h2>
              <ol className="hours">
                {weather.hours.map((hour, index) => {
                  const date = new Date(hour.date);
                  const lit = suns.length ? suns.some(([rise, set]) => rise <= date && date < set) : hourOf(date) >= 6 && hourOf(date) < 19;
                  const rain = percent(hour.precipitationChance);
                  return (
                    <li key={hour.date} style={{ '--order': index }}>
                      <span className="hour">{index === 0 ? t.now : clock(date, { hour: 'numeric' })}</span>
                      <span className="hour-emoji" aria-hidden="true">{look(hour.condition, lit).emoji}</span>
                      <b>{round(hour.temperature)}°</b>
                      <span className="rain" aria-label={rain != null ? t.rain(rain) : undefined}>{rain >= 20 ? `💧${rain}%` : ''}</span>
                    </li>
                  );
                })}
              </ol>
            </section>
          )}

          {weather.days.length > 0 && <Days days={weather.days} clock={clock} />}

          <footer className="foot">
            <WeatherMark attribution={weather.attribution} />
            <span>{t.updated(new Intl.DateTimeFormat(locale, { hour: '2-digit', minute: '2-digit' }).format(new Date(weather.at)))}</span>
          </footer>
        </>
      )}
    </main>
  );
}

function Stat({ label, value }) {
  return (
    <div className="stat">
      <small>{label}</small>
      <b>{value}</b>
    </div>
  );
}

/// What to wear and take: asked when the user taps, kept for this place and three-hour stretch.
function Advice({ advice, thinking, note, onAsk, when }) {
  const [line, setLine] = useState(0);
  useEffect(() => {
    if (!thinking) return undefined;
    const timer = setInterval(() => setLine((n) => (n + 1) % t.asking.length), 2000);
    return () => clearInterval(timer);
  }, [thinking]);
  return (
    <section className="card advice" aria-live="polite">
      <header>
        <h2>✨ {t.adviceTitle}</h2>
        {advice && !thinking && <button className="text-button" onClick={onAsk}>{t.askAgain}</button>}
      </header>
      {thinking ? (
        <p className="thinking" key={line}>{t.asking[line]}</p>
      ) : advice ? (
        <>
          <ul className="tips">
            {advice.wear && <li><span aria-hidden="true">👕</span><small>{t.wear}</small><p>{advice.wear}</p></li>}
            {advice.carry && <li><span aria-hidden="true">🎒</span><small>{t.carry}</small><p>{advice.carry}</p></li>}
            {advice.tip && <li><span aria-hidden="true">💡</span><small>{t.tip}</small><p>{advice.tip}</p></li>}
          </ul>
          <p className="stamp">{t.adviceAt(when(advice.at))}</p>
        </>
      ) : (
        <div className="ask">
          <p>{t.adviceHint}</p>
          <button className="go" onClick={onAsk}>{t.ask}</button>
        </div>
      )}
      {note && <p className="note">{note}</p>}
    </section>
  );
}

/// The week: each day's range drawn on the week's own scale.
function Days({ days, clock }) {
  const lows = days.map((day) => number(day.low)).filter((value) => value != null);
  const highs = days.map((day) => number(day.high)).filter((value) => value != null);
  const bottom = Math.min(...lows);
  const top = Math.max(...highs);
  const span = Math.max(1, top - bottom);
  const todayName = clock(new Date(), { year: 'numeric', month: '2-digit', day: '2-digit' });
  return (
    <section className="card">
      <h2>{t.days}</h2>
      <ol className="days">
        {days.map((day, index) => {
          const date = new Date(day.date);
          // A day's date is its midnight where it is: noon names it safely in any time zone.
          const noon = new Date(date.getTime() + 12 * 3600000);
          const name = index === 0 && clock(noon, { year: 'numeric', month: '2-digit', day: '2-digit' }) === todayName
            ? t.today
            : index === 1 ? t.tomorrow : clock(noon, { weekday: 'short' });
          const rain = percent(day.precipitationChance);
          const low = number(day.low);
          const high = number(day.high);
          return (
            <li key={day.date}>
              <span className="day-name">{name}</span>
              <span className="day-emoji" aria-hidden="true">{look(day.condition).emoji}</span>
              <span className="rain" aria-label={rain != null ? t.rain(rain) : undefined}>{rain >= 20 ? `💧${rain}%` : ''}</span>
              <span className="low">{round(low)}°</span>
              <span className="range" aria-hidden="true">
                {low != null && high != null && (
                  <i style={{ left: `${((low - bottom) / span) * 100}%`, right: `${((top - high) / span) * 100}%` }} />
                )}
              </span>
              <span className="high">{round(high)}°</span>
            </li>
          );
        })}
      </ol>
    </section>
  );
}

/// Apple's mark, linked to its legal page: Apple asks for it wherever its weather is shown.
function WeatherMark({ attribution }) {
  if (!attribution) return null;
  return (
    <a className="weather-mark" href={attribution.legalURL}>
      {attribution.markLight ? (
        <picture>
          {attribution.markDark && <source srcSet={attribution.markDark} media="(prefers-color-scheme: dark)" />}
          <img src={attribution.markLight} alt={attribution.service || 'Apple Weather'} />
        </picture>
      ) : (
        attribution.service || 'Apple Weather'
      )}
    </a>
  );
}

function PinGlyph() {
  return (
    <svg className="pin" viewBox="0 0 24 24" aria-hidden="true">
      <path d="M12 21s-6.5-6.1-6.5-11a6.5 6.5 0 0 1 13 0c0 4.9-6.5 11-6.5 11z" />
      <circle cx="12" cy="10" r="2.3" />
    </svg>
  );
}
