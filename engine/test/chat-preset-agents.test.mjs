// plugins/ios-host/chat-preset.mjs on Agents: what a chat Session keeps of the engine's tools and
// the thinking level it starts on. Fakes stand in for DSH's services (a pick is appended to the
// Session's log and becomes current, as `agent.model.select` does); the real registry's
// restriction and preset binding are checked in the simulator.
import test from 'node:test';
import assert from 'node:assert/strict';
import { allowedTools, untouched, installChatPreset, handoffTool, CHAT_TOOLS, HANDOFF_TOOL } from '../plugins/ios-host/chat-preset.mjs';

const DEFAULT = { provider: 'p', model: 'm', reasoningEffort: 'high' };
const OFF = { provider: 'p', model: 'm', reasoningEffort: 'off' };
const event = (item) => (typeof item === 'string' ? { type: item } : { type: 'model/selection', data: item });
const session = (items) => ({ id: 's1', seq: items.length, eventAt: (seq) => event(items[seq]) });
const settled = () => new Promise((resolve) => setImmediate(resolve));

test('a chat Session keeps only the chat tools it can see', () => {
  assert.deepEqual(
    allowedTools(['bash', 'web_search', 'notify', 'generate_images', 'generate_image', 'mcp__mail__send', 'read']),
    ['web_search', 'read', 'generate_image', 'notify'],
  );
  assert.deepEqual(allowedTools([]), []);
  for (const name of ['bash', 'write', 'edit', 'skill', 'subagent', 'schedule_create', 'generate_images', 'canvas_state']) {
    assert.ok(!CHAT_TOOLS.includes(name), name);
  }
});

test('a Session is untouched until it has a message; with noPick, until a model is picked too', () => {
  assert.equal(untouched(session(['permission/preset', 'sandbox/mode', 'agent-preset/selected'])), true);
  assert.equal(untouched(session(['permission/preset', DEFAULT])), true);
  assert.equal(untouched(session(['permission/preset', DEFAULT]), { noPick: true }), false);
  assert.equal(untouched(session(['permission/preset', 'user/message'])), false);
  assert.equal(untouched({ seq: 0 }), false, 'a Session it cannot read is left alone');
});

/** One Agent on a live log; `preset` and `log` describe it as it was when the engine started. */
function harness({ preset = 'chat', log = [], efforts = ['off', 'high'] } = {}) {
  const listeners = {};
  const items = [...log];
  const calls = { restrict: [], lifted: 0, selected: [], registered: [] };
  const live = {
    id: 's1',
    get seq() { return items.length; },
    eventAt: (seq) => event(items[seq]),
  };
  const agent = {
    id: 's1',
    session: live,
    model: {
      // The last pick, else the default (an Agent with no pick runs on it).
      current: () => [...items].reverse().find((item) => typeof item === 'object') ?? DEFAULT,
      select: (selection) => { calls.selected.push(selection); items.push(selection); },
    },
    ctx: { tools: { restrict: (filter) => { calls.restrict.push(filter); return () => { calls.lifted++; }; } } },
  };
  const state = { preset };
  const ctx = {
    on: (name, fn) => { listeners[name] = fn; },
    effect: (fn) => fn(),
    logger: { warn: () => {} },
    tools: {
      definitions: () => ['web_search', 'read', 'bash', 'notify', 'generate_image', HANDOFF_TOOL].map((name) => ({ name })),
      register: (definition, options) => { calls.registered.push({ definition, options }); return () => {}; },
    },
    get: (name) => ({
      agentPresets: { composedPreset: () => state.preset },
      agents: { get: () => agent },
      sessionController: {
        modelCatalog: async () => ({
          default: { ...DEFAULT },
          groups: [{ id: 'p', models: [{ id: 'm', reasoning: { efforts: efforts.map((id) => ({ id })) } }] }],
        }),
      },
    })[name],
  };
  installChatPreset(ctx);
  const start = () => listeners['agent/created']({ agent, source: 'startup' });
  const switchTo = async (next) => {
    state.preset = next;
    items.push('agent-preset/selected');
    listeners['session/event'](live, { type: 'agent-preset/selected' });
    await settled();
  };
  const userPicks = (selection) => items.push(selection);
  return { calls, start, switchTo, userPicks, listeners, live, agent, state };
}

test('a new chat Session gets the chat tools and starts with thinking off', async () => {
  const { calls, start } = harness();
  await start();
  assert.deepEqual(calls.restrict, [{ allow: ['web_search', 'read', HANDOFF_TOOL, 'generate_image', 'notify'] }]);
  assert.deepEqual(calls.selected, [OFF]);
});

test('the button to carry on in Agent mode is offered on the chat preset only, and ends the turn', async () => {
  const { calls, agent, state } = harness();
  const [{ definition, options }] = calls.registered;
  assert.equal(definition.name, HANDOFF_TOOL);
  assert.equal(options.when({ agent }), true);
  state.preset = 'standard';
  assert.equal(options.when({ agent }), false);

  let concluded = 0;
  const value = await handoffTool().execute({}, { concludeTurn: () => { concluded++; } });
  assert.deepEqual(value, { shown: true });
  assert.equal(concluded, 1);
});

test('a model the user picked is kept; a default without "off" keeps its level', async () => {
  const picked = harness({ log: [{ provider: 'p', model: 'other' }] });
  await picked.start();
  assert.equal(picked.calls.restrict.length, 1);
  assert.deepEqual(picked.calls.selected, []);

  const noOff = harness({ efforts: ['high', 'max'] });
  await noOff.start();
  assert.deepEqual(noOff.calls.selected, []);
});

test('switching a blank Session off the preset lifts its list and its thinking level, and back again', async () => {
  const { calls, start, switchTo, listeners, live } = harness();
  await start();
  await switchTo('standard');
  assert.equal(calls.lifted, 1);
  assert.deepEqual(calls.selected, [OFF, DEFAULT], 'back to the default level');
  await switchTo('chat');
  assert.equal(calls.restrict.length, 2, 'narrowed again');
  assert.deepEqual(calls.selected, [OFF, DEFAULT, OFF], 'and thinking off again');
  listeners['session/event'](live, { type: 'turn/start' });
  assert.equal(calls.restrict.length, 2, 'other events do nothing');
});

test('switching to chat sets chat\'s level whatever was picked before, while the Session is blank', async () => {
  const { calls, switchTo } = harness({ preset: 'standard', log: [{ provider: 'p', model: 'm', reasoningEffort: 'max' }] });
  await switchTo('chat');
  assert.deepEqual(calls.selected, [OFF]);

  const started = harness({ preset: 'standard', log: ['user/message', 'turn/start'] });
  await started.switchTo('chat');
  assert.deepEqual(started.calls.selected, [], 'a started Session is not switched (DSH refuses), and not touched');
});

test('after a restart, a Session still on chat\'s level goes back to the default when switched away', async () => {
  const { calls, start, switchTo } = harness({ log: ['agent-preset/selected', OFF] });
  await start();
  assert.deepEqual(calls.selected, [], 'already off');
  await switchTo('standard');
  assert.deepEqual(calls.selected, [DEFAULT]);
});

test('the user\'s pick survives a switch; a Session that only starts keeps what it has', async () => {
  const chosen = harness();
  await chosen.start();
  chosen.userPicks({ provider: 'p', model: 'other', reasoningEffort: 'high' });
  await chosen.switchTo('standard');
  assert.deepEqual(chosen.calls.selected, [OFF], 'nothing after the user picked');

  // A chat Session whose user turned thinking back on before writing, started again by the engine.
  const high = harness({ log: ['agent-preset/selected', OFF, DEFAULT] });
  await high.start();
  assert.deepEqual(high.calls.selected, []);

  // A standard Session whose user picked thinking off themselves, started again by the engine.
  const standard = harness({ preset: 'standard', log: [OFF] });
  await standard.start();
  assert.deepEqual(standard.calls.selected, []);
  assert.deepEqual(standard.calls.restrict, []);
});
