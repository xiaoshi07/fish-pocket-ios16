// The desk-pet command and its skill. The skill tells the agent which KuroCat features this app
// draws, so it must match the renderer the app bundles (app/DshIOS/KuroWorkshopRenderer, vendored
// by scripts/update-kurocat.sh).
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import vm from 'node:vm';
import { KEYBOARD_LIMIT, runDeskPet, SKIN_LIMIT, USAGE } from '../runtime/desk-pet.mjs';

const skillDir = new URL('../skills/desk-pet/', import.meta.url);
const skill = fs.readFileSync(new URL('SKILL.md', skillDir), 'utf8');
const rendererDir = new URL('../../app/DshIOS/KuroWorkshopRenderer/', import.meta.url);

function bundledSpec() {
  const window = {};
  vm.runInNewContext(fs.readFileSync(new URL('spec.js', rendererDir), 'utf8'), { window });
  return window.KuroSpec;
}

test('has the frontmatter the skill catalog needs', () => {
  const [, frontmatter] = /^---\n([\s\S]*?)\n---\n/.exec(skill);
  assert.match(frontmatter, /^name: desk-pet$/m);
  const description = /^description: (.+)$/m.exec(frontmatter)[1];
  assert.ok(description.length <= 500);
  assert.match(description, /`desk-pet` command/);
});

test('the supported version the skill states is the one the bundled renderer checks', () => {
  const spec = bundledSpec();
  const [, low, high] = /`formatVersion` (\d+)–(\d+)/.exec(skill);
  assert.deepEqual([Number(low), Number(high)], [1, spec.FORMAT_VERSION_MAX]);
  assert.equal(/up to `minAppVersion` ([\d.]+)/.exec(skill)[1], spec.NEXT_APP_VERSION);
});

test('the render styles the skill rules out are the ones the app refuses', () => {
  const scene = fs.readFileSync(new URL('scene.js', rendererDir), 'utf8');
  const refused = JSON.parse(/(\['beagle'[^\]]*\])\.includes\(raw && raw\.renderStyle\)/.exec(scene)[1].replaceAll("'", '"'));
  const line = skill.split('\n').find(text => text.startsWith('- Not drawn here:')).split('(')[0];
  assert.deepEqual([...line.matchAll(/`"([a-z]+)"`/g)].map(m => m[1]), refused);
});

const updateScript = fs.readFileSync(new URL('../../scripts/update-kurocat.sh', import.meta.url), 'utf8');

test('the bundled format description is the one the update script pins', () => {
  const commit = /^KUROCAT_COMMIT=([0-9a-f]{40})/m.exec(updateScript)[1];
  const copy = fs.readFileSync(new URL('references/skin-format.md', skillDir), 'utf8');
  assert.ok(copy.startsWith(`<!-- Copied by scripts/update-kurocat.sh from chanke17/KuroCat docs/skin-format.en.md at ${commit} `));
});

test('the keyboard description is of the workshop the renderer comes from, with the colors the app checks', () => {
  const commit = /^WORKSHOP_COMMIT=([0-9a-f]{40})/m.exec(updateScript)[1];
  const copy = fs.readFileSync(new URL('references/keyboard-format.md', skillDir), 'utf8');
  assert.ok(copy.startsWith(`<!-- From chanke17/KuroCat-Workshop index.html, the 投稿键盘 section of the workshop's submission guide, at ${commit} `));
  const described = [...copy.matchAll(/^\| `([a-zA-Z]+)` \| (?!yes|no)/gm)].map(m => m[1]).filter(name => name !== 'darkText');
  const renderer = fs.readFileSync(new URL('renderer.js', rendererDir), 'utf8');
  const drawn = [.../KB_THEMES\[id\] = \{([\s\S]*?)\};/.exec(renderer)[1].matchAll(/(\w+): colors\.\w+ \|\|/g)].map(m => m[1]);
  const swift = fs.readFileSync(new URL('../../app/DshIOS/Models/KuroWorkshop.swift', import.meta.url), 'utf8');
  const checked = JSON.parse(/static let colorNames = (\[[^\]]*\])/.exec(swift)[1]);
  assert.equal(drawn.length, 8);
  assert.deepEqual([...described].sort(), [...drawn].sort());
  assert.deepEqual([...checked].sort(), [...drawn].sort());
});

test('the poses the skill offers are the ones the preview takes', () => {
  const swift = fs.readFileSync(new URL('../../app/DshIOS/Models/DeskPetPreviewServer.swift', import.meta.url), 'utf8');
  const poses = JSON.parse(/static let poses = (\[[^\]]*\])/.exec(swift)[1]);
  const line = skill.split('\n').find(text => text.includes('&pose='));
  assert.deepEqual([...line.matchAll(/`&?(?:pose=)?([a-z]+)`/g)].map(m => m[1]).sort(), [...poses].sort());
});

test('every reference the skill points to ships with it, and none is left unmentioned', () => {
  const mentioned = new Set([...skill.matchAll(/`references\/([^`]+)`/g)].map(m => m[1]));
  assert.deepEqual([...mentioned].sort(), fs.readdirSync(new URL('references/', skillDir)).sort());
});

test('the skill shows the command the way it prints its usage', () => {
  for (const line of USAGE.split('\n').filter(text => text.startsWith('desk-pet '))) assert.ok(skill.includes(line), line);
});

function host(replies = {}) {
  const calls = [];
  return {
    calls,
    session: () => 'session-1',
    readFile: async (file, limit) => {
      calls.push(['read', file, limit]);
      if (file === 'cat.kurocat') return '{"formatVersion":1,"name":"Dusk","palette":{"body":"#58476E"}}';
      if (file === 'sakura.kurokb') return '{"formatVersion":1,"name":"Sakura","colors":{}}';
      if (file === 'broken.kurocat') return '{"formatVersion":1,';
      throw new Error(`ENOENT: no such file or directory, open '${file}'`);
    },
    call: async (op, args) => {
      calls.push([op, args]);
      if (replies[op] instanceof Error) throw replies[op];
      return replies[op];
    },
    /** What reached the app. */
    get sent() { return calls.filter(([op]) => op !== 'read'); },
  };
}

test('list shows each pet with its id, kind and which one is selected, and the keyboard', async () => {
  const shell = host({ list: { enabled: false, keyboard: { name: 'Sakura', kind: 'agent', thisConversation: true }, pets: [
    { id: 'kurocat', name: 'KuroCat', kind: 'builtin', inUse: false },
    { id: '1a2b3c4d', name: 'Dusk', kind: 'agent', inUse: true, thisConversation: true },
    { id: '9f8e7d6c', name: 'Mochi', kind: 'workshop', inUse: false },
  ] } });
  const text = await runDeskPet(['list'], shell);
  assert.deepEqual(shell.sent, [['list', { session: 'session-1' }]]);
  assert.equal(text, [
    'kurocat  KuroCat  (built in)',
    '1a2b3c4d  Dusk  (made in a conversation, in this conversation)  <- selected',
    '9f8e7d6c  Mochi  (from the KuroCat workshop)',
    'The desk pet is switched off; desk-pet use ID switches it on.',
    'Keyboard: Sakura  (made in a conversation, in this conversation)',
  ].join('\n'));
  const plain = await runDeskPet(['list'], host({ list: { enabled: true, keyboard: { kind: 'default' }, pets: [] } }));
  assert.equal(plain, 'Keyboard: the default');
});

test('add sends the file and the conversation to the app', async () => {
  const shell = host({ add: { id: '1a2b3c4d', name: 'Dusk', replaced: false } });
  const text = await runDeskPet(['add', 'cat.kurocat'], shell);
  assert.deepEqual(shell.calls[0], ['read', 'cat.kurocat', SKIN_LIMIT]);
  assert.deepEqual(shell.sent, [['add', {
    skin: '{"formatVersion":1,"name":"Dusk","palette":{"body":"#58476E"}}', session: 'session-1',
  }]]);
  assert.match(text, /^Added "Dusk" as 1a2b3c4d\./);
});

test('add --replace names the pet to change, in either spelling', async () => {
  for (const argv of [['add', 'cat.kurocat', '--replace', '1a2b'], ['add', '--replace=1a2b', 'cat.kurocat']]) {
    const shell = host({ add: { id: '1a2b3c4d', name: 'Dusk', replaced: true } });
    assert.match(await runDeskPet(argv, shell), /^Replaced 1a2b3c4d with "Dusk"/);
    assert.equal(shell.sent[0][1].replace, '1a2b');
  }
});

test('a file that is not JSON is refused before the app sees it', async () => {
  const shell = host();
  await assert.rejects(runDeskPet(['add', 'broken.kurocat'], shell), /^Error: broken\.kurocat is not valid JSON: /);
  await assert.rejects(runDeskPet(['keyboard', 'broken.kurocat'], shell), /not valid JSON/);
  assert.deepEqual(shell.sent, []);
});

test("the app's refusal is the command's error", async () => {
  const shell = host({ add: new Error('the app cannot draw this skin: palette.body must be a color') });
  await assert.rejects(runDeskPet(['add', 'cat.kurocat'], shell), /palette\.body must be a color/);
});

test('use switches to the pet by id', async () => {
  const shell = host({ use: { id: 'kurocat', name: 'KuroCat' } });
  assert.equal(await runDeskPet(['use', 'kurocat'], shell), 'The desk pet is now "KuroCat" (kurocat).');
  assert.deepEqual(shell.sent, [['use', { id: 'kurocat' }]]);
});

test('keyboard sends the file and the conversation, or goes back to the default', async () => {
  const shell = host({ keyboard: { name: 'Sakura' } });
  assert.match(await runDeskPet(['keyboard', 'sakura.kurokb'], shell), /^The keyboard is now "Sakura"\./);
  assert.deepEqual(shell.calls[0], ['read', 'sakura.kurokb', KEYBOARD_LIMIT]);
  assert.deepEqual(shell.sent, [['keyboard', { keyboard: '{"formatVersion":1,"name":"Sakura","colors":{}}', session: 'session-1' }]]);

  const back = host({ keyboard: { default: true } });
  assert.match(await runDeskPet(['keyboard', 'default'], back), /^The keyboard is back to the default\./);
  assert.deepEqual(back.sent, [['keyboard', { default: true }]]);

  await assert.rejects(runDeskPet(['keyboard'], host()), /keyboard needs the keyboard file, or default/);
  await assert.rejects(runDeskPet(['keyboard', 'a.kurokb', 'b.kurokb'], host()), /keyboard needs the keyboard file/);
  const refused = host({ keyboard: new Error('the app cannot use this keyboard: colors.wheel is missing') });
  await assert.rejects(runDeskPet(['keyboard', 'sakura.kurokb'], refused), /colors\.wheel is missing/);
});

test('no arguments or --help prints the usage; a wrong call prints it with the error', async () => {
  assert.equal(await runDeskPet([], host()), USAGE);
  assert.equal(await runDeskPet(['add', '--help'], host()), USAGE);
  await assert.rejects(runDeskPet(['add'], host()), /add needs the skin file\ndesk-pet list/);
  await assert.rejects(runDeskPet(['use'], host()), /use needs one pet id/);
  await assert.rejects(runDeskPet(['draw'], host()), /unknown command draw/);
});

test('without the app the command says so', async () => {
  const { call, ...rest } = host();
  await assert.rejects(runDeskPet(['list'], rest), /only available in the iOS app/);
});
