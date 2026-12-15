// `connectors` in an ordinary conversation: the list the app sends, what the command prints, and
// the card it files under the `bash` call for the app to draw.
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { afterEach, test } from 'node:test';
import { createUserMessage } from '@deepseek-ai/dsh-llm';
import { Session, pluginRecordOf } from '@deepseek-ai/dsh-session';
import IosConnectors, {
  applyCatalog, catalogFile, resetCatalog, restoreCatalog, runConnectors,
} from '../plugins/ios-connectors/index.mjs';
import { DEVICE_RECORD } from '../plugins/ios-native/cli.mjs';
import { connectorsCommand } from '../runtime/connectors-cli.mjs';
import { COMMANDS } from '../runtime/shell.mjs';

afterEach(() => resetCatalog());

const LIST = {
  connectors: [
    { id: 'github', name: 'GitHub', about: 'Repositories, issues and pull requests. Read and write.', state: 'off' },
    { id: 'deepwiki', name: 'DeepWiki', about: 'Ask about any public GitHub repository.', state: 'ready' },
    { id: 'notion', name: 'Notion', about: 'Pages and databases.', state: 'needs-sign-in' },
  ],
  bots: ['bot-chat'],
};

const ask = (session, source = { kind: 'user' }) => session.append('user/message',
  createUserMessage({ content: [{ type: 'text', text: 'hi' }], source }), { surfaceOp: 'append' });
const cards = (session) => session.snapshotEvents().map(pluginRecordOf)
  .filter((record) => record?.type === DEVICE_RECORD).map((record) => record.data);
const caller = (session, callId = 'call-1') => ({ agent: { session }, callId });

function load(body = LIST) {
  assert.equal(applyCatalog(structuredClone(body)), undefined);
}

test('the app\'s list is checked before it is kept', () => {
  assert.match(applyCatalog(null), /expected/);
  assert.match(applyCatalog({ connectors: [{ id: 'github' }] }), /expected/, 'a row needs a name and a state');
  assert.match(applyCatalog({ connectors: [], bots: 'x' }), /expected/);
  assert.equal(applyCatalog({ connectors: [] }), undefined, 'no Bot chats is fine');
});

test('before the app has sent its list the command says where the user connects services', () => {
  const session = Session.create('early');
  assert.throws(() => runConnectors([], caller(session)), /Connectors page of the app's Explore tab/);
});

test('the list puts the connected ones first, with their tool prefix', () => {
  load();
  const text = runConnectors([], caller(Session.create('list')));
  const [connected, rest] = text.split('\n\n');
  assert.match(connected, /^Connected; their tools are mcp__<id>__\*:\n {2}deepwiki — DeepWiki: Ask about any public GitHub repository\.$/);
  assert.match(rest, /github — GitHub: Repositories, issues and pull requests\./);
  assert.doesNotMatch(rest, /Read and write/, 'only the first sentence of what it offers');
  assert.match(rest, /notion — Notion \(needs signing in again\): Pages and databases\./);
  assert.equal(runConnectors(['list'], caller(Session.create('list-2'))), text);
});

test('connect files a card under the bash call and, in the app, points at it in one sentence', () => {
  load();
  const session = Session.create('in-app');
  ask(session);
  const said = runConnectors(['connect', 'GitHub', '--purpose', '看看仓库里新开的 issue'], caller(session, 'bash-7'));
  assert.deepEqual(cards(session), [{
    callId: 'bash-7', capability: 'connectors',
    card: { kind: 'connector', id: 'github', name: 'GitHub', purpose: '看看仓库里新开的 issue' },
  }]);
  assert.match(said, /card right under this command/);
  assert.match(said, /one short sentence/);
  assert.doesNotMatch(said, /Explore/, 'no path to walk beside the card');
});

test('a turn from a chat app gets where to go instead, and the card is still there in the app', () => {
  load();
  const session = Session.create('wechat');
  ask(session, { kind: 'user', rpcId: 'im:wechat:1' });
  const said = runConnectors(['connect', 'notion'], caller(session));
  assert.match(said, /^Notion needs signing in again, and the user is not looking/);
  assert.match(said, /Connectors page of the app's Explore tab/);
  assert.equal(cards(session).length, 1);
  assert.equal(cards(session)[0].card.purpose, undefined, 'no purpose given, none kept');
});

test('a connected service, an unknown one, a wrong call and a Bot chat get no card', () => {
  load();
  const session = Session.create('none');
  ask(session);
  assert.match(runConnectors(['connect', 'deepwiki'], caller(session)), /already connected; use its tools \(mcp__deepwiki__\*\)/);
  assert.throws(() => runConnectors(['connect', 'jira'], caller(session)), /no connector named jira/);
  assert.throws(() => runConnectors(['connect'], caller(session)), /name the connector[\s\S]*Usage/);
  assert.throws(() => runConnectors(['connect', 'github', '--why', 'x'], caller(session)), /Unexpected argument --why[\s\S]*Usage/);
  assert.throws(() => runConnectors(['open'], caller(session)), /unknown action open/);
  const bot = Session.create('bot-chat');
  ask(bot);
  assert.throws(() => runConnectors(['connect', 'github'], caller(bot)), /request_connector/);
  assert.throws(() => runConnectors([], caller(bot)), /list_connectors/);
  assert.deepEqual([...cards(session), ...cards(bot)], []);
  assert.match(runConnectors(['--help'], caller(bot)), /connectors connect <id>/, 'help is for anyone');
});

test('the route keeps what the app sent across a restart, and the shell knows the command', async () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'ios-connectors-'));
  const previous = process.env.DSH_IOS_DATA;
  process.env.DSH_IOS_DATA = dir;
  try {
    const routes = new Map();
    const disposers = [];
    new IosConnectors({
      effect: (run) => { const dispose = run(); if (typeof dispose === 'function') disposers.push(dispose); },
      connection: { fetch: { register: (route) => { routes.set(route.path, route); return () => routes.delete(route.path); } } },
    });
    const post = (body) => routes.get('/api/ios-connectors/catalog').fetch(
      new Request('http://x/api/ios-connectors/catalog', { method: 'POST', body: JSON.stringify(body) }));
    assert.equal((await post({ connectors: 'no' })).status, 400);
    assert.equal((await post(LIST)).status, 200);
    disposers.forEach((dispose) => dispose());
    assert.throws(() => runConnectors([], caller(Session.create('gone'))), /not shared/);
    assert.ok(fs.existsSync(catalogFile()));
    restoreCatalog();
    assert.match(runConnectors([], caller(Session.create('back'))), /deepwiki — DeepWiki/);
  } finally {
    if (previous === undefined) delete process.env.DSH_IOS_DATA; else process.env.DSH_IOS_DATA = previous;
    fs.rmSync(dir, { recursive: true, force: true });
  }
  assert.ok(COMMANDS.has('connectors'));
  const command = connectorsCommand((name, run) => ({ name, run }));
  assert.equal(command.name, 'connectors');
  // Outside a conversation it says so, as the other action commands do.
  assert.match((await command.run([])).stderr, /^connectors: This command needs an active/);
});
