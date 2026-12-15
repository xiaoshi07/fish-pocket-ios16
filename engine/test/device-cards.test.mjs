// Cards under native commands: the refusal mark, the record the app reads, and the two ways a
// refusal is put to the agent depending on whether the user can see the card.
import test from 'node:test';
import assert from 'node:assert/strict';
import { Context } from '@deepseek-ai/cordis';
import { createScope } from '@deepseek-ai/dsh-scope';
import { SystemPrompt } from '@deepseek-ai/dsh-system-prompt';
import ToolsService, { defineTool } from '@deepseek-ai/dsh-tools';
import * as nativeExecutor from '@deepseek-ai/dsh-tool-executor-native';
import { createUserMessage } from '@deepseek-ai/dsh-llm';
import { Session, pluginRecordOf } from '@deepseek-ai/dsh-session';
import { DEVICE_RECORD, registerDeviceTools } from '../plugins/ios-native/cli.mjs';
import { NativeRefusal, refusalCode, refusalKind, refusalOf } from '../plugins/ios-native/binding.mjs';
import { cardFor, SHOWN } from '../plugins/ios-native/cards.mjs';
import { refusalBesideCard } from '../plugins/ios-native/refusals.mjs';
import { cardSeen } from '../plugins/ios-native/turn-source.mjs';
import { deviceCommand } from '../runtime/device-cli.mjs';

const signal = new AbortController().signal;
const OFF = 'the user has not switched \'calendar\' on for this app yet. Nothing was read or changed. Tell '
  + 'them they can turn it on themselves under Device capabilities in Connectors on the app\'s Explore tab.';

const ask = (session, source) => session.append('user/message',
  createUserMessage({ content: [{ type: 'text', text: 'hi' }], source }), { surfaceOp: 'append' });
const records = session => session.snapshotEvents().map(pluginRecordOf)
  .filter(record => record?.type === DEVICE_RECORD).map(record => record.data);

test('the addon\'s refusal mark becomes a coded error with the plain sentence', () => {
  const refusal = refusalOf('calendar', new Error('[refused:read-only] the user has set it to read-only'));
  assert.ok(refusal instanceof NativeRefusal);
  assert.equal(refusal.message, 'the user has set it to read-only');
  assert.equal(refusal.code, 'NATIVE_REFUSED_READ_ONLY');
  assert.equal(refusal.kind, 'read-only');
  assert.equal(refusal.capability, 'calendar');
  assert.equal(refusalOf('photos', '[refused:off] not on').message, 'not on');
  assert.equal(refusalOf('photos', new Error('the photo could not be saved')), undefined);
  for (const kind of ['off', 'denied', 'restricted', 'insufficient', 'read-only']) {
    assert.equal(refusalKind(refusalCode(kind)), kind);
  }
  assert.equal(refusalKind('TOOL_ABORTED'), undefined);
  assert.equal(refusalKind(undefined), undefined);
});

test('beside a card the agent is told to point at it, in every kind the card can answer', () => {
  for (const kind of ['off', 'denied', 'insufficient', 'read-only']) {
    const said = refusalBesideCard(kind, 'calendar', OFF);
    assert.match(said, /card right under this command/);
    assert.match(said, /'calendar'/);
    assert.doesNotMatch(said, /Explore|Settings >|Connectors/, 'no path to walk');
  }
  assert.equal(refusalBesideCard('restricted', 'calendar', 'restricted by Screen Time'), 'restricted by Screen Time');
  assert.equal(refusalBesideCard('unknown-kind', 'calendar', OFF), OFF);
});

test('a card only for what happened and has something to show', () => {
  const event = { id: 'e1', title: '吃饭', start: '2026-12-06T18:30:00+08:00', end: '2026-12-06T20:00:00+08:00',
    allDay: false, calendar: '家庭', color: '#FF2D55', notes: 'not on the card' };
  assert.deepEqual(cardFor('calendar', { action: 'create' }, { saved: true, id: 'e1', event }),
    { kind: 'event', action: 'created', event: { title: '吃饭', start: event.start, end: event.end, allDay: false, calendar: '家庭', color: '#FF2D55' } });
  assert.equal(cardFor('calendar', { action: 'create' }, { saved: false }), undefined, 'editor closed');
  assert.equal(cardFor('calendar', { action: 'update' }, { saved: false, unchanged: true }), undefined);
  assert.equal(cardFor('calendar', { action: 'update' }, { saved: true, event, before: { ...event, start: 'earlier' } }).before.start, 'earlier');
  assert.equal(cardFor('calendar', { action: 'delete' }, { deleted: true, event }).action, 'deleted');
  assert.equal(cardFor('calendar', { action: 'list' }, { events: [] }), undefined);
  const many = cardFor('calendar', { action: 'list' }, { events: Array(5).fill(event), total: 9 });
  assert.equal(many.events.length, SHOWN);
  assert.equal(many.total, 9);

  assert.equal(cardFor('reminders', { action: 'complete' }, { saved: true, reminder: { title: '买牛奶', completed: true } }).action, 'completed');
  assert.equal(cardFor('reminders', { action: 'complete' }, { saved: false, unchanged: true }), undefined);
  assert.deepEqual(cardFor('alarm', { action: 'create', title: '起床', hour: 7, minute: 0, repeatWeekdays: ['monday'] }, { created: true, id: 'a' }),
    { kind: 'alarm', action: 'created', alarm: { title: '起床', hour: 7, minute: 0, repeatWeekdays: ['monday'] } });
  assert.equal(cardFor('alarm', { action: 'cancel' }, { cancelled: true, alarm: { title: '起床', hour: 7, minute: 0 } }).action, 'cancelled');
  // One set for a day keeps its day.
  assert.deepEqual(cardFor('alarm', { action: 'create', title: '体检', date: '2026-12-20', hour: 6, minute: 30 }, { created: true, id: 'b' }).alarm,
    { title: '体检', date: '2026-12-20', hour: 6, minute: 30 });
  assert.equal(cardFor('alarm', { action: 'cancel' }, { cancelled: true, alarm: { title: '体检', date: '2026-12-20', hour: 6, minute: 30 } }).alarm.date, '2026-12-20');
  // AlarmKit's order is none: the card shows the three that ring next, as the 活动 tab orders them.
  const daily = [{ hour: 9, minute: 30 }, { hour: 22, minute: 30 }, { hour: 6, minute: 45 }, { hour: 7, minute: 0 }];
  const at = (hour) => new Date(2026, 11, 9, hour, 0); // a Wednesday
  const listed = (alarms, now) => cardFor('alarm', { action: 'list' }, { alarms, total: alarms.length }, now);
  const times = card => card.alarms.map(a => `${a.date ? a.date + ' ' : ''}${a.hour}:${a.minute}`);
  assert.deepEqual(times(listed(daily, at(5))), ['6:45', '7:0', '9:30']);
  assert.equal(listed(daily, at(5)).total, 4);
  // The order moves with the clock: at eight, this morning's two have rung and ring again tomorrow.
  assert.deepEqual(times(listed(daily, at(8))), ['9:30', '22:30', '6:45']);
  // A day and the days of the week count from now too; one ringing comes first.
  assert.deepEqual(times(listed([
    { date: '2026-12-20', hour: 6, minute: 0 },
    { hour: 6, minute: 0, repeatWeekdays: ['friday'] },
    { hour: 6, minute: 0, repeatWeekdays: ['thursday', 'sunday'] },
    { hour: 23, minute: 0, state: 'alerting' },
  ], at(8))), ['23:0', '6:0', '6:0']);
  assert.deepEqual(listed([
    { date: '2026-12-20', hour: 6, minute: 0, title: 'day' },
    { hour: 6, minute: 0, repeatWeekdays: ['friday'], title: 'fri' },
    { hour: 6, minute: 0, repeatWeekdays: ['thursday', 'sunday'], title: 'thu' },
  ], at(8)).alarms.map(a => a.title), ['thu', 'fri', 'day']);

  const places = cardFor('maps', { action: 'search', query: '咖啡' }, {
    places: [{ name: 'A', latitude: 31.2, longitude: 121.4, address: 'x' }, { name: 'no point' }], total: 2,
  });
  assert.deepEqual(places, { kind: 'places', places: [{ name: 'A', address: 'x', latitude: 31.2, longitude: 121.4 }], total: 2, query: '咖啡' });
  assert.equal(cardFor('maps', { action: 'search', query: 'x' }, { places: [] }), undefined);
  const longSearch = cardFor('maps', { action: 'search', query: '咖啡' }, {
    places: Array.from({ length: SHOWN + 2 }, (_, i) => ({ name: `P${i}`, address: 'a', phone: '1', latitude: 31 + i, longitude: 121 })),
    total: 20,
  });
  assert.equal(longSearch.places.length, SHOWN);
  assert.deepEqual(longSearch.others, [{ name: `P${SHOWN}`, latitude: 31 + SHOWN, longitude: 121 }, { name: `P${SHOWN + 1}`, latitude: 32 + SHOWN, longitude: 121 }],
    'the results the card does not draw keep only what names a route');
  const route = cardFor('maps', { action: 'eta', fromLatitude: 1, fromLongitude: 2, toLatitude: 3, toLongitude: 4 },
    { from: 'Home', to: 'Work', seconds: 900, meters: 4000, mode: 'driving' });
  assert.deepEqual(route.from, { latitude: 1, longitude: 2 }, 'the coordinates native echoes back are no name');
  assert.equal(route.seconds, 900);
  assert.equal(cardFor('location', { action: 'current' }, { latitude: 1, longitude: 2, accuracyMeters: 50 }).kind, 'here');
  assert.equal(cardFor('location', { action: 'geocode' }, { places: [] }), undefined);
  assert.equal(cardFor('photos', { action: 'list' }, { photos: [{}] }), undefined, 'no card for other capabilities');
});

test('who sees the card: typed in the app, not a chat app, an automation, a subagent', () => {
  const session = Session.create('seen');
  assert.equal(cardSeen(session), false, 'nobody has asked anything yet');
  ask(session, { kind: 'user' });
  assert.equal(cardSeen(session), true);
  ask(session, { kind: 'user', rpcId: 'im:wechat:1' });
  assert.equal(cardSeen(session), false);
  ask(session, { kind: 'user', rpcId: 'rpc-7' });
  assert.equal(cardSeen(session), true);
  ask(session, { kind: 'schedule' });
  assert.equal(cardSeen(session), false);
  ask(session, { kind: 'user' });
  ask(session, { kind: 'hook' });
  assert.equal(cardSeen(session), true, 'a note added to the same turn keeps what the turn was');
  ask(session, { kind: 'bot' });
  assert.equal(cardSeen(session), false, 'a group passing a message on to a member');
  assert.equal(cardSeen(undefined), false);

  // A subagent's session carries its origin on the header; its page is not where the user is.
  const subagent = { ...session, id: session.id, seq: session.seq, header: { origin: 'subagent' },
    snapshotEvents: from => session.snapshotEvents(from) };
  ask(session, { kind: 'user' });
  assert.equal(cardSeen(subagent), false);
});

async function setup(t) {
  const ctx = new Context();
  await ctx.plugin(SystemPrompt, {});
  await ctx.plugin(ToolsService, {});
  await ctx.plugin(nativeExecutor);
  const agents = new Map();
  ctx.provide('agents');
  ctx.provide('attachments');
  ctx.set('agents', { get: id => agents.get(id) });
  ctx.set('attachments', { imageHostPath: () => undefined });
  const modelSelection = { provider: 'local', model: 'fixture' };
  const makeAgent = (id, session) => {
    const agent = { id, session, model: { current: () => modelSelection } };
    const scope = createScope(ctx, agent);
    agent.ctx = scope.ctx;
    t.after(() => scope.rawDispose());
    agents.set(id, agent);
    return agent;
  };
  const tools = ctx.get('tools');
  const command = deviceCommand((_name, run) => run);
  tools.register(defineTool({
    name: 'bash', description: 'Shell', parameters: { argv: { type: 'array', items: { type: 'string' }, required: true } },
    output: { schema: { type: 'json' }, render: (_args, v) => [{ type: 'text', text: v.stdout || v.stderr }] },
    execute: async ({ argv }) => command(argv, { signal, cwd: '/' }),
  }));
  let calendarAnswer;
  const calendar = defineTool({
    name: 'calendar', description: 'The calendar.', parameters: { action: { type: 'string', enum: ['list', 'create'], required: true } },
    output: { schema: { type: 'json' }, render: () => [{ type: 'text', text: 'Added.' }] },
    execute: async () => calendarAnswer(),
  });
  const notify = defineTool({
    name: 'notify', description: 'Notify.', parameters: {},
    output: { schema: { type: 'json' }, render: () => [{ type: 'text', text: 'sent' }] },
    execute: async () => { throw refusalOf('notify', new Error('[refused:off] ' + OFF)); },
  });
  registerDeviceTools(ctx, [calendar, notify], new Map([['calendar', 'calendar'], ['notify', 'notify']]));
  const call = async (agent, id, name, args) => {
    const toolSet = await tools.resolve({ agent, modelSelection, signal });
    try {
      const batch = await tools.execute({ agent, signal, toolSet, calls: [{ type: 'tool-call', id, name, arguments: JSON.stringify(args) }] });
      return batch.results[0].result;
    } finally {
      toolSet.dispose();
    }
  };
  return { makeAgent, call, answer: run => { calendarAnswer = run; } };
}

test('a refused device command: the app gets a record, the agent the sentence that fits the turn', async t => {
  const { makeAgent, call, answer } = await setup(t);
  answer(() => { throw refusalOf('calendar', new Error('[refused:off] ' + OFF)); });
  const session = Session.create('in-app');
  const agent = makeAgent('in-app', session);

  ask(session, { kind: 'user' });
  const seen = await call(agent, 'shell-1', 'bash', { argv: ['calendar', 'create'] });
  assert.equal(seen.value.exitCode, 1);
  assert.match(seen.value.stderr, /card right under this command/);
  assert.doesNotMatch(seen.value.stderr, /refused:|Explore tab/);

  ask(session, { kind: 'user', rpcId: 'im:telegram:9' });
  const away = await call(agent, 'shell-2', 'bash', { argv: ['calendar', 'create'] });
  assert.match(away.value.stderr, /Explore tab/, 'from a chat app the agent still says where to go');
  assert.doesNotMatch(away.value.stderr, /refused:/);

  assert.deepEqual(records(session), [
    { callId: 'shell-1', capability: 'calendar', action: 'create', refused: 'off' },
    { callId: 'shell-2', capability: 'calendar', action: 'create', refused: 'off' },
  ]);
});

test('a listed tool is answered the same way, on its own call', async t => {
  const { makeAgent, call } = await setup(t);
  const session = Session.create('listed');
  const agent = makeAgent('listed', session);
  ask(session, { kind: 'user' });
  const result = await call(agent, 'notify-1', 'notify', {});
  assert.equal(result.isError, true);
  assert.equal(result.error.info.code, 'NATIVE_REFUSED_OFF');
  assert.match(result.error.message, /card right under this command/);
  assert.match(result.content[0].text, /^Error: the user has not switched 'notify' on/);
  assert.deepEqual(records(session), [{ callId: 'notify-1', capability: 'notify', refused: 'off' }]);
});

test('a finished write puts its card beside the shell call, and the agent reads what it read before', async t => {
  const { makeAgent, call, answer } = await setup(t);
  const session = Session.create('done');
  const agent = makeAgent('done', session);
  ask(session, { kind: 'user' });
  answer(() => ({ saved: true, id: 'e1', event: { id: 'e1', title: '吃饭', start: 's', end: 'e', allDay: false } }));
  const done = await call(agent, 'shell-9', 'bash', { argv: ['calendar', 'create'] });
  assert.equal(done.value.stdout, 'Added.\n');
  answer(() => ({ saved: false }));
  await call(agent, 'shell-10', 'bash', { argv: ['calendar', 'create'] });
  assert.deepEqual(records(session), [{
    callId: 'shell-9', capability: 'calendar', action: 'create',
    card: { kind: 'event', action: 'created', event: { title: '吃饭', start: 's', end: 'e', allDay: false } },
  }]);
});

test('a session that cannot take a record still gets its answer', async t => {
  const { makeAgent, call, answer } = await setup(t);
  const agent = makeAgent('no-log', { id: 'no-log', seq: 0, snapshotEvents: () => [] });
  answer(() => ({ saved: true, id: 'e1', event: { title: 'x' } }));
  const done = await call(agent, 'shell-1', 'bash', { argv: ['calendar', 'create'] });
  assert.equal(done.value.stdout, 'Added.\n');
});
