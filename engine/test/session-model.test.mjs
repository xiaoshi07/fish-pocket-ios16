import assert from 'node:assert/strict';
import { test } from 'node:test';
import { ROUTE, chooseSelection, installSessionModel } from '../plugins/ios-host/session-model.mjs';

const catalog = {
  default: { provider: 'fish-pocket', model: 'flash' },
  groups: [
    { id: 'fish-pocket', models: [
      { id: 'flash', reasoning: { efforts: [{ id: 'low' }, { id: 'high' }], defaultEffort: 'high' } },
      { id: 'plain' },
    ] },
    { id: 'openrouter', models: [{ id: 'vendor/name', reasoning: { efforts: [{ id: 'medium' }] } }] },
  ],
};

test('a model and a level of it', () => {
  assert.deepEqual(chooseSelection(catalog, undefined, { model: 'fish-pocket/flash', effort: 'low' }),
    { selection: { provider: 'fish-pocket', model: 'flash', reasoningEffort: 'low' } });
  // A model id may hold a slash of its own: the provider is what comes before the first.
  assert.deepEqual(chooseSelection(catalog, undefined, { model: 'openrouter/vendor/name' }),
    { selection: { provider: 'openrouter', model: 'vendor/name' } });
});

test('a level alone applies to the model the session runs on', () => {
  const current = { provider: 'fish-pocket', model: 'flash', reasoningEffort: 'high' };
  assert.deepEqual(chooseSelection(catalog, current, { effort: 'low' }),
    { selection: { provider: 'fish-pocket', model: 'flash', reasoningEffort: 'low' } });
});

test('what the catalog does not list is refused, saying what is there', () => {
  assert.equal(chooseSelection(catalog, undefined, { model: 'fish-pocket/gone' }).error.kind, 'not-found');
  assert.equal(chooseSelection(catalog, undefined, { model: 'flash' }).error.kind, 'invalid-argument');
  const level = chooseSelection(catalog, undefined, { model: 'fish-pocket/flash', effort: 'max' }).error;
  assert.equal(level.kind, 'invalid-argument');
  assert.match(level.message, /low, high/);
  assert.match(chooseSelection(catalog, undefined, { model: 'fish-pocket/plain', effort: 'low' }).error.message, /no thinking levels/);
});

/** The route with a session whose model selections are recorded, and nothing saved as the default. */
function route({ current } = {}) {
  const routes = new Map();
  const selected = [];
  const ctx = {
    effect: (run) => run(),
    connection: { fetch: { register: (entry) => { routes.set(entry.path, entry); return () => {}; } } },
    get: (name) => name === 'sessionController' ? {
      resolveAgent: async (id) => id === 'gone' ? { error: new Error('no such session') } : {
        agent: { model: { current: () => current, select: (selection) => selected.push({ id, selection }) } },
      },
      modelCatalog: async () => catalog,
      selectModel: () => assert.fail('selectModel saves the default; the route must not use it'),
    } : name === 'llm' ? { resolveCallConfig: async () => ({}) } : undefined,
  };
  installSessionModel(ctx);
  const post = async (body) => {
    const response = await routes.get(ROUTE).fetch(new Request(`http://x${ROUTE}`, { method: 'POST', body: JSON.stringify(body) }));
    return { status: response.status, body: await response.json() };
  };
  return { post, selected };
}

test('the route records the selection in the session only', async () => {
  const { post, selected } = route();
  const answer = await post({ sessionId: 's1', model: 'fish-pocket/flash', effort: 'high' });
  assert.equal(answer.status, 200);
  assert.deepEqual(selected, [{ id: 's1', selection: { provider: 'fish-pocket', model: 'flash', reasoningEffort: 'high' } }]);
});

test('a level alone falls back to the default when the session has picked nothing', async () => {
  const { post, selected } = route();
  assert.equal((await post({ sessionId: 's1', effort: 'low' })).status, 200);
  assert.deepEqual(selected[0].selection, { provider: 'fish-pocket', model: 'flash', reasoningEffort: 'low' });
});

test('the route refuses what it cannot do', async () => {
  const { post, selected } = route();
  assert.equal((await post({ sessionId: 's1' })).status, 400);
  assert.equal((await post({ sessionId: 'gone', model: 'fish-pocket/flash' })).status, 404);
  const missing = await post({ sessionId: 's1', model: 'fish-pocket/gone' });
  assert.equal(missing.status, 404);
  assert.equal(missing.body.error.kind, 'not-found');
  assert.equal(selected.length, 0);
});
