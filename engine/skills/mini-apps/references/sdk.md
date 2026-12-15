# The Mini App SDK

`window.fishpocket`, version 1.2. It is in every page of a Mini App before the app's own scripts, in Fish Pocket only: anywhere else it is missing. Each method's version and what it needs are listed in `/opt/dsh/nodejs-project/skills/mini-apps/sdk.json`, which the checker reads.

## app.json

```json
{
  "name": "天气日记",
  "icon": "🌤️",
  "color": "#3FA9F5",
  "sdk": "1.2",
  "permissions": {
    "location": "记下写日记时所在的城市",
    "calendar": "在日记旁边显示当天的日程"
  }
}
```

- `sdk`: the version the app was written for: `"1.2"` for a new app. A Fish Pocket older than that shows an update screen instead of the app. 1.2 added `net.fetch`; an app that does not use it still works with `"1.1"`. 1.1 added `images`, `model` and `effort` to `agent.run` and `agent.start`, `agent.reply`, `agent.models`, music, weather and background scripts; an app that uses none of them still works with `"1.0"`.
- `background` (SDK 1.1): the app's background script, a `.js` file in its folder (see "background" below).
- `permissions`: each capability the app uses, with one sentence the user reads on the card that asks them (in the user's language; or `{"zh-Hans": …, "en": …}` by language). `location` for `location.getCurrent` and `navigator.geolocation`; `calendar` for `calendar.getEvents`; `camera` for `getUserMedia` video; `microphone` for `getUserMedia` audio; `photos` for `photos.save`; `music` for every `music.*` method; `background` for `background.start` (and the `background` script). `calendar.addEvent` and `camera.scanCode` need none: the user sees the system's editor or the scanner and decides there. Vibration, keeping the screen on, the motion sensors, `weather.*` and `net.fetch` need none either.

## Calling

Every method returns a promise. A failure is a `fishpocket.FishPocketError` with a `code`:

| code | meaning |
| --- | --- |
| `invalid-argument` | a bad argument; the message says which |
| `not-declared` | the capability is not under `permissions` in app.json |
| `denied` | the user said no (on the card, or in iOS Settings) |
| `unavailable` | not here: outside Fish Pocket, in the agent's browser, or the device cannot |
| `restricted` | the app was imported from a file and runs restricted (`~/apps-imported`); it works once the user's own Agent makes the app theirs |
| `network` | `net.fetch` got no answer (offline, timed out, no such server) or one over 10 MB |
| `not-found` | no such session |
| `too-large` | a stored value over 10 MB |
| `invalid-data` | a data file that is not valid JSON |
| `engine-unavailable` | the agent did not start in time |
| `turn-failed` | the agent's turn ended in an error |
| `unsupported` | a method this Fish Pocket does not have |
| `no-subscription` | playing from the Apple Music catalogue needs a subscription this account does not have |
| `signed-out` | no Apple Account is signed in for media on this device |
| `privacy` | the user has not yet accepted Apple Music's privacy notice (opening the Music app once shows it) |
| `failed` | anything else; the message says what |

A user who cancels (closes the scanner, cancels the editor) is not an error: the method resolves `null`.

`fishpocket.canUse('location.getCurrent')` says whether a method can work here: declared, and not in the agent's browser. It does not ask the user.

## storage

Values are anything JSON can hold. Keys are 1 to 128 letters, digits, `_`, `-` and `.`, not starting with `.` or `-`. Each key is the file `~/apps/<id>/.data/<key>.json`.

- `storage.get(key)`: the value, or `null` when there is none.
- `storage.set(key, value)`: stores it, replacing the file whole.
- `storage.remove(key)`.
- `storage.keys()`: every key, sorted.
- `storage.onChange(fn)`: `fn({key, value})` when a key changed outside this page, `value` null when it was removed; returns a function that stops it. The page's own writes are not echoed back.

Keep one key per thing the user keeps (`entries`, `settings`), not one per item: the agent reads and changes the files too, and a few well-named ones are easy to understand.

## agent

The messages go to you, in conversations of the app's own, listed with the user's under Mini Apps and in the app's ··· menu. Each message ends with a line naming the app and its folder, so the agent knows where it came from.

- `agent.run(prompt, {session, images, model, effort, onProgress})`: sends the message and waits for the turn to end: `{session, reply}`, `reply` being the text of the answer's last part. Without `session` it starts a new conversation; with one this app started, it continues it. `onProgress(text, session)` gets the answer so far as it streams. A turn can take minutes; the page should show that it is waiting.
- `agent.start(prompt, {session, images, model, effort})`: sends it and returns `{session}` once the agent has it. The work goes on after the page closes. Use it for work whose result is written into the app's data (`.data`), which the page reads the next time it opens or through `onChange`.
- `images` (SDK 1.1): up to 4 pictures sent with the message, each a `Blob` or `File` (a photo from `<input type="file" accept="image/*" capture="environment">`), a `<canvas>`, or a URL the page can fetch. They arrive as JPEG, at most 2048 px on the long side. Whether the agent can look at them depends on the model the user chose; Fish Pocket's default model can. The pictures stay in that conversation only: to keep one, the page stores it itself (a small `toDataURL` thumbnail in storage is fine).
- `model`, `effort` (SDK 1.1): the model and thinking level the conversation runs on from this message on, as `agent.models()` lists them (`model` is `provider/model`, `effort` one of that model's `efforts` ids). Without them a new conversation runs on the user's default and a continued one on what it ran on before. `effort` alone changes the level of the model the conversation is on; `model` alone runs it at that model's own default level. This sets the app's conversation only, never the user's default. Only models from `agent.models()` work: the user's connections differ, so read the list rather than writing an id in, and fall back to the default when the one the app wants is not there. A model or level the list does not have fails with `not-found` or `invalid-argument`, and the message is not sent.
- `agent.models()` (SDK 1.1): `{default: {model, effort}, models: [{model, name, provider, efforts: [{id, name}], defaultEffort}]}`, the models the user's connections offer, in the order the app's model picker shows them, and the default new conversations start on (`effort` null when the model's own level applies). `provider` is the connection's name, for showing; `efforts` is empty for a model without thinking levels.
- `agent.reply(session, {onProgress})` (SDK 1.1): the answer in one of this app's conversations: `{session, reply}`, as `agent.run` gives it. While a turn is going, or the last message has no answer yet, it waits for it. A page closes whenever the user leaves it, and an `agent.run` still waiting then gets no answer: for anything slow (reading a photo, searching), `start` it, keep `{session}` in storage, then `reply(session)`; when the page opens again with a session still kept, call `reply` again and pick the answer up.
- `agent.sessions()`: this app's conversations, newest first: `[{session, title, updatedAt, running}]`, `updatedAt` in milliseconds.
- `agent.open(session)`: closes the app and shows that conversation.

## location

- `location.getCurrent({accuracy})`: `{latitude, longitude, accuracy, altitude, timestamp}`; `accuracy` in metres, `timestamp` in milliseconds. `{accuracy: 'precise'}` asks for the exact position; the default, `'approximate'`, is enough for a city or the weather.
- `location.reverse({latitude, longitude})`: the place there, `{name, subLocality, locality, administrativeArea, country, …}` in the phone's language (only the fields Apple knows), or `null`. No permission: it names a point the app already has. Show it beside "current location" so the user sees where they were found.
- `navigator.geolocation.getCurrentPosition` goes through the same card. `watchPosition` gives one reading: an app does not follow the position.

## calendar

- `calendar.getEvents({from, to})`: the events between two times (a `Date`, milliseconds, or a date string): `[{id, title, start, end, allDay, calendar, location, notes}]`, `start` and `end` as ISO 8601 text. At most 200; keep the range to what is shown.
- `calendar.addEvent({title, start, end, allDay, location, notes})`: opens the system's event editor filled in. `{id}` when the user adds it, `null` when they cancel. Without `end` the event is an hour long.

## camera

- `camera.scanCode()`: the scanner over the app: `{text, format}` for the first QR code or barcode it reads, `null` when the user closes it. `format` is like `qr`, `ean13`. It only reads codes; it does not take photos. The first time, iOS asks whether Fish Pocket may use the camera; a no throws `denied`.
- `navigator.mediaDevices.getUserMedia({video: true})` works after the card. To take a picture from it, draw the `<video>` onto a `<canvas>` and use `canvas.toBlob`.

## microphone

- `navigator.mediaDevices.getUserMedia({audio: true})` works after the card. Asking for `{video: true, audio: true}` needs both `camera` and `microphone`, and both cards come first. Record with `MediaRecorder` (on iOS it records `audio/mp4`), or measure the level with Web Audio's `AnalyserNode`. During a Fish Pocket voice call it is refused (`NotAllowedError`). Stop the tracks when done, so the microphone is let go.

## photos

- `photos.save(source)`: saves one picture or video into the user's photo library. `source` is a `Blob` or `File`, a `<canvas>` (saved as PNG), or a URL the page can fetch (`data:`, `blob:`, a file of the app). `{saved: true}`, or `null` when the user turns it down at Fish Pocket's confirmation (shown only if they set photo writes to ask first). Pictures are any format iOS opens (JPEG, PNG, HEIC, GIF, WebP); SVG is not one, so draw it onto a canvas first. Videos are `video/*` blobs (MP4, MOV). At most 50 MB. The app cannot read the library: to let the user pick photos, use `<input type="file">` (below).

## device

- `vibrate.short(style)`: one tap of haptic feedback: `'light'`, `'medium'` (the default) or `'heavy'`. For a press, a hit in a game, a step done.
- `vibrate.long()`: one long vibration, about 0.4 s, like a call coming in. Keep it for what the user must notice.
- Neither throws on a device without a vibration motor (iPad); nothing happens.
- `screen.keepOn(on)`: `true` keeps the screen from dimming and locking while the app is open (a timer, a recipe, a game watched without touching); `false` lets it sleep again. It ends by itself when the app closes or reloads.
- Motion sensors: `DeviceMotionEvent` and `DeviceOrientationEvent`, nothing to declare. On iOS, call `DeviceMotionEvent.requestPermission()` from a tap first; in Fish Pocket it resolves `'granted'` without asking. Then listen for `devicemotion` (`rotationRate` from the gyroscope in degrees per second, `acceleration` and `accelerationIncludingGravity` in m/s²) or `deviceorientation` (`alpha`, `beta`, `gamma` in degrees).

## music

Needs `music`. One card asks for the user's music library and Apple Music together, then iOS asks once (Media & Apple Music). Playing hands the queue to the Music app: it keeps playing after the app closes, shows on the lock screen and uses the user's own AirPods and speakers. `artwork` in the options is a cover size in pixels, 300 when left out, `0` for none; covers come as URLs (catalogue) or `data:` URLs (library), `null` when there is none.

The user's own library (what they added or bought; works without a subscription):

- `music.search(query, {kind, limit, artwork})`: `{kind, results, total, truncated}`. `kind` is `'song'` (the default), `'album'`, `'artist'` or `'playlist'`. A song is `{id, title, artist, album, duration, cloud, artwork}` (`cloud`: in iCloud, not on the phone); an album `{id, title, artist, count}`, an artist `{id, name, count}`, a playlist `{id, name, …}`. `limit` defaults to 10.
- `music.playlists({artwork})`: `{playlists, total, truncated}`.
- `music.nowPlaying({artwork})`: `{state, item}`: `state` is `playing`, `paused`, `stopped`, `interrupted` or `seeking`; `item` a song with `position` in seconds, or `null`.
- `music.play({songs: [id…]} | {album: id} | {artist: id} | {playlist: id}, shuffle)`: replaces the Music app's queue with library ids from `search` or `playlists` and plays: `{played: true, …}`, or `{played: false}` when the user turned it down at Fish Pocket's confirmation (shown only if they set music to ask first). Ids are strings; keep them as strings. `shuffle` true or false, left out to keep the user's setting.
- `music.control(action)`: `'pause'`, `'resume'`, `'next'` or `'previous'`. `'previous'` works like the Music app's own button: a few seconds into a song, or on the first song in the queue, it goes back to the start of this one.
- `music.onChange(fn)`: `fn({state})` whenever the Music app's player changes song or state, whoever changed it. Call `nowPlaying` for the song. Returns a function that stops listening.

The Apple Music catalogue (everything on Apple Music; searching needs no subscription, playing does):

- `music.catalog.search(query, {types, limit, artwork})`: `{songs, albums, artists, playlists}`, only the types asked for (`types` is an array; default `['songs']`). A song is `{id, title, artist, album, duration, explicit, artwork, preview, url}`: `preview` is a 30-second clip any `<audio>` can play without a subscription, `url` its Apple Music page. `limit` 1–25, default 10.
- `music.catalog.charts({types, limit, artwork})`: the storefront's most-played charts: `{songs: [{title, items}], albums: …, playlists: …}` (no artists).
- `music.catalog.play({songs: [id…], start} | {album: id} | {playlist: id}, shuffle)`: plays catalogue ids in the Music app, like `music.play`. `start` is the id of one of the `songs` to begin with; the others stay in the queue before and after it. When the user taps one song in a list, pass the whole list with `start` rather than that song alone: a queue of one song has nothing to skip to, and next and previous then do nothing. Throws `no-subscription` when the account cannot play the catalogue.
- `music.subscription()`: `{canPlay, canSubscribe, cloudLibrary}`. Check `canPlay` before offering full playback; play `preview` otherwise.
- `music.subscribe()`: Apple's own Apple Music subscription offer over the app (a trial where Apple has one). `{canPlay}` once the user closes it. Offer it from a button the user taps, when `canSubscribe` is true; never on opening.

Apple's terms for apps that show its music: show the cover as it comes (do not crop or tint it), keep a link to Apple Music (`url`) beside catalogue items and previews, and label previews as previews. Do not save the catalogue's audio or covers.

## weather

Apple Weather for a point the app gives (`{latitude, longitude}`, as `location.getCurrent` returns it, or a city's coordinates). No permission: a forecast for coordinates says nothing about the user.

- `weather.current(place)`: `{units, timeZone, attribution, current}`: `current` has `temperature`, `apparentTemperature`, `condition` (WeatherKit's own name, like `mostlyCloudy`), `conditionDescription` (words in the phone's language), `symbolName` (an SF Symbol name, not an image a page can show), `humidity` (0–1), `wind`, `uvIndex` and the rest; temperatures in °C, speeds in km/h.
- `weather.hourly(place, {hours})`: `{…, hours, total, truncated}`, the next `hours` (default 24, at most 240).
- `weather.daily(place, {days})`: `{…, days, total, truncated}`, the next `days` (default 7, at most 10), each with `high`, `low`, `precipitationChance`, sunrise and sunset.

Every time is written in UTC, and `timeZone` is always `"UTC"`: it says how the times are written, not where the place is. To show an hour, format it in the place's own zone: the phone's zone for where the user is, a zone the app knows for a city it lists. A `daily` date is that day's local midnight in UTC, so east of Greenwich it reads one day early.

Apple requires its mark wherever the data is shown: `attribution` is `{service, legalURL, markLight, markDark}`. Show the mark (`markLight` on a light background, `markDark` on a dark one) and link it, or the words "Apple Weather" beside it, to `legalURL`. When weather is not enabled for this build, the methods throw `unavailable`.

## net

A page's own `fetch` runs under the browser's cross-origin rules: the app's origin is `fishapp://<id>`, and an API that does not send `Access-Control-Allow-Origin` (most that take a key, many plain JSON feeds) cannot be read from the page, even though `curl` reads it. `fishpocket.net.fetch` sends the request from Fish Pocket instead, where those rules do not apply. No permission.

- `net.fetch(url, {method, headers, body, signal})` (SDK 1.2): what `fetch` takes and gives. `url` is a full address (a string, a `URL` or a `Request`); the method, headers and body go out as given (`body` is any body `fetch` takes: text, JSON text, `FormData`, `URLSearchParams`, a `Blob`, bytes). It resolves to a standard `Response`: `ok`, `status`, `headers`, `url`, `text()`, `json()`, `blob()`, `arrayBuffer()`. An error status (404, 500) resolves, as with `fetch`; no answer at all rejects with `network`.
- `https` anywhere on the internet; plain `http` only on the local network. Not this phone (`localhost`, `127.0.0.1`): `invalid-argument`. Redirects are followed.
- No cookies: it carries no sign-in of the user's and keeps none from the answer. Send what an API needs (a key, a token) in the headers yourself.
- The whole answer arrives at once, at most 10 MB, within 2 minutes. No streaming: for an answer that streams (a chat API's `stream: true`), ask for it whole. `signal` rejects the promise when aborted; the request may still reach the server.
- Use the page's own `fetch` when the API allows cross-origin requests, and for the app's own files (`./data.json`); `net.fetch` when it does not. To find out, ask what the page would get: `curl -sI -H 'Origin: fishapp://<id>' <url>` and look for `access-control-allow-origin` in the answer.
- A key written in the app's code is in the app's folder for anyone with the app to read; only write one in when the user gives it for this app.
- In your browser it sends for real too, so you can try the app as you build it. A background script does not have it: its own `fetch` already has no cross-origin rules.

```js
const response = await fishpocket.net.fetch('https://api.example.com/v1/quote?symbol=AAPL', {
  headers: { Authorization: `Bearer ${key}` },
});
if (!response.ok) throw new Error(`HTTP ${response.status}`);
const quote = await response.json();
```

## background

A page runs only while it is open and Fish Pocket is on screen. Work that must go on without it (refresh a site every hour and keep what changed, check a price) goes in a background script: `"background": "background.js"` in app.json, with `"permissions": {"background": "…"}`. It runs as long as Fish Pocket runs, on screen or kept running off screen, and again after a relaunch, until it is stopped. While one runs, Fish Pocket keeps itself running off screen, which costs battery: use one only when the app needs it, and do its work at long intervals (minutes or hours, not seconds).

- `background.start()`: asks the user on the app's card the first time, then starts the script: `{running, since, error}`. Running already is fine. Call it from the page when the user turns on what it does, not on opening. Throws `denied` when the user says no.
- `background.stop()`: stops it, from the page or from the script itself. `{running: false}`.
- `background.status()`: `{running, since, error}`: `since` in milliseconds, `error` the last error it hit, if any.

The user sees each running one under the app's 活动 (Activity) tab, and can stop it there or by turning `background` off in the app's ··· menu. A script that has stopped stays stopped: the page shows it with `status` and offers to start it again.

The script is one plain script in JavaScriptCore, not a module and not a page:

- It has `setTimeout`, `setInterval` (a repeating timer waits at least a second), `console`, `fetch` and `fishpocket`. No `import`, DOM, `localStorage`, `XMLHttpRequest`, `WebSocket` or `Audio`; write everything it needs into the one file.
- `fetch(url, {method, headers, body})` reaches any `https` address on the internet (plain `http` only on the local network) with no cross-origin limits, not this phone (`localhost`). `body` is text (`JSON.stringify` it). The response has `ok`, `status`, `headers.get`, `text()` and `json()`, at most 10 MB.
- In `fishpocket` it has what works without a screen: `storage` (but not `onChange`), `agent.run`, `agent.start`, `agent.reply`, `agent.models`, `agent.sessions`, `location.getCurrent`, `location.reverse`, `calendar.getEvents`, `music.*` but `onChange` and `subscribe`, `weather.*`, `background.stop` and `background.status`. `fishpocket.canUse(name)` says so. The permissions are the page's: the user allows them on the page's card, and a call the user has not yet answered fails with `unavailable` (nothing to ask on), so have the page use the capability once before the script needs it.
- It and the page talk through storage: the script writes a key, the open page hears it with `storage.onChange`; the page writes settings, the script reads them when its timer fires.
- What it logs and its errors are in `~/apps/<id>/.background.log`. An error while the script loads stops it (`status` gives it); an error in a timer is logged and the script goes on. Catch your errors in `async` functions and `console.error` them.
- It runs the published copy and starts over on new code when your turn ends. The agent's browser does not run it.

```js
// background.js: fetch a page every hour and keep its title.
async function refresh() {
  try {
    const response = await fetch('https://example.com/');
    const title = (/<title>([^<]*)/.exec(await response.text()) || [])[1] || '';
    await fishpocket.storage.set('latest', { title, at: Date.now() });
  } catch (error) {
    console.error('refresh failed', error);
  }
}
refresh();
setInterval(refresh, 60 * 60 * 1000);
```

## Not in the SDK

- Photos and files: `<input type="file" accept="image/*">` opens the system's picker, no permission needed. Add `capture="environment"` (or `"user"`) to open the system camera directly and take one photo; also no permission, the app gets only the photo the user keeps.
- Notifications, contacts, health and the rest of the phone: not available to an app. Ask the user to have you do it instead.
