import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import test from 'node:test';
import vm from 'node:vm';

const script = new URL('../skills/mini-apps/scripts/check.mjs', import.meta.url).pathname;

function app(files) {
  const folder = path.join(fs.mkdtempSync(path.join(os.tmpdir(), 'mini-apps-')), 'sample');
  for (const [name, text] of Object.entries(files)) {
    fs.mkdirSync(path.dirname(path.join(folder, name)), { recursive: true });
    fs.writeFileSync(path.join(folder, name), text);
  }
  return folder;
}

function check(folder) {
  try {
    return { code: 0, out: execFileSync(process.execPath, [script, folder], { encoding: 'utf8' }) };
  } catch (error) {
    return { code: error.status, out: error.stdout };
  }
}

const manifest = JSON.stringify({ name: '示例', icon: '🧪', color: '#336699' });

test('a React app with TypeScript, CSS, JSON and a second module passes', () => {
  const { code, out } = check(app({
    'app.json': manifest,
    'App.tsx': "import { useState } from 'react';\nimport './a.css';\nimport data from './d.json';\nimport { f } from './lib/f.ts';\nexport default function App() { const [n] = useState<number>(data.n); return <p>{f(n)}</p>; }\n",
    'a.css': 'p{color:red}',
    'd.json': '{"n":1}',
    'lib/f.ts': 'export const f = (n: number): string => String(n);\n',
  }));
  assert.equal(code, 0, out);
  assert.match(out, /OK \(2 modules checked\)/);
  assert.match(out, /fishapp:\/\/sample/);
});

test('syntax errors, missing files, packages and a bad manifest are reported', () => {
  const { code, out } = check(app({
    'app.json': '{"name":"x","icon":"x"}',
    'App.jsx': "import _ from 'lodash';\nimport b from './missing';\nexport default function App() { return <div />; }\n",
  }));
  assert.equal(code, 1);
  assert.match(out, /"icon" should be one emoji/);
  assert.match(out, /"lodash" is not built in/);
  assert.match(out, /"\.\/missing" does not exist \(write the extension\)/);

  const broken = check(app({ 'app.json': manifest, 'App.jsx': 'export default function App() { return <div><span></div>; }\n' }));
  assert.equal(broken.code, 1);
  assert.match(broken.out, /App\.jsx: .*JSX/);
});

test('icon.svg is checked as the app draws it', () => {
  const entry = { 'app.json': manifest, 'App.jsx': 'export default function App() { return <p>x</p>; }\n' };
  const good = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><style>.tab .bg{display:none}</style><rect class="bg" width="24" height="24"/></svg>';
  assert.equal(check(app({ ...entry, 'icon.svg': good })).code, 0);

  const { code, out } = check(app({
    ...entry,
    'icon.svg': '<svg viewBox="0 0 32 24" onload="x()"><script>x()</script><image href="https://example.com/a.png"/></svg>',
    'icon.png': 'x',
  }));
  assert.equal(code, 1);
  assert.match(out, /icon\.svg: its viewBox is 32×24: make it square/);
  assert.match(out, /icon\.svg: has a script/);
  assert.match(out, /icon\.svg: loads something from the network/);
  assert.match(out, /warning: icon\.png: left over/);
  assert.match(check(app({ ...entry, 'icon.svg': '<svg><rect/></svg>' })).out, /needs a square viewBox/);
  assert.match(check(app({ ...entry, 'icon.svg': 'PNG' })).out, /not an SVG/);
});

test('"tabIcon" says the tab bar mark is there, and how its chosen look shows', () => {
  const jsx = { 'App.jsx': 'export default function App() { return <p>x</p>; }\n' };
  const withTab = (tabIcon, svg) => app({ ...jsx, 'app.json': JSON.stringify({ name: '示例', icon: '🧪', tabIcon }), ...(svg ? { 'icon.svg': svg } : {}) });
  const drawn = '<svg viewBox="0 0 24 24"><style>.tab .bg{display:none}</style><rect class="bg" width="24" height="24"/></svg>';
  const plain = '<svg viewBox="0 0 24 24"><rect width="24" height="24"/></svg>';
  assert.equal(check(withTab('tint', drawn)).code, 0);
  assert.equal(check(withTab('color', drawn)).code, 0);
  assert.match(check(withTab('blue', drawn)).out, /"tabIcon" should be "tint" or "color"/);
  assert.match(check(withTab('tint', plain)).out, /icon\.svg: app\.json has "tabIcon" but icon\.svg has no \.tab rules/);
  assert.match(check(withTab('tint')).out, /"tabIcon" needs an icon\.svg/);
  const unsaid = check(withTab(undefined, drawn));
  assert.equal(unsaid.code, 0);
  assert.match(unsaid.out, /warning: icon\.svg draws a \.tab look but app\.json has no "tabIcon"/);
});

test('an app needs an entry with a default export', () => {
  assert.match(check(app({ 'app.json': manifest })).out, /no entry/);
  assert.match(check(app({ 'app.json': manifest, 'App.jsx': 'export function App() { return null; }\n' })).out, /default export/);
});

test('an index.html needs a viewport, and phone-sized layout is checked', () => {
  const page = (head, css = '') => app({
    'app.json': manifest,
    'index.html': `<!doctype html><html><head>${head}<style>${css}</style></head><body><p>hi</p></body></html>`,
  });
  const missing = check(page('<meta charset="utf-8">'));
  assert.equal(missing.code, 1);
  assert.match(missing.out, /index\.html: needs <meta name="viewport"/);

  const fixed = '<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">';
  const ok = check(page(fixed, '.a{width:100%;max-width:640px}.b{min-width:0}.c{width:320px}'));
  assert.equal(ok.code, 0, ok.out);
  assert.doesNotMatch(ok.out, /warning/);

  const wide = check(page(fixed, '.a{min-width: 600px}.b{height:100vh}'));
  assert.equal(wide.code, 0, wide.out);
  assert.match(wide.out, /warning: index\.html: min-width: 600 is wider than some phones/);
  assert.match(wide.out, /warning: index\.html: 100vh/);

  const jsx = check(app({
    'app.json': manifest,
    'App.jsx': "import './s.css';\nexport default function App() { return <div style={{ width: 800 }} />; }\n",
    's.css': 'main{width:120%}',
  }));
  assert.equal(jsx.code, 0, jsx.out);
  assert.match(jsx.out, /warning: App\.jsx: width: 800/);
  assert.doesNotMatch(jsx.out, /s\.css/);
});

const sdk = JSON.parse(fs.readFileSync(new URL('../skills/mini-apps/sdk.json', import.meta.url), 'utf8'));
const withSdk = (extra = {}) => JSON.stringify({ name: '示例', icon: '🧪', sdk: sdk.version, ...extra });

test('SDK use is checked against sdk.json and app.json', () => {
  const ok = check(app({
    'app.json': withSdk({ permissions: { location: '打卡时记下位置' } }),
    'App.jsx': "export default function App() { fishpocket.storage.get('a'); fishpocket.location.getCurrent(); return null; }\n",
  }));
  assert.equal(ok.code, 0, ok.out);

  const { code, out } = check(app({
    'app.json': withSdk({ permissions: { camera: '扫码', compass: 'x', calendar: '' } }),
    'App.jsx': "export default function App() { fishpocket.agent.nope(); fishpocket.location.getCurrent(); navigator.geolocation.getCurrentPosition(() => {}); return null; }\n",
  }));
  assert.equal(code, 1);
  assert.match(out, /fishpocket\.agent\.nope does not exist/);
  assert.match(out, /needs "location" under "permissions"/);
  assert.match(out, /unknown permission "compass"/);
  assert.match(out, /permission "calendar" needs a reason/);
  assert.match(out, /warning: app\.json: "camera" is declared but nothing here uses it/);
});

test('SDK calls through another name still need their permission', () => {
  const aliased = "const fp = window.fishpocket;\nconst { calendar } = fp;\nexport default function App() { fp.location.getCurrent(); calendar.getEvents({ from: 0, to: 1 }); return null; }\n";
  const ok = check(app({
    'app.json': withSdk({ permissions: { location: '打卡时记下位置', calendar: '显示当天的日程' } }),
    'App.jsx': aliased,
  }));
  assert.equal(ok.code, 0, ok.out);
  assert.doesNotMatch(ok.out, /declared but nothing here uses it/);

  const { code, out } = check(app({ 'app.json': withSdk(), 'App.jsx': aliased }));
  assert.equal(code, 1);
  assert.match(out, /fishpocket\.location\.getCurrent needs "location"/);
  assert.match(out, /fishpocket\.calendar\.getEvents needs "calendar"/);
});

test('the SDK version an app asks for is checked', () => {
  const missing = check(app({ 'app.json': manifest, 'App.jsx': "export default function App() { fishpocket.storage.keys(); return null; }\n" }));
  assert.equal(missing.code, 1);
  assert.match(missing.out, /has no "sdk": add "sdk"/);

  const [major] = sdk.version.split('.').map(Number);
  const newer = check(app({ 'app.json': withSdk({ sdk: `${major}.${99}` }), 'App.jsx': 'export default function App() { return null; }\n' }));
  assert.equal(newer.code, 1);
  assert.match(newer.out, /is newer than this Fish Pocket/);

  const images = "export default function App() { fishpocket.agent.run('这是什么', { images: [photo] }); return null; }\n";
  assert.equal(check(app({ 'app.json': withSdk(), 'App.jsx': images })).code, 0);
  const old = check(app({ 'app.json': withSdk({ sdk: '1.0' }), 'App.jsx': images }));
  assert.equal(old.code, 1);
  assert.match(old.out, /images for fishpocket\.agent need SDK 1\.1/);

  const model = "export default function App() { fishpocket.agent.start('记一笔', { model: 'fish-pocket/flash', effort: 'low' }); return null; }\n";
  assert.equal(check(app({ 'app.json': withSdk(), 'App.jsx': model })).code, 0);
  const oldModel = check(app({ 'app.json': withSdk({ sdk: '1.0' }), 'App.jsx': model }));
  assert.equal(oldModel.code, 1);
  assert.match(oldModel.out, /model and effort for fishpocket\.agent need SDK 1\.1/);

  const broken = check(app({ 'app.json': withSdk({ sdk: 'latest' }), 'App.jsx': 'export default function App() { return null; }\n' }));
  assert.match(broken.out, /"sdk" should be a version like/);
});

test('a background script is checked as the plain script it runs as', () => {
  const manifest = (extra = {}) => withSdk({ background: 'background.js', permissions: { background: '每小时刷新一次' }, ...extra });
  const viewport = '<meta name="viewport" content="width=device-width, initial-scale=1">';
  const page = `${viewport}<script>fishpocket.background.start();</script>\n`;
  const work = "setInterval(async () => {\n  const response = await fetch('https://example.com/');\n  await fishpocket.storage.set('page', await response.text());\n}, 3600000);\n";
  const ok = check(app({ 'app.json': manifest(), 'index.html': page, 'background.js': work }));
  assert.equal(ok.code, 0, ok.out);
  assert.doesNotMatch(ok.out, /warning/);

  const module = check(app({ 'app.json': manifest(), 'index.html': page, 'background.js': "import x from './x.js';\n" }));
  assert.match(module.out, /no import or export/);
  const pageOnly = check(app({ 'app.json': manifest(), 'index.html': page, 'background.js': "fishpocket.vibrate.short();\ndocument.title = 'x';\n" }));
  assert.equal(pageOnly.code, 1);
  assert.match(pageOnly.out, /fishpocket\.vibrate\.short does not work in a background script/);
  assert.match(pageOnly.out, /document is not there in a background script/);
  const undeclared = check(app({ 'app.json': manifest({ permissions: {} }), 'index.html': page, 'background.js': work }));
  assert.match(undeclared.out, /needs "background" under "permissions"/);
  const missing = check(app({ 'app.json': manifest({ background: 'nope.js' }), 'index.html': page }));
  assert.match(missing.out, /"background": "nope\.js" does not exist/);
  const unstarted = check(app({ 'app.json': manifest(), 'index.html': `${viewport}<p>hi</p>\n`, 'background.js': work }));
  assert.match(unstarted.out, /warning: nothing starts the background script/);
});

// The background script's world (SDK/miniapp-background.js, then the SDK), against a stand-in for
// the app's side: timers kept here to fire by hand, fetch answered at once.
function loadBackground(reply = () => ({ value: null })) {
  const read = (name) => fs.readFileSync(new URL(`../../app/DshIOS/MiniApps/SDK/${name}`, import.meta.url), 'utf8');
  const timers = new Map();
  const logs = [];
  const calls = [];
  const fetches = [];
  const context = vm.createContext({ JSON, Promise, Object, Error, TypeError, String, Array, Number, Date, Math, isFinite });
  const methods = Object.fromEntries(Object.entries(sdk.methods).map(([name, entry]) => [name, { available: !!entry.inBackground && !entry.permission }]));
  context.__fishpocketBoot = { version: sdk.version, methods, geolocation: false };
  context.__fishpocketNative = {
    language: 'zh-Hans',
    post(method, args, id) {
      calls.push({ method, args: JSON.parse(args) });
      Promise.resolve().then(() => context.__fishpocketReply(id, JSON.stringify(reply(method, JSON.parse(args)))));
    },
    timer(id, ms, repeats) { timers.set(id, { ms, repeats }); },
    clear(id) { timers.delete(id); },
    log(level, text) { logs.push([level, text]); },
    fetch(id, url, method, headers, body) {
      fetches.push({ url, method, headers: JSON.parse(headers), body });
      context.__fishpocketFetched(id, JSON.stringify({ status: 200, statusText: 'OK', url, headers: { 'content-type': 'application/json' }, body: '{"ok":true}' }));
    },
  };
  vm.runInContext(read('miniapp-background.js'), context);
  vm.runInContext(read('miniapp-sdk.js'), context);
  vm.runInContext('delete globalThis.webkit; delete globalThis.__fishpocketNative;', context);
  const fire = (id) => {
    const timer = timers.get(id);
    if (timer && !timer.repeats) timers.delete(id);
    context.__fishpocketFire(id);
  };
  return { run: (code) => vm.runInContext(code, context), timers, logs, calls, fetches, fire };
}

test('a background script has timers, fetch, console and the SDK', async () => {
  const stored = {};
  const world = loadBackground((method, args) => {
    if (method === 'storage.set') { stored[args.key] = args.json; return { value: null }; }
    return { error: { code: 'unavailable', message: 'needs the page' } };
  });
  assert.equal(world.run("fishpocket.canUse('storage.set')"), true);
  assert.equal(world.run("fishpocket.canUse('vibrate.short')"), false);
  assert.equal(world.run('typeof window.fishpocket.background.stop'), 'function');

  const interval = world.run("var n = 0; setInterval(async function () { n++; await fishpocket.storage.set('n', n); }, 5000)");
  assert.deepEqual(world.timers.get(interval), { ms: 5000, repeats: true });
  world.fire(interval);
  world.fire(interval);
  await new Promise((resolve) => setImmediate(resolve));
  assert.equal(stored.n, '2');
  world.run(`clearInterval(${interval})`);
  assert.equal(world.timers.has(interval), false);

  const once = world.run("setTimeout(function (word) { console.log('said', word, { a: 1 }); }, 10, 'hi')");
  world.fire(once);
  assert.equal(world.timers.has(once), false);
  assert.deepEqual(world.logs.at(-1), ['log', 'said hi {"a":1}']);

  // A rejected promise from a timer's function is logged, not lost.
  const failing = world.run("setTimeout(async function () { await fishpocket.vibrate.short(); }, 0)");
  world.fire(failing);
  await new Promise((resolve) => setImmediate(resolve));
  assert.equal(world.logs.at(-1)[0], 'error');
  assert.match(world.logs.at(-1)[1], /needs the page/);

  const fetched = await world.run("fetch('https://example.com/x', { method: 'post', headers: { 'X-Key': 'v' }, body: '{}' }).then(function (r) { return r.json().then(function (body) { return { ok: r.ok, type: r.headers.get('Content-Type'), body: body }; }); })");
  assert.deepEqual(JSON.parse(JSON.stringify(fetched)), { ok: true, type: 'application/json', body: { ok: true } });
  assert.deepEqual(world.fetches.at(-1), { url: 'https://example.com/x', method: 'POST', headers: { 'x-key': 'v' }, body: '{}' });
  await assert.rejects(world.run("fetch('https://example.com/', { method: 'POST', body: { a: 1 } })"), /sends text/);
});

// The script the app puts into every page, run against a stand-in for the app's message handler.
function loadSdk({ preview = false, reply } = {}) {
  const source = fs.readFileSync(new URL('../../app/DshIOS/MiniApps/SDK/miniapp-sdk.js', import.meta.url), 'utf8');
  const calls = [];
  const methods = Object.fromEntries(Object.entries(sdk.methods).map(([name, entry]) => [name, { available: entry.kind === undefined || !preview }]));
  const window = {
    __fishpocketBoot: { version: sdk.version, methods, geolocation: true },
    webkit: { messageHandlers: { fishpocket: { postMessage(message) {
      calls.push({ method: message.method, args: JSON.parse(message.args) });
      return Promise.resolve(JSON.stringify(reply ? reply(message.method, JSON.parse(message.args)) : { value: null }));
    } } } },
  };
  const navigator = { geolocation: { getCurrentPosition() { throw new Error('the real one'); } } };
  const context = vm.createContext({ window, navigator, setTimeout, Date, Math, JSON, Promise, Object, Error, TypeError, String, isFinite,
    URL, Headers, Request, Response, Uint8Array, btoa, atob, DOMException });
  vm.runInContext(source, context);
  return { fishpocket: window.fishpocket, window, navigator, calls };
}

test('the injected SDK offers exactly the methods sdk.json lists', () => {
  const { fishpocket } = loadSdk();
  const offered = [];
  const walk = (object, prefix) => {
    for (const [name, value] of Object.entries(object)) {
      if (typeof value === 'function') { if (prefix) offered.push(`${prefix}${name}`); }
      else if (value && typeof value === 'object') { assert.ok(Object.isFrozen(value), `${prefix}${name} is not frozen`); walk(value, `${prefix}${name}.`); }
    }
  };
  walk(fishpocket, '');
  assert.deepEqual(offered.sort(), Object.keys(sdk.methods).sort());
  assert.equal(fishpocket.version, sdk.version);
  assert.equal(fishpocket.canUse('storage.get'), true);
  assert.equal(fishpocket.canUse('nothing.here'), false);
  assert.ok(Object.isFrozen(fishpocket));
});

test('SDK calls cross as JSON text and errors keep their code', async () => {
  const stored = {};
  const { fishpocket, calls, navigator } = loadSdk({
    reply(method, args) {
      if (method === 'storage.set') { stored[args.key] = args.json; return { value: null }; }
      if (method === 'storage.get') return { value: JSON.parse(stored[args.key] ?? 'null') };
      if (method === 'location.getCurrent') return { error: { code: 'denied', message: 'no' } };
      return { value: { session: 's1', reply: 'done' } };
    },
  });
  await fishpocket.storage.set('notes', { list: [1, 2.5, 'x'], ok: true });
  assert.equal(stored.notes, '{"list":[1,2.5,"x"],"ok":true}');
  assert.deepEqual(await fishpocket.storage.get('notes'), { list: [1, 2.5, 'x'], ok: true });
  await assert.rejects(fishpocket.storage.set('', 1), (error) => error.code === 'invalid-argument');
  await assert.rejects(fishpocket.storage.set('a', undefined), (error) => error.code === 'invalid-argument');
  await assert.rejects(fishpocket.location.getCurrent(), (error) => error.name === 'FishPocketError' && error.code === 'denied' && error instanceof fishpocket.FishPocketError);
  await fishpocket.calendar.addEvent({ title: 'x', start: new Date(Date.UTC(2026, 0, 1)) });
  assert.equal(calls.at(-1).args.start, Date.UTC(2026, 0, 1) / 1000);
  assert.deepEqual(await fishpocket.agent.run('hi', { session: 's1' }), { session: 's1', reply: 'done' });
  assert.equal(calls.at(-1).args.session, 's1');

  // The web's own position goes through the SDK, and so through the app's card.
  const failure = await new Promise((resolve) => navigator.geolocation.getCurrentPosition(() => resolve(null), resolve));
  assert.equal(failure.code, 1);
  assert.equal(calls.at(-1).method, 'location.getCurrent');
});

test('net.fetch sends the request as given and answers with a Response', async () => {
  const base64 = (text) => Buffer.from(text).toString('base64');
  let answer = null;
  const { fishpocket, calls } = loadSdk({ reply: (method) => (method === 'net.fetch' ? answer : { value: null }) });

  answer = { value: { status: 201, statusText: 'Created', url: 'https://api.example.com/v1/x?q=1', redirected: true,
    headers: { 'content-type': 'application/json' }, body: base64('{"ok":true}') } };
  const response = await fishpocket.net.fetch('https://api.example.com/v1/x?q=1', { method: 'post', headers: { Authorization: 'Bearer k', Cookie: 'a=1' }, body: '{"a":1}' });
  assert.deepEqual(calls.at(-1), { method: 'net.fetch', args: {
    url: 'https://api.example.com/v1/x?q=1', method: 'POST',
    headers: { authorization: 'Bearer k', cookie: 'a=1', 'content-type': 'text/plain;charset=UTF-8' }, body: base64('{"a":1}') } });
  assert.equal(response.status, 201);
  assert.equal(response.ok, true);
  assert.equal(response.url, 'https://api.example.com/v1/x?q=1');
  assert.equal(response.redirected, true);
  assert.equal(response.headers.get('Content-Type'), 'application/json');
  assert.deepEqual(await response.json(), { ok: true });

  // Bytes go out and come back as they are; a GET has no body.
  answer = { value: { status: 200, url: 'https://x.example/', headers: {}, body: Buffer.from([0, 255, 7]).toString('base64') } };
  const bytes = await fishpocket.net.fetch('https://x.example/', { method: 'PUT', body: new Uint8Array([1, 2, 254]) });
  assert.equal(calls.at(-1).args.body, Buffer.from([1, 2, 254]).toString('base64'));
  assert.deepEqual([...new Uint8Array(await bytes.arrayBuffer())], [0, 255, 7]);
  await fishpocket.net.fetch(new URL('https://x.example/a b'));
  assert.deepEqual(calls.at(-1).args, { url: 'https://x.example/a%20b', method: 'GET', headers: {} });

  answer = { value: { status: 204, url: 'https://x.example/', headers: {}, body: '' } };
  assert.equal((await fishpocket.net.fetch('https://x.example/', { method: 'DELETE' })).status, 204);

  await assert.rejects(fishpocket.net.fetch('/relative'), (error) => error.code === 'invalid-argument');
  await assert.rejects(fishpocket.net.fetch('https://x.example/', { body: 'x' }), TypeError);
  const controller = new AbortController();
  controller.abort();
  await assert.rejects(fishpocket.net.fetch('https://x.example/', { signal: controller.signal }), (error) => error.name === 'AbortError');
  answer = { error: { code: 'network', message: 'offline' } };
  await assert.rejects(fishpocket.net.fetch('https://x.example/'), (error) => error.code === 'network');
});

test('storage.onChange hears what the app pushes, until unsubscribed', () => {
  const { fishpocket, window } = loadSdk();
  const heard = [];
  const stop = fishpocket.storage.onChange((change) => heard.push(change));
  window.__fishpocketEmit('storage.change', { key: 'a', value: 1 });
  stop();
  window.__fishpocketEmit('storage.change', { key: 'a', value: 2 });
  assert.deepEqual(heard, [{ key: 'a', value: 1 }]);
});

test('references/sdk.md describes every method and permission in sdk.json', () => {
  const skill = fs.readFileSync(new URL('../skills/mini-apps/SKILL.md', import.meta.url), 'utf8');
  const reference = fs.readFileSync(new URL('../skills/mini-apps/references/sdk.md', import.meta.url), 'utf8');
  assert.match(skill, /references\/sdk\.md/);
  for (const name of Object.keys(sdk.methods)) assert.ok(reference.includes(`${name}(`), `${name} is not in references/sdk.md`);
  for (const permission of sdk.permissions) assert.ok(reference.includes(`\`${permission}\``), `${permission} is not in references/sdk.md`);
  assert.ok(reference.includes(`"sdk": "${sdk.version}"`));
});

test('the bundled examples pass the checker', () => {
  const examples = new URL('../../app/DshIOS/MiniApps/MiniAppExamples/', import.meta.url).pathname;
  for (const id of fs.readdirSync(examples)) {
    const output = execFileSync(process.execPath, [script, path.join(examples, id)], { encoding: 'utf8' });
    assert.match(output, new RegExp(`^${id}: OK`, 'm'));
  }
});
