// The builtin @xrn1997/dsh-session-delete deletes conversations for 设置 → 已归档会话 and
// for a deleted Bot's chat (app/DshIOS/Models/SessionDeletion.swift). The app calls one of
// its routes, `POST /api/dsh-session-delete-api/apply`, with `delete` and then `purge`.
// This pins what the plugin does when it starts, so an upgrade that adds a model tool, a
// prompt or another service shows up here, and checks the request the app sends still
// reaches that route.
import test from 'node:test';
import assert from 'node:assert/strict';
import * as plugin from '@xrn1997/dsh-session-delete';

/** Apply the plugin to a stand-in host; returns its routes and every other thing it touched. */
function load() {
  const routes = new Map();
  const touched = [];
  const connection = {
    fetch: {
      register(spec) {
        for (const method of spec.methods) routes.set(`${method} ${spec.path}`, spec.fetch);
        return async () => {};
      },
    },
  };
  const ctx = new Proxy({}, {
    get(_, key) {
      switch (key) {
        case 'get': return (name) => { touched.push(`get ${name}`); return name === 'connection' ? connection : undefined; };
        case 'effect': return (fn) => { touched.push('effect'); fn(); };
        case 'inject': return (names) => { touched.push(`inject ${names}`); };
        case 'workspaceRegistry': return { list: () => [] };
        case 'fiber': return undefined;
        default: touched.push(`ctx.${String(key)}`); return undefined;
      }
    },
  });
  plugin.apply(ctx, undefined);
  return { routes, touched: [...new Set(touched)].sort() };
}

test('the plugin asks for the services it did when it was pinned, and gives the model nothing', () => {
  assert.equal(plugin.name, '@xrn1997/dsh-session-delete');
  assert.deepEqual([...plugin.inject].sort(), ['connection', 'storageDomain', 'workspaceRegistry']);
  const { routes, touched } = load();
  assert.deepEqual(touched, [
    'effect',
    'get agents',
    'get configEditor',
    'get connection',
    'inject agents',
  ], 'the plugin now touches something else at start-up: check it adds no tool, prompt or skill the model would see, then update this list');
  assert.ok([...routes.keys()].every((route) => / \/api\/dsh-session-delete-api\//.test(route)), [...routes.keys()].join(', '));
});

test('the route the app calls is still there and reads the app\'s body', async () => {
  const { routes } = load();
  const apply = routes.get('POST /api/dsh-session-delete-api/apply');
  assert.ok(apply, 'POST /api/dsh-session-delete-api/apply is gone');
  // An action it does not know is refused with the list of those it does: the three the app uses are in it.
  const response = await apply(new Request('http://127.0.0.1/api/dsh-session-delete-api/apply', {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ action: 'nothing', ids: ['a'] }),
  }));
  assert.equal(response.status, 400);
  const body = await response.json();
  assert.equal(body.ok, false);
  for (const action of ['delete', 'purge', 'restore']) assert.match(body.error.message, new RegExp(`\\b${action}\\b`));
});
