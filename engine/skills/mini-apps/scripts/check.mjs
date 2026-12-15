#!/usr/bin/env node
// Checks a mini app the way the app will load it: app.json, the entry, every
// module compiled with the same Sucrase the app runs, every import resolved,
// and its use of the SDK (`fishpocket.*`) against ../sdk.json: methods that
// exist, the SDK version they need, and the permissions they need declared.
// The background script (app.json "background") is checked as the plain script
// it runs as, with the methods sdk.json marks `inBackground`.
// It cannot render the app: what it passes may still fail at run time.
//
// usage: node check.mjs <id or folder>
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import vm from 'node:vm';
import { fileURLToPath } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));
// In the app the bundle is /opt/dsh; in the repository, the committed runtime.
const compilers = ['/opt/dsh/miniapp-sucrase.js', path.join(here, '../../../../app/DshIOS/MiniApps/Runtime/miniapp-sucrase.js')];
const builtIn = new Set(['react', 'react-dom', 'react-dom/client', 'react/jsx-runtime', 'react/jsx-dev-runtime']);
const sdk = JSON.parse(fs.readFileSync(path.join(here, '../sdk.json'), 'utf8'));
const modules = new Set(['.js', '.jsx', '.ts', '.tsx', '.mjs']);

const arg = process.argv[2];
if (!arg) {
  console.error('usage: node check.mjs <id or folder>');
  process.exit(2);
}
const folder = path.resolve(arg.includes('/') ? arg.replace(/^~(?=\/)/, os.homedir()) : path.join(os.homedir(), 'apps', arg));
const problems = [];
const problem = (file, message) => problems.push(`${file ? path.relative(folder, file) + ': ' : ''}${message}`);
const warnings = [];
// Every script the page runs, for what it uses of the SDK.
const sources = [];

const sucrase = (() => {
  const file = compilers.find((candidate) => fs.existsSync(candidate));
  if (!file) return null;
  const context = vm.createContext({});
  vm.runInContext(fs.readFileSync(file, 'utf8'), context);
  return context.sucrase;
})();

if (!fs.existsSync(folder)) {
  console.error(`no app at ${folder}`);
  process.exit(1);
}
const id = path.basename(folder);
if (!/^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$/.test(id)) problem(null, `folder name "${id}" must be lower-case letters, digits and hyphens`);

const manifest = path.join(folder, 'app.json');
let declaredSdk = null;
let declaredPermissions = {};
let background = null;
// app.json "tabIcon": icon.svg has a tab bar mark, coloured by the tab bar ("tint"), or in its own
// colours when chosen ("color").
let tabIcon;
try {
  const json = JSON.parse(fs.readFileSync(manifest, 'utf8'));
  tabIcon = json.tabIcon;
  if (tabIcon !== undefined && tabIcon !== 'tint' && tabIcon !== 'color') problem(manifest, '"tabIcon" should be "tint" or "color"');
  if (json.sdk !== undefined) {
    const wanted = typeof json.sdk === 'string' ? version(json.sdk) : null;
    if (!wanted) problem(manifest, `"sdk" should be a version like "${sdk.version}"`);
    else if (wanted.major !== version(sdk.version).major || compare(wanted, version(sdk.version)) > 0) {
      problem(manifest, `"sdk": "${json.sdk}" is newer than this Fish Pocket (SDK ${sdk.version}): the app would not open`);
    } else declaredSdk = wanted;
  }
  if (json.permissions !== undefined) {
    if (typeof json.permissions !== 'object' || !json.permissions || Array.isArray(json.permissions)) {
      problem(manifest, '"permissions" should be an object: {"location": "why the app needs it"}');
    } else {
      declaredPermissions = json.permissions;
      for (const [name, reason] of Object.entries(json.permissions)) {
        if (!sdk.permissions.includes(name)) problem(manifest, `unknown permission "${name}" (there are: ${sdk.permissions.join(', ')})`);
        const reasons = typeof reason === 'object' && reason ? Object.values(reason) : [reason];
        if (!reasons.length || reasons.some((text) => typeof text !== 'string' || !text.trim())) {
          problem(manifest, `permission "${name}" needs a reason: the user reads it before allowing`);
        }
      }
    }
  }
  if (json.background !== undefined) {
    const name = json.background;
    if (typeof name !== 'string' || !name.endsWith('.js') || name.startsWith('/') || name.split('/').some((part) => !part || part.startsWith('.'))) {
      problem(manifest, '"background" should be the path of a .js file in the app\'s folder, like "background.js"');
    } else if (!fs.existsSync(path.join(folder, name))) {
      problem(manifest, `"background": "${name}" does not exist`);
    } else {
      background = path.join(folder, name);
    }
  }
  // A name, or names by language ({"zh-Hans": …, "en": …}): the app's own examples use those.
  const names = typeof json.name === 'object' && json.name ? Object.values(json.name) : [json.name];
  if (!names.length || names.some((name) => typeof name !== 'string' || !name.trim())) problem(manifest, '"name" is missing');
  if (typeof json.icon !== 'string' || !/\p{Extended_Pictographic}/u.test(json.icon)) problem(manifest, '"icon" should be one emoji');
  if (json.color !== undefined && !/^#[0-9a-fA-F]{6}$/.test(json.color)) problem(manifest, '"color" should be #RRGGBB');
} catch (error) {
  problem(manifest, fs.existsSync(manifest) ? `not valid JSON: ${error.message}` : 'missing');
}

// icon.svg: drawn by the app in a page with no scripts and no network, at most 256 KB (MiniAppIconArt.swift).
const iconSvg = path.join(folder, 'icon.svg');
if (fs.existsSync(iconSvg)) {
  const svg = fs.readFileSync(iconSvg, 'utf8');
  if (fs.statSync(iconSvg).size > 256 * 1024) problem(iconSvg, 'larger than 256 KB: the app does not draw it');
  if (!/<svg[\s>]/i.test(svg)) problem(iconSvg, 'not an SVG: it should start with <svg');
  const box = svg.match(/<svg\b[^>]*\bviewBox=["']\s*([-\d.e]+)[\s,]+([-\d.e]+)[\s,]+([-\d.e]+)[\s,]+([-\d.e]+)\s*["']/i);
  if (!box) problem(iconSvg, 'needs a square viewBox on <svg>, like viewBox="0 0 24 24"');
  else if (Math.abs(Number(box[3]) - Number(box[4])) > 1e-6) problem(iconSvg, `its viewBox is ${box[3]}×${box[4]}: make it square`);
  if (/<script\b|\son[a-z]+\s*=/i.test(svg)) problem(iconSvg, 'has a script: nothing runs when the icon is drawn');
  if (/(?:href\s*=\s*["']|url\(\s*["']?|@import\s+["']?)(?:https?:)?\/\//i.test(svg)) {
    problem(iconSvg, 'loads something from the network: nothing is loaded when the icon is drawn; put it in the SVG');
  }
  if (fs.existsSync(path.join(folder, 'icon.png'))) warnings.push('icon.png: left over, icon.svg is the icon; delete icon.png');
  const tabRules = /\.tab\b/.test(svg);
  if (tabIcon !== undefined && !tabRules) problem(iconSvg, 'app.json has "tabIcon" but icon.svg has no .tab rules: write its tab bar look');
  if (tabIcon === undefined && tabRules) warnings.push('icon.svg draws a .tab look but app.json has no "tabIcon": the tab bar shows the default mark');
} else if (tabIcon !== undefined) {
  problem(manifest, '"tabIcon" needs an icon.svg to draw the mark from');
}

const entries = ['index.html', 'App.jsx', 'App.tsx', 'App.js', 'App.ts'].map((name) => path.join(folder, name)).filter((file) => fs.existsSync(file));
if (entries.length === 0) problem(null, 'no entry: write App.jsx (or App.tsx), or index.html');

// Follow the module graph from the entry: what the page will actually load.
const seen = new Set();
const queue = [];
const entry = entries[0];
if (entry?.endsWith('.html')) {
  const html = fs.readFileSync(entry, 'utf8');
  for (const match of html.matchAll(/<script\b[^>]*\bsrc=["']([^"']+)["']/gi)) {
    if (!/^[a-z]+:|^\/\//i.test(match[1])) queue.push(path.resolve(folder, match[1].replace(/^\//, '')));
  }
  const inline = [...html.matchAll(/<script\b[^>]*type=["']module["'][^>]*>([\s\S]*?)<\/script>/gi)].map((match) => match[1]);
  inline.forEach((code, index) => check(code, `${path.basename(entry)} (inline module ${index + 1})`, entry));
  for (const match of html.matchAll(/<script\b(?![^>]*\bsrc=)[^>]*>([\s\S]*?)<\/script>/gi)) sources.push({ file: entry, code: match[1] });
} else if (entry) {
  queue.push(entry);
  const source = fs.readFileSync(entry, 'utf8');
  if (!/export\s+default\b/.test(source)) problem(entry, 'needs a default export: the component to render');
}

while (queue.length) {
  const file = queue.shift();
  if (seen.has(file)) continue;
  seen.add(file);
  if (!fs.existsSync(file)) continue;
  if (modules.has(path.extname(file))) check(fs.readFileSync(file, 'utf8'), path.basename(file), file);
}

function check(source, name, file) {
  const ext = path.extname(file);
  if (ext !== '.html') sources.push({ file, code: source });
  let code = source;
  if (sucrase && !file.endsWith('.min.js') && ext !== '.mjs' && ext !== '.html') {
    try {
      code = sucrase.transform(source, {
        transforms: ext === '.ts' || ext === '.tsx' ? ['jsx', 'typescript'] : ['jsx'],
        jsxRuntime: 'automatic', production: true, filePath: name,
      }).code;
    } catch (error) {
      problem(file, error.message);
      return;
    }
  }
  // Syntax of the compiled module: as CommonJS, which a plain script can parse.
  if (sucrase) {
    try {
      new vm.Script(sucrase.transform(code, { transforms: ['imports'] }).code, { filename: name });
    } catch (error) {
      problem(file, `${error.name}: ${error.message}`);
    }
  }
  const imports = [...code.matchAll(/(?:\bimport\s*(?:[\w*{}\s,$]+\s*from\s*)?|\bexport\s*[\w*{}\s,$]+\s*from\s*|\bimport\s*\(\s*)(["'])([^"']+)\1/g)].map((match) => match[2]);
  for (const spec of imports) {
    if (/^https?:\/\//.test(spec)) continue;
    if (spec.startsWith('.') || spec.startsWith('/')) {
      const target = spec.startsWith('/') ? path.join(folder, spec) : path.resolve(path.dirname(file), spec);
      if (!target.startsWith(folder + path.sep)) problem(file, `"${spec}" is outside the app's folder`);
      else if (!fs.existsSync(target)) problem(file, `"${spec}" does not exist${path.extname(spec) ? '' : ' (write the extension)'}`);
      else queue.push(target);
    } else if (!builtIn.has(spec)) {
      problem(file, `"${spec}" is not built in: use a full URL (https://esm.sh/${spec}) or write it yourself`);
    }
  }
}

if (background) checkBackground(background);
checkSdk();
checkLayout();

// The page is a phone screen. Without a viewport WebKit lays it out 980 wide and shrinks it;
// a fixed width past a phone's, or 100vh, are what usually spill over or hide under the keyboard.
function checkLayout() {
  if (entry?.endsWith('.html')) {
    const html = fs.readFileSync(entry, 'utf8');
    const viewport = /<meta\b[^>]*\bname=["']viewport["'][^>]*>/i.exec(html)?.[0] ?? '';
    if (!/width\s*=\s*device-width/i.test(viewport)) {
      problem(entry, 'needs <meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover"> in <head>, or the phone shows it shrunk to fit');
    }
  }
  const styled = [entry, ...seen].filter((file) => file && /\.(html|css|jsx?|tsx?|mjs)$/.test(file) && fs.existsSync(file));
  for (const file of new Set(styled)) {
    const text = fs.readFileSync(file, 'utf8').replace(/\/\*[\s\S]*?\*\//g, '');
    const wide = [...text.matchAll(/(?<![-\w])(min-width|minWidth|width)\s*:\s*['"]?(\d{3,})(?:px)?(?![\d%.\w])/g)].find((match) => Number(match[2]) > 360);
    if (wide) warnings.push(`${path.relative(folder, file)}: ${wide[1]}: ${wide[2]} is wider than some phones (360 to 430 points): unless a parent clips it (overflow: hidden), use %, flex or max-width so nothing runs off the side`);
    if (/\b100vh\b/.test(text)) warnings.push(`${path.relative(folder, file)}: 100vh is taller than the page when the keyboard is up; use 100dvh`);
  }
}

// The background script: one plain script in JavaScriptCore, no page around it.
function checkBackground(file) {
  const source = fs.readFileSync(file, 'utf8');
  sources.push({ file, code: source, background: true });
  try {
    new vm.Script(source, { filename: path.basename(file) });
  } catch (error) {
    problem(file, /import|export/.test(error.message)
      ? 'a background script is one plain script: no import or export (put what it needs in the file)'
      : `${error.name}: ${error.message}`);
  }
  const text = source.replace(/\/\*[\s\S]*?\*\//g, '').replace(/(^|[^:])\/\/.*$/gm, '$1');
  for (const [pattern, what] of [[/\bdocument\s*\./, 'document'], [/\blocalStorage\b/, 'localStorage'], [/\bsessionStorage\b/, 'sessionStorage'],
    [/\bindexedDB\b/, 'indexedDB'], [/\bXMLHttpRequest\b/, 'XMLHttpRequest'], [/\bnavigator\s*\.\s*geolocation\b/, 'navigator.geolocation'], [/\bnew\s+(Audio|Worker|WebSocket)\b/, 'Audio, Worker and WebSocket']]) {
    if (pattern.test(text)) problem(file, `${what} is not there in a background script: it has timers, fetch, console and fishpocket (storage for what it keeps)`);
  }
}

function version(text) {
  const match = /^(\d+)(?:\.(\d+))?$/.exec(String(text).trim());
  return match ? { major: Number(match[1]), minor: Number(match[2] ?? 0) } : null;
}

function compare(a, b) {
  return a.major - b.major || a.minor - b.minor;
}

// What the scripts call of `fishpocket`, against the catalog and app.json.
function checkSdk() {
  const used = new Map();
  const usedInBackground = new Map();
  let startedOnPage = false;
  const needs = new Map();
  const need = (permission, what, file) => { if (!needs.has(permission)) needs.set(permission, { what, file }); };
  for (const { file, code, background: inBackground } of sources) {
    const text = code.replace(/\/\*[\s\S]*?\*\//g, '').replace(/(^|[^:])\/\/.*$/gm, '$1');
    for (const match of text.matchAll(/\bfishpocket\s*\.\s*([A-Za-z_$][\w$]*)\s*\.\s*([A-Za-z_$][\w$]*)(?:\s*\.\s*([A-Za-z_$][\w$]*))?/g)) {
      // `music.catalog.search` is three deep; `music.catalog` alone is the group, not a method.
      const three = match[3] && `${match[1]}.${match[2]}.${match[3]}`;
      const name = three && (sdk.methods[three] || !sdk.methods[`${match[1]}.${match[2]}`]) ? three : `${match[1]}.${match[2]}`;
      if (!used.has(name)) used.set(name, file);
      if (inBackground && !usedInBackground.has(name)) usedInBackground.set(name, file);
      if (!inBackground) startedOnPage ||= name === 'background.start';
    }
    // The same calls through another name (`const fp = window.fishpocket`, `const { calendar } =
    // fishpocket`). Only for what needs a permission: missing it, the app fails when it runs.
    for (const [name, method] of Object.entries(sdk.methods)) {
      if (!method.permission) continue;
      const [space, call] = name.split('.').slice(-2);
      if (new RegExp(`\\b${space}\\s*\\.\\s*${call}\\b`).test(text)) need(method.permission, `fishpocket.${name}`, file);
    }
    // Options a method gained later (`agent.run(prompt, {images})`): an older Fish Pocket ignores them.
    if (/\bagent\s*\.\s*(run|start)\b/.test(text) && /\bimages\s*[:,}]/.test(text)) {
      const since = version(sdk.options['agent.run({images})'].since);
      if (declaredSdk && compare(since, declaredSdk) > 0) problem(file, `images for fishpocket.agent need SDK ${since.major}.${since.minor}, but app.json says "sdk": "${declaredSdk.major}.${declaredSdk.minor}"`);
    }
    if (/\bagent\s*\.\s*(run|start)\b/.test(text) && /\b(model|effort)\s*[:,}]/.test(text)) {
      const since = version(sdk.options['agent.run({model, effort})'].since);
      if (declaredSdk && compare(since, declaredSdk) > 0) problem(file, `model and effort for fishpocket.agent need SDK ${since.major}.${since.minor}, but app.json says "sdk": "${declaredSdk.major}.${declaredSdk.minor}"`);
    }
    if (/\bnavigator\s*\.\s*geolocation\b/.test(text)) need(sdk.web['navigator.geolocation'].permission, 'navigator.geolocation', file);
    // getUserMedia: `audio:` asks for the microphone, `video:` (or neither, seen here) the camera.
    if (/\bgetUserMedia\b/.test(text)) {
      const audio = /\baudio\s*:\s*(true|\{)/.test(text);
      const video = /\bvideo\s*:\s*(true|\{)/.test(text);
      if (audio) need(sdk.web['getUserMedia({audio})'].permission, 'getUserMedia with audio', file);
      if (video || !audio) need(sdk.web['getUserMedia({video})'].permission, 'getUserMedia with video', file);
    }
  }
  for (const [name, file] of used) {
    const method = sdk.methods[name];
    if (!method) {
      problem(file, `fishpocket.${name} does not exist (see references/sdk.md)`);
      continue;
    }
    const since = version(method.since);
    if (declaredSdk && compare(since, declaredSdk) > 0) problem(file, `fishpocket.${name} needs SDK ${method.since}, but app.json says "sdk": "${declaredSdk.major}.${declaredSdk.minor}"`);
    if (method.permission) need(method.permission, `fishpocket.${name}`, file);
  }
  for (const [name, file] of usedInBackground) {
    const method = sdk.methods[name];
    if (method && !method.inBackground) problem(file, `fishpocket.${name} does not work in a background script: it needs the page (see references/sdk.md)`);
  }
  if (background) {
    need('background', 'the background script', manifest);
    if (!startedOnPage) {
      warnings.push('nothing starts the background script: call fishpocket.background.start() from the page, when the user turns on what it does');
    }
  }
  if (used.size && !declaredSdk && !problems.some((line) => line.includes('"sdk"'))) {
    problem(manifest, `uses the SDK but has no "sdk": add "sdk": "${sdk.version}"`);
  }
  for (const [permission, { what, file }] of needs) {
    if (!(permission in declaredPermissions)) problem(file, `${what} needs "${permission}" under "permissions" in app.json, with the reason the user will read`);
  }
  for (const permission of Object.keys(declaredPermissions)) {
    if (sdk.permissions.includes(permission) && !needs.has(permission)) {
      warnings.push(`app.json: "${permission}" is declared but nothing here uses it; remove it unless it is used where this check cannot see`);
    }
  }
}

if (!sucrase) console.log('note: the compiler was not found, so JSX and TypeScript were not compiled');
for (const line of warnings) console.log(`warning: ${line}`);
if (problems.length) {
  console.log(`${problems.length} problem${problems.length > 1 ? 's' : ''} in ${id}:`);
  for (const line of problems) console.log(`- ${line}`);
  process.exit(1);
}
const checked = [...seen].filter((file) => modules.has(path.extname(file))).length;
console.log(`${id}: OK (${checked} module${checked === 1 ? '' : 's'} checked). Open it with [name](fishapp://${id}).`);
