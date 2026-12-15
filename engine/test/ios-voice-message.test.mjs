import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { createRequire } from 'node:module';
import { afterEach, test } from 'node:test';
import { Context } from '@deepseek-ai/cordis';
import { createScope } from '@deepseek-ai/dsh-scope';
import { SystemPrompt } from '@deepseek-ai/dsh-system-prompt';
import ToolsService, { defineTool } from '@deepseek-ai/dsh-tools';
import { setCall } from '../plugins/ios-call/index.mjs';
import IosVoiceMessage, {
  DEFAULT_GUIDANCE, MAX_CHARACTERS, TEAM_TOOLS, TOOL, allowed, applySettings, botChat, describe, fromIm, resetSettings, settingsFile,
  teamSession, turnRefusal,
} from '../plugins/ios-voice-message/index.mjs';

/** A context that keeps the route and the tool registrations the plugin makes. */
function fakeContext() {
  const routes = new Map();
  const tools = [];
  const disposers = [];
  const ctx = {
    effect: (run) => { const dispose = run(); if (typeof dispose === 'function') disposers.push(dispose); },
    get: () => undefined,
    connection: { fetch: { register: (route) => { routes.set(route.path, route); return () => routes.delete(route.path); } } },
    tools: {
      register: (definition, options) => {
        const entry = { definition, options, live: true };
        tools.push(entry);
        return () => { entry.live = false; };
      },
    },
  };
  new IosVoiceMessage(ctx);
  return {
    routes,
    live: () => tools.filter((entry) => entry.live),
    dispose: () => disposers.forEach((d) => d()),
  };
}

const post = (routes, body) => routes.get('/api/ios-voice-message/settings').fetch(
  new Request('http://x/api/ios-voice-message/settings', { method: 'POST', body: typeof body === 'string' ? body : JSON.stringify(body) }),
);

/** A session whose log holds `messages` (user messages, `rpcId` on their source). */
function session(id, { messages = [], origin } = {}) {
  const events = messages.map((rpcId, index) => ({
    seq: index + 1,
    type: 'user/message',
    data: { id: `m${index}`, source: { kind: 'user', ...(rpcId === undefined ? {} : { rpcId }) } },
  }));
  return {
    id,
    header: origin === undefined ? {} : { origin },
    get seq() { return events.length; },
    snapshotEvents: (offset) => events.slice(offset),
    push(rpcId) { events.push({ seq: events.length + 1, type: 'user/message', data: { id: `m${events.length}`, source: { kind: 'user', rpcId } } }); },
  };
}

const base = { allowSessions: false, allowBots: true, ready: true, guidance: '', bots: ['bot'], groups: ['group', 'member'] };

let dispose = () => {};
afterEach(() => { dispose(); resetSettings(); });

test('nothing is offered before the app has sent its settings', () => {
  assert.equal(allowed({ session: session('bot') }), false);
});

test('the two switches decide: Bot chats and ordinary sessions apart', () => {
  applySettings(base);
  assert.equal(allowed({ session: session('bot') }), true);
  assert.equal(allowed({ session: session('s1') }), false);
  applySettings({ ...base, allowSessions: true, allowBots: false });
  assert.equal(allowed({ session: session('bot') }), false);
  assert.equal(allowed({ session: session('s1') }), true);
});

test('never in a group, a subagent, or without a speech service', () => {
  applySettings({ ...base, allowSessions: true });
  assert.equal(allowed({ session: session('group') }), false);
  assert.equal(allowed({ session: session('member') }), false);
  assert.equal(allowed({ session: session('s1', { origin: 'subagent' }) }), false);
  assert.equal(allowed({ session: session('s1') }), true);
  applySettings({ ...base, allowSessions: true, ready: false });
  assert.equal(allowed({ session: session('s1') }), false);
});

/** ds-bot's `dsBotRoster`: each Bot's current part of its own chat, by the Bot's id. */
const roster = (parts) => ({ botOf: (id) => parts[id] });
/** A tool registry where `agent.team` holds the tools ds-bot added to that Session. */
const registry = { get: (name, agent) => (agent?.team?.includes(name) ? { name } : undefined) };

test('a Bot\'s fresh part the app has not listed yet is a Bot chat from its first request', () => {
  // ds-bot moved the Bot `bot` on from its first part to `bot-2`; the app still lists only the first.
  applySettings({ ...base, botIds: ['bot'] });
  const fresh = { session: session('bot-2'), team: ['list_bots'] };
  const ds = { tools: registry, roster: roster({ bot: 'bot-2' }) };
  assert.equal(botChat('bot-2', ds.roster), true);
  assert.equal(allowed(fresh, ds), true);
  assert.equal(allowed(fresh, { tools: registry }), false, 'the app\'s lists alone do not know it yet');
  // When the app lists it a turn later, the answer is the same.
  applySettings({ ...base, bots: ['bot', 'bot-2'], botIds: ['bot'] });
  assert.equal(allowed(fresh, ds), true);
  assert.equal(allowed(fresh), true);
});

test('a new Bot\'s first part is a Bot chat before the app knows the Bot', () => {
  // A Bot's id is its first part's, so ds-bot gives that part for it.
  applySettings({ ...base, botIds: [] });
  assert.equal(allowed({ session: session('new-bot'), team: ['list_bots'] }, { tools: registry, roster: roster({ 'new-bot': 'new-bot' }) }), true);
  assert.equal(botChat('old-part', roster({ 'old-part': 'new-part' })), false, 'a Bot\'s earlier part is not its chat now');
});

test('a group\'s fresh parts never have it, even with ordinary sessions on', () => {
  applySettings({ ...base, allowSessions: true, botIds: ['bot'] });
  const ds = { tools: registry, roster: roster({ bot: 'bot' }) };
  // A member's new part carries ds-bot's tools as its Bot's chat does, but is not that chat.
  const member = { session: session('member-2'), team: ['list_bots', 'read_own_chat'] };
  assert.equal(teamSession(member, registry), true);
  assert.equal(allowed(member, ds), false);
  // The group's own relay, with group_relay alone.
  assert.equal(allowed({ session: session('group-2'), team: ['group_relay'] }, ds), false);
  // A Bot's background task: what it says goes back to the Bot, not to the user.
  assert.equal(allowed({ session: session('task'), team: ['list_bots'] }, ds), false);
  // A session ds-bot does not run.
  assert.equal(teamSession({ session: session('s1') }, registry), false);
  assert.equal(allowed({ session: session('s1') }, ds), true);
  // Once the app lists the new parts, still never.
  applySettings({ ...base, allowSessions: true, botIds: ['bot'], groups: ['group', 'member', 'group-2', 'member-2'] });
  assert.equal(allowed({ session: session('member-2') }, ds), false);
  assert.equal(allowed({ session: session('group-2') }, ds), false);
});

test('ds-bot still answers who a Session belongs to: its roster, and tools it adds to its own Sessions alone', () => {
  const require = createRequire(import.meta.url);
  const host = path.join(path.dirname(require.resolve('ds-bot/package.json')), 'src/host');
  const read = (file) => fs.readFileSync(path.join(host, file), 'utf8');
  const store = read('store.js');
  assert.match(store, /ctx\.provide\('dsBotRoster', Object\.freeze\(\{\s*botOf: id => \(typeof id === 'string' && botOf\(id\) !== undefined \? chatOf\(id\) : undefined\)/,
    'dsBotRoster changed: find how to ask ds-bot for a Bot\'s current part now');
  assert.match(store, /const chatOf = botId => sessionIdOf\(botOf\(botId\)\?\.sessionId\) \?\? botId/,
    'a Bot\'s current part is kept differently now: check botChat still finds a fresh part');
  assert.match(read('roster.js'), /id = await createSession\([^)]*\)[\s\S]{0,200}state\.bots\[id\] = \{\s*id,/,
    'a Bot\'s id is no longer its first part\'s: check botChat for a new Bot');
  const tools = read('tools.js');
  assert.match(tools, /rt\.teamTools\.push\(defineTool\(\{\s*name: 'list_bots'/, 'list_bots is no longer one of ds-bot\'s team tools');
  assert.match(read('groups.js'), /rt\.teamTools\.push\(defineTool\(\{\s*name: 'group_relay'/, 'group_relay is no longer one of ds-bot\'s team tools');
  // Team tools go into a Session's own scope (agent.ctx), never into the engine-wide list.
  assert.doesNotMatch(tools.replace(/agent\.ctx\.tools\.register\(/g, ''), /\bctx\.tools\.register\(/,
    'ds-bot registers a tool engine-wide now: check TEAM_TOOLS still mark only its own Sessions');
  assert.deepEqual(TEAM_TOOLS, ['list_bots', 'group_relay']);
});

test('a call keeps the tool in the list and refuses the turn', () => {
  applySettings({ ...base, allowSessions: true });
  setCall('s1', true);
  assert.equal(allowed({ session: session('s1') }), true, 'the tool list does not change mid-conversation');
  assert.match(turnRefusal(session('s1')), /voice call/);
  setCall('s1', false);
  assert.equal(turnRefusal(session('s1')), undefined);
});

test('a turn an IM chat started is refused; the next one from the app is not', () => {
  applySettings(base);
  const chat = session('bot', { messages: ['app-1', 'im:weixin:abc'] });
  assert.equal(fromIm(chat), true);
  assert.equal(allowed({ session: chat }), true, 'the tool list does not change mid-conversation');
  assert.match(turnRefusal(chat), /IM chat/);
  chat.push('app-2');
  assert.equal(turnRefusal(chat), undefined);
  chat.push('im:telegram:def');
  assert.match(turnRefusal(chat), /IM chat/);
});

test('messages queued through the inbox count too', () => {
  const events = [{ seq: 1, type: 'agent/inbox/spliced', data: { inserted: [{ source: { kind: 'user', rpcId: 'im:qq:1' } }] } }];
  const queued = { id: 'bot', header: {}, seq: 1, snapshotEvents: (offset) => events.slice(offset) };
  assert.equal(fromIm(queued), true);
});

test('the route takes the settings and re-registers the tool when the rule changes', async () => {
  const plugin = fakeContext();
  dispose = plugin.dispose;
  assert.equal(plugin.live().length, 1);
  assert.ok(plugin.live()[0].definition.description.endsWith(DEFAULT_GUIDANCE));

  const response = await post(plugin.routes, { ...base, guidance: '只在用户要求时发。' });
  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), { ok: true });
  const [tool] = plugin.live();
  assert.equal(tool.definition.name, TOOL);
  assert.match(tool.definition.description, /只在用户要求时发。$/);
  assert.equal(await tool.options.when({ agent: { session: session('bot') } }), true);

  await post(plugin.routes, { ...base, guidance: '只在用户要求时发。', allowBots: false });
  assert.equal(plugin.live().length, 1, 'same rule: the registration stays');
  assert.equal(await tool.options.when({ agent: { session: session('bot') } }), false);
});

const teamTool = (name) => defineTool({
  name, description: `ds-bot's ${name}.`, parameters: {},
  output: { schema: { type: 'string' }, render: (_args, text) => [{ type: 'text', text }] }, execute: () => '',
});

/**
 * An engine with the plugin loaded and ds-bot played by its roster (`parts`: each Bot's current
 * part) and the tools it adds to the Sessions it runs.
 */
async function engine(t, parts) {
  const ctx = new Context();
  await ctx.plugin(SystemPrompt, {});
  await ctx.plugin(ToolsService, {});
  ctx.provide('connection');
  ctx.set('connection', { fetch: { register: () => () => {} } });
  ctx.provide('dsBotRoster');
  ctx.set('dsBotRoster', roster(parts));
  await ctx.plugin(IosVoiceMessage);
  const tools = ctx.get('tools');
  const modelSelection = { provider: 'local', model: 'fixture' };
  const signal = new AbortController().signal;
  const agent = (id, team = []) => {
    const made = { id, session: { id, header: {} } };
    const scope = createScope(ctx, made);
    made.ctx = scope.ctx;
    t.after(() => scope.rawDispose());
    // As ds-bot does: into the Session's own scope, never engine-wide.
    for (const name of team) made.ctx.get('tools').register(teamTool(name));
    return made;
  };
  /** Whether the tool is in this agent's next request. */
  const offered = async (target) => {
    const step = await tools.resolve({ agent: target, modelSelection, signal });
    try {
      return tools.definitions(target, step).some((definition) => definition.name === TOOL);
    } finally {
      step.dispose();
    }
  };
  return { agent, offered };
}

test('in the engine, a fresh part\'s first request already has the tool list the rest will have', async (t) => {
  const { agent, offered } = await engine(t, { bot: 'bot-2', 'new-bot': 'new-bot' });
  applySettings({ ...base, botIds: ['bot'] });
  assert.equal(await offered(agent('bot-2', ['list_bots'])), true, 'the Bot\'s fresh part');
  assert.equal(await offered(agent('new-bot', ['list_bots'])), true, 'a new Bot');
  assert.equal(await offered(agent('s1')), false, 'ordinary sessions are off by default');

  applySettings({ ...base, allowSessions: true, botIds: ['bot'] });
  assert.equal(await offered(agent('member-2', ['list_bots'])), false, 'a member\'s fresh part in a group');
  assert.equal(await offered(agent('group-2', ['group_relay'])), false, 'a group\'s fresh relay');
  assert.equal(await offered(agent('s2')), true, 'an ordinary session');
});

test('a malformed request is refused and changes nothing', async () => {
  const plugin = fakeContext();
  dispose = plugin.dispose;
  for (const body of ['not json', {}, { ...base, bots: [1] }, { ...base, ready: 'yes' }]) {
    assert.equal((await post(plugin.routes, body)).status, 400);
  }
  assert.equal(allowed({ session: session('bot') }), false);
});

test('sending ends the turn; empty or overlong text is refused', async () => {
  const plugin = fakeContext();
  dispose = plugin.dispose;
  const { definition } = plugin.live()[0];
  let concluded = false;
  const value = await definition.execute({ text: ' 你好呀 ' }, { concludeTurn: () => { concluded = true; } });
  assert.deepEqual(value, { sent: true, characters: 3 });
  assert.equal(concluded, true);
  await assert.rejects(definition.execute({ text: '  ' }, {}), /empty/);
  await assert.rejects(definition.execute({ text: '啊'.repeat(MAX_CHARACTERS + 1) }, {}), /too long/);
});

test('a call or an IM turn refuses the send without ending the turn', async () => {
  const plugin = fakeContext();
  dispose = plugin.dispose;
  const { definition } = plugin.live()[0];
  let concluded = false;
  const exec = (target) => ({ agent: { session: target }, concludeTurn: () => { concluded = true; } });
  setCall('s9', true);
  try {
    await assert.rejects(definition.execute({ text: '你好' }, exec(session('s9'))), /voice call/);
  } finally {
    setCall('s9', false);
  }
  await assert.rejects(definition.execute({ text: '你好' }, exec(session('bot', { messages: ['im:weixin:1'] }))), /IM chat/);
  assert.equal(concluded, false);
});

test('the description says how to write it and ends on the user rule', () => {
  const text = describe('我的规则');
  assert.match(text, /ends your turn/);
  assert.match(text, /without Markdown/);
  assert.ok(text.endsWith('我的规则'));
  assert.ok(describe('   ').endsWith(DEFAULT_GUIDANCE));
});

test('what the app sent survives an engine restart', async () => {
  const data = fs.mkdtempSync(path.join(os.tmpdir(), 'voice-message-'));
  const previous = process.env.DSH_IOS_DATA;
  process.env.DSH_IOS_DATA = data;
  try {
    const first = fakeContext();
    await post(first.routes, { ...base, guidance: '只在用户要求时发。' });
    assert.ok(fs.existsSync(settingsFile(data)));
    first.dispose();
    assert.equal(allowed({ session: session('bot') }), false, 'the restart forgets what is in memory');

    // The new engine reads it back before the app says anything.
    const second = fakeContext();
    dispose = second.dispose;
    assert.equal(allowed({ session: session('bot') }), true);
    assert.ok(second.live()[0].definition.description.endsWith('只在用户要求时发。'));
  } finally {
    if (previous === undefined) delete process.env.DSH_IOS_DATA; else process.env.DSH_IOS_DATA = previous;
    fs.rmSync(data, { recursive: true, force: true });
  }
});

test('an unreadable file is ignored', () => {
  const data = fs.mkdtempSync(path.join(os.tmpdir(), 'voice-message-'));
  fs.writeFileSync(settingsFile(data), '{not json');
  const previous = process.env.DSH_IOS_DATA;
  process.env.DSH_IOS_DATA = data;
  try {
    const plugin = fakeContext();
    dispose = plugin.dispose;
    assert.equal(allowed({ session: session('bot') }), false);
  } finally {
    if (previous === undefined) delete process.env.DSH_IOS_DATA; else process.env.DSH_IOS_DATA = previous;
    fs.rmSync(data, { recursive: true, force: true });
  }
});
