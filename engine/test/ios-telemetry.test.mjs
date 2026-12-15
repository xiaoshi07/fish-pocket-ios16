// What the agent does, counted in the engine for the app's usage statistics: names only, every
// session, nothing while the statistics are off.
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { test } from 'node:test';
import IosTelemetry, { CAPABILITIES, createCounts, starter, toolCounters, turnCounter } from '../plugins/ios-telemetry/index.mjs';
import { TOOLS } from '../plugins/ios-native/tools.mjs';
import { LISTED } from '../plugins/ios-native/cli.mjs';

test('a tool call counts by its name, and bash by the command when it is a known one', () => {
  assert.deepEqual(toolCounters('read', '{"path":"/home/dsh/a.txt"}'), ['tool.read']);
  assert.deepEqual(toolCounters('mcp__github__create_issue', '{}'), ['tool.mcp']);
  assert.deepEqual(toolCounters('vault_shell', '{"command":"git status"}'), ['tool.bash', 'cmd.git']);
  assert.deepEqual(toolCounters('bash', '{"command":"device calendar list"}'), ['tool.bash', 'cmd.device.calendar']);
  assert.deepEqual(toolCounters('bash', '{"command":"/usr/bin/python3 x.py"}'), ['tool.bash', 'cmd.python3']);
  // Anything else the user's files or words could be in: no command name.
  assert.deepEqual(toolCounters('bash', '{"command":"cat ~/notes/secret-plan.md"}'), ['tool.bash']);
  assert.deepEqual(toolCounters('bash', '{"command":"device my-own-thing"}'), ['tool.bash', 'cmd.device']);
  assert.deepEqual(toolCounters('bash', 'not json'), ['tool.bash']);
  assert.deepEqual(toolCounters('Weird Name!', '{}'), ['tool.other']);
  assert.deepEqual(toolCounters('dsh__schedule_create', '{}'), ['tool.schedule_create']);
  assert.deepEqual(toolCounters('bash', '{"command":"node -e \\"console.log(6*7)\\""}'), ['tool.bash', 'cmd.node']);
  assert.deepEqual(toolCounters('bash', '{}'), ['tool.bash']);
});

test('the capabilities counted are exactly those behind `device`', () => {
  const device = Object.values(TOOLS).filter((tool) => typeof tool !== 'function' && !LISTED.has(tool.name)).map((tool) => tool.name);
  assert.deepEqual([...CAPABILITIES].sort(), device.sort());
});

test('a turn counts as the app has always named how it ended', () => {
  assert.equal(turnCounter({ kind: 'completed' }), 'turn.completed');
  assert.equal(turnCounter({ kind: 'aborted', reason: { kind: 'user' } }), 'turn.aborted');
  assert.equal(turnCounter({ kind: 'error', error: { code: 'RATE_LIMIT', message: 'slow down' } }), 'turn.failed.rate_limit');
  assert.equal(turnCounter({ kind: 'error', error: { code: 'AUTH', message: 'insufficient_user_quota' } }), 'turn.failed.quota');
  assert.equal(turnCounter({ kind: 'aborted', reason: { kind: 'hook', reason: 'deepseek-account/signed-out' } }), 'turn.failed.account_signed_out');
  assert.equal(turnCounter({ kind: 'interrupted' }), 'turn.failed.interrupted');
  assert.equal(turnCounter({ kind: 'forked' }), undefined);
});

test('what started a turn comes from the message it answers', () => {
  assert.equal(starter({ kind: 'user', rpcId: 'fp:bot:typed::1' }), 'app');
  assert.equal(starter({ kind: 'user', rpcId: 'im:wechat:abc' }), 'im');
  assert.equal(starter({ kind: 'user', rpcId: 'api:key:run' }), 'api');
  assert.equal(starter({ kind: 'user', rpcId: 'rpc-42' }), 'web');
  assert.equal(starter({ kind: 'schedule' }), 'schedule');
  assert.equal(starter({ kind: 'bot', role: 'room', roomId: 'r1' }), 'group');
  assert.equal(starter({ kind: 'bot', role: 'kickoff' }), 'team');
  assert.equal(starter({ kind: 'voice-call-idle' }), 'call-idle');
  // A note that rides along with the turn under way changes nothing.
  assert.equal(starter({ kind: 'voice-call' }), undefined);
});

function plugin(dataDir) {
  const routes = new Map();
  const listeners = {};
  const disposers = [];
  const ctx = {
    on: (name, listener) => { listeners[name] = listener; },
    effect: (run) => { const dispose = run(); if (typeof dispose === 'function') disposers.push(dispose); },
    connection: { fetch: { register: (route) => { routes.set(route.path, route); return () => {}; } } },
  };
  new IosTelemetry(ctx, { dataDir });
  const take = async (enabled) => (await (await routes.get('/api/ios-telemetry').fetch(new Request(`http://x/api/ios-telemetry?enabled=${enabled}`))).json()).counts;
  return { emit: (session, type, data) => listeners['session/event'](session, { type, data }), take, dispose: () => disposers.forEach((d) => d()) };
}

test('every session counts, background ones too, and only while the statistics are on', async () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'ios-telemetry-'));
  const { emit, take, dispose } = plugin(dir);
  const app = { id: 's1' };
  const automation = { id: 's2' };
  const sub = { id: 's3', header: { origin: 'subagent' } };

  // Off until the app says otherwise.
  emit(app, 'tool/call', { name: 'read', callId: 'c0', arguments: '{}' });
  assert.deepEqual(await take(1), {});

  emit(app, 'user/message', { source: { kind: 'user', rpcId: 'fp:session:typed::1' } });
  emit(app, 'tool/call', { name: 'bash', callId: 'c1', arguments: '{"command":"git log"}' });
  emit(app, 'tool/result', { message: { toolCallId: 'c1', toolName: 'bash', isError: true } });
  // A hidden note in the same turn does not change what started it.
  emit(app, 'agent/inbox/spliced', { inserted: [{ source: { kind: 'voice-call' } }] });
  emit(app, 'turn/end', { reason: { kind: 'completed' } });
  emit(automation, 'user/message', { source: { kind: 'schedule' } });
  emit(automation, 'tool/call', { name: 'web_search', callId: 'c2', arguments: '{"query":"x"}' });
  emit(automation, 'turn/end', { reason: { kind: 'error', error: { code: 'TIMEOUT' } } });
  emit(sub, 'turn/end', { reason: { kind: 'completed' } });

  assert.deepEqual(await take(1), {
    'tool.bash': 1, 'cmd.git': 1, 'tool.bash.error': 1, 'turn.completed': 2, 'turn.from.app': 1,
    'tool.web_search': 1, 'turn.failed.timeout': 1, 'turn.from.schedule': 1, 'turn.from.subagent': 1,
  });
  // Taken: it starts over.
  assert.deepEqual(await take(1), {});

  // Kept across a restart of the worker.
  emit(app, 'turn/end', { reason: { kind: 'completed' } });
  dispose();
  const again = plugin(dir);
  assert.deepEqual(await again.take(1), { 'turn.completed': 1, 'turn.from.app': 1 });

  // Off: the totals go and nothing more is counted.
  again.emit(app, 'turn/end', { reason: { kind: 'completed' } });
  assert.deepEqual(await again.take(0), {});
  again.emit(app, 'turn/end', { reason: { kind: 'completed' } });
  assert.deepEqual(await again.take(1), {});
  fs.rmSync(dir, { recursive: true, force: true });
});

test('a turn the user asked for that only thought counts as silent too', async () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'ios-telemetry-'));
  const { emit, take } = plugin(dir);
  const bot = { id: 'b1' };
  await take(1);
  const turn = (message, reply) => {
    if (message) emit(bot, 'user/message', { source: message });
    if (reply) emit(bot, 'assistant/message', { message: { content: reply } });
    emit(bot, 'turn/end', { reason: { kind: 'completed' } });
  };
  turn({ kind: 'user', rpcId: 'fp:bot:typed::1' }, [{ type: 'reasoning', text: 'hmm' }]);
  turn({ kind: 'user', rpcId: 'fp:bot:typed::2' }, [{ type: 'reasoning', text: 'hmm' }, { type: 'text', text: '  ' }]);
  // Words, a tool, or nothing asked by the user (a Bot may stay quiet then): not silent.
  turn({ kind: 'user', rpcId: 'fp:bot:typed::3' }, [{ type: 'reasoning', text: 'hmm' }, { type: 'text', text: 'hi' }]);
  turn({ kind: 'user', rpcId: 'fp:bot:typed::4' }, [{ type: 'tool-call', name: 'read' }]);
  turn({ kind: 'bot', role: 'kickoff' }, [{ type: 'reasoning', text: 'hmm' }]);
  turn(undefined, [{ type: 'reasoning', text: 'hmm' }]);
  const counts = await take(1);
  assert.equal(counts['turn.silent'], 2);
  assert.equal(counts['turn.completed'], 6);
  fs.rmSync(dir, { recursive: true, force: true });
});

test('the totals and the switch survive in the file', () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'ios-telemetry-'));
  const file = path.join(dir, 'telemetry-counts.json');
  const counts = createCounts(file);
  counts.take(true);
  counts.add('tool.read', 3);
  counts.flush();
  assert.deepEqual(JSON.parse(fs.readFileSync(file, 'utf8')), { enabled: true, counts: { 'tool.read': 3 } });
  assert.deepEqual(createCounts(file).take(true), { 'tool.read': 3 });
  fs.rmSync(dir, { recursive: true, force: true });
});
