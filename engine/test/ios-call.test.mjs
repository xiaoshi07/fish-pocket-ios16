import assert from 'node:assert/strict';
import { afterEach, test } from 'node:test';
import IosCall, { ENDED, IDLE_PROMPT, IDLE_SOURCE, LEASE_MS, NOTE, SOURCE, onCall, setCall } from '../plugins/ios-call/index.mjs';

/** A context that keeps the routes and the pre-step handler the plugin registers, with live agents
 * that record what is queued for them. */
function fakeContext() {
  const routes = new Map();
  const handlers = new Map();
  const disposers = [];
  const queued = [];
  let initiated = false;
  const ctx = {
    get: (name) => name === 'sessionController' ? {
      resolveAgent: async (sessionId) => sessionId === 'gone'
        ? { error: new Error('no such session') }
        : { agent: { followup: (message) => queued.push({ sessionId, message, initiated }) } },
    } : undefined,
    agents: { withoutInitiator: (run) => { initiated = true; try { return run(); } finally { initiated = false; } } },
    effect: (run) => { const dispose = run(); if (typeof dispose === 'function') disposers.push(dispose); },
    on: (name, handler) => { handlers.set(name, handler); },
    connection: { fetch: { register: (route) => { routes.set(route.path, route); return () => routes.delete(route.path); } } },
  };
  new IosCall(ctx);
  return { routes, queued, preStep: handlers.get('agent/pre-step'), dispose: () => disposers.forEach((d) => d()) };
}

const state = (routes, body) => routes.get('/api/ios-call/state').fetch(
  new Request('http://x/api/ios-call/state', { method: 'POST', body: typeof body === 'string' ? body : JSON.stringify(body) }),
);

const idle = (routes, body) => routes.get('/api/ios-call/idle').fetch(
  new Request('http://x/api/ios-call/idle', { method: 'POST', body: typeof body === 'string' ? body : JSON.stringify(body) }),
);

/** One pre-step pass for `sessionId` with the given proposal; `history` is what the model sees. */
const step = (preStep, sessionId, { number = 1, messages = [{ role: 'user', content: [] }], kind = 'proceed', aborted = false, history } = {}) =>
  preStep(
    { agent: { session: history === undefined ? { id: sessionId } : { id: sessionId, deriveMessages: () => history } }, step: number, signal: { aborted } },
    async () => ({ kind, messages }),
  );

/** A conversation that keeps what each turn added, as the session's history would. */
function conversation(preStep, sessionId) {
  const history = [];
  return async () => {
    const decision = await step(preStep, sessionId, { history });
    history.push(...decision.messages);
    return decision.messages.slice(1).map((message) => message.content[0].text);
  };
}

let dispose = () => {};
afterEach(() => dispose());

test('a session on a call gets the note after its messages, of its own source kind', async () => {
  const plugin = fakeContext();
  dispose = plugin.dispose;
  const response = await state(plugin.routes, { sessionId: 's1', active: true });
  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), { ok: true });

  const proposed = [{ role: 'user', content: [{ type: 'text', text: '你好' }] }];
  const decision = await step(plugin.preStep, 's1', { messages: proposed });
  assert.equal(decision.messages.length, 2);
  assert.equal(decision.messages[0], proposed[0]);
  const note = decision.messages[1];
  assert.equal(note.role, 'user');
  assert.equal(note.source.kind, SOURCE);
  assert.equal(note.content[0].text, NOTE);
});

test('other sessions, later steps, retries and rejections are left alone', async () => {
  const plugin = fakeContext();
  dispose = plugin.dispose;
  await state(plugin.routes, { sessionId: 's1', active: true });
  assert.equal((await step(plugin.preStep, 's2')).messages.length, 1);
  assert.equal((await step(plugin.preStep, 's1', { number: 2 })).messages.length, 1);
  assert.equal((await step(plugin.preStep, 's1', { messages: [] })).messages.length, 0);
  assert.equal((await step(plugin.preStep, 's1', { kind: 'reject' })).messages.length, 1);
  assert.equal((await step(plugin.preStep, 's1', { aborted: true })).messages.length, 1);
});

test('hanging up ends the note at once', async () => {
  const plugin = fakeContext();
  dispose = plugin.dispose;
  await state(plugin.routes, { sessionId: 's1', active: true });
  await state(plugin.routes, { sessionId: 's1', active: false });
  assert.equal((await step(plugin.preStep, 's1')).messages.length, 1);
});

test('a call the app stopped renewing lapses', () => {
  setCall('s3', true, 1_000);
  assert.equal(onCall('s3', 1_000 + LEASE_MS - 1), true);
  setCall('s3', true, 50_000);
  assert.equal(onCall('s3', 1_000 + LEASE_MS + 1), true, 'renewing moves the lapse');
  assert.equal(onCall('s3', 50_000 + LEASE_MS), false);
  assert.equal(onCall('s3', 0), false, 'a lapsed call is forgotten');
});

test('a malformed request is refused', async () => {
  const plugin = fakeContext();
  dispose = plugin.dispose;
  assert.equal((await state(plugin.routes, 'not json')).status, 400);
  assert.equal((await state(plugin.routes, { sessionId: '', active: true })).status, 400);
  assert.equal((await state(plugin.routes, { sessionId: 's1' })).status, 400);
});

test('one note per call, again only when condensed away, and one line when it is over', async () => {
  const plugin = fakeContext();
  dispose = plugin.dispose;
  const turn = conversation(plugin.preStep, 's4');
  assert.deepEqual(await turn(), [], 'no call, nothing added');
  await state(plugin.routes, { sessionId: 's4', active: true });
  assert.deepEqual(await turn(), [NOTE]);
  assert.deepEqual(await turn(), [], 'the note is still in the history');
  assert.deepEqual(await turn(), []);
  await state(plugin.routes, { sessionId: 's4', active: false });
  assert.deepEqual(await turn(), [ENDED]);
  assert.deepEqual(await turn(), []);
  await state(plugin.routes, { sessionId: 's4', active: true });
  assert.deepEqual(await turn(), [NOTE], 'a new call after the end line gets the note again');
});

test('a note condensed out of the history comes back', async () => {
  const plugin = fakeContext();
  dispose = plugin.dispose;
  await state(plugin.routes, { sessionId: 's5', active: true });
  const history = [];
  const first = await step(plugin.preStep, 's5', { history });
  history.push(...first.messages);
  assert.equal(first.messages.length, 2);
  history.length = 0; // a checkpoint replaced everything
  assert.equal((await step(plugin.preStep, 's5', { history })).messages.length, 2);
});

test('a quiet call wakes the model with a message of its own source kind, queued as a follow-up', async () => {
  const plugin = fakeContext();
  dispose = plugin.dispose;
  await state(plugin.routes, { sessionId: 's1', active: true });
  const response = await idle(plugin.routes, { sessionId: 's1' });
  assert.equal(response.status, 200);
  assert.equal(plugin.queued.length, 1);
  const [{ sessionId, message, initiated }] = plugin.queued;
  assert.equal(sessionId, 's1');
  assert.equal(initiated, true, 'queued outside any initiator, as scheduled tasks queue theirs');
  assert.equal(message.role, 'user');
  assert.equal(message.source.kind, IDLE_SOURCE);
  assert.equal(message.content[0].text, IDLE_PROMPT);

  // The turn it starts is on the call: the note follows it.
  const decision = await step(plugin.preStep, 's1', { messages: [message] });
  assert.deepEqual(decision.messages.map((m) => m.source.kind), [IDLE_SOURCE, SOURCE]);
});

test('only a session on a call is woken', async () => {
  const plugin = fakeContext();
  dispose = plugin.dispose;
  assert.equal((await idle(plugin.routes, { sessionId: 's1' })).status, 409);
  await state(plugin.routes, { sessionId: 'gone', active: true });
  assert.equal((await idle(plugin.routes, { sessionId: 'gone' })).status, 409);
  assert.equal((await idle(plugin.routes, 'not json')).status, 400);
  assert.equal(plugin.queued.length, 0);
});
