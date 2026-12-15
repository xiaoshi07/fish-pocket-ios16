// Connectors in an ordinary conversation. Outside services (GitHub, Notion, DeepWiki…) are DS Bot's
// connectors: it mounts each one the user connects as an MCP server for the whole engine, so every
// conversation gets its tools (`mcp__<id>__*`). A Bot asks for a missing one with DS Bot's own
// `request_connector` and card; an ordinary conversation had no way to. This is that way, as one
// fixed shell command, `connectors`, so the model's tool list stays as it is:
//
//   connectors                              the services, and which are connected
//   connectors connect <id> [--purpose …]   a card under this command that connects it
//
// The card is the same record as a device command's (`plugin:ios-native/device`, filed under the
// `bash` call), so the app draws it under the command like the cards that switch a capability on.
// It reads the connector's state as it is now, opens the connector's page in a tap, and once the
// service is connected offers 「继续」, which sends the agent a message to go on.
//
// The connector list is DS Bot's, which the app reads already for its 连接器 page. The app sends it
// here, with which sessions are Bot chats, when it connects and whenever it changes:
//
//   POST /api/ios-connectors/catalog
//     { connectors: [{ id, name, about?, state }], bots: [sessionId] }  → { ok: true }
//
// It is kept in `<DSH_IOS_DATA>/connectors.json`: the engine restarts on its own (a plugin change, a
// crash), and the app, which sent it already, does not send it again.
import fs from 'node:fs';
import path from 'node:path';
import { appendPluginRecord } from '@deepseek-ai/dsh-session';
import { DEVICE_RECORD } from '../ios-native/cli.mjs';
import { cardSeen } from '../ios-native/turn-source.mjs';
import { optionHelp, parseOptions } from '../../runtime/cli-arguments.mjs';

export const ROUTE = '/api/ios-connectors';

/** The app's last word; undefined until it has spoken. */
let catalog;

/** Replace the list with what the app sent, or say what is wrong with it. */
export function applyCatalog(body) {
  const text = (value) => typeof value === 'string' && value.trim() !== '';
  const bots = body?.bots ?? [];
  if (body === null || typeof body !== 'object' || !Array.isArray(body.connectors)
    || !body.connectors.every((row) => row && typeof row === 'object' && text(row.id) && text(row.name)
      && typeof row.state === 'string' && (row.about === undefined || typeof row.about === 'string'))
    || !Array.isArray(bots) || !bots.every((id) => typeof id === 'string')) {
    return 'expected { connectors: [{ id, name, about?, state }], bots?: [sessionId] }';
  }
  catalog = {
    connectors: body.connectors.map(({ id, name, about, state }) => ({ id, name, about: about ?? '', state })),
    bots: new Set(body.bots ?? []),
  };
  return undefined;
}

export function resetCatalog() { catalog = undefined; }

/** Where the app's last list is kept, or undefined off the phone (no data directory). */
export function catalogFile(data = process.env.DSH_IOS_DATA) {
  return data ? path.join(data, 'connectors.json') : undefined;
}

/** The list the app sent before a restart, or nothing when there is none or it is unreadable. */
export function restoreCatalog(file = catalogFile()) {
  if (catalog !== undefined || file === undefined) return;
  let body;
  try { body = JSON.parse(fs.readFileSync(file, 'utf8')); } catch { return; }
  applyCatalog(body);
}

function keepCatalog(body, file = catalogFile()) {
  if (file === undefined) return;
  try {
    fs.writeFileSync(`${file}.tmp`, JSON.stringify(body));
    fs.renameSync(`${file}.tmp`, file);
  } catch { /* kept in memory; the app sends it again when it next changes */ }
}

// What DS Bot's states mean to the agent, as a label in the list and as what the service is now.
// `off` is simply not connected; the rest are connected, or were, and want the user.
const STATES = {
  ready: ['connected', 'is connected'],
  connecting: ['connecting', 'is still connecting'],
  'needs-sign-in': ['needs signing in again', 'needs signing in again'],
  'needs-client': ['needs setting up', 'needs setting up'],
  error: ['connected, but failing', 'is connected but failing'],
};
const label = (state) => STATES[state]?.[0] ?? 'not connected';
const now = (name, state) => `${name} ${STATES[state]?.[1] ?? 'is not connected'}`;

/** The first sentence of a connector's description: what it is for, in one line. */
const summary = (text) => (/^[\s\S]*?[.!?](?=\s|$)/.exec(text)?.[0] ?? text).replace(/\s+/g, ' ').trim();

const OPTIONS = { purpose: { type: 'string', description: "One short line for the user: what you need it for, in the user's language" } };

const USAGE = [
  'connectors                                   the services the user can connect, and which are connected',
  'connectors connect <id> [--purpose <text>]   a card under this command that connects one',
  ...optionHelp(OPTIONS),
].join('\n');

function listing(connectors) {
  // Under its heading a plain connected or not-connected one needs no word on its state.
  const line = ({ id, name, about, state }) => `  ${id} — ${name}${state === 'off' || state === 'ready' ? '' : ` (${label(state)})`}${about ? ': ' + summary(about) : ''}`;
  const connected = connectors.filter(({ state }) => state === 'ready');
  const rest = connectors.filter(({ state }) => state !== 'ready');
  return [
    ...(connected.length ? ['Connected; their tools are mcp__<id>__*:', ...connected.map(line), ''] : []),
    ...(rest.length ? ['Not connected; `connectors connect <id>` shows the user a card for one:', ...rest.map(line)] : []),
  ].join('\n').trim();
}

// Measured with DeepSeek V4 Flash for the permission cards (ios-native/refusals.mjs): a sentence
// to imitate keeps it to one line, where a list of don'ts did not.
const stop = (name) => 'Your whole reply about this is one short sentence in the user\'s language, like '
  + `"${name} isn't connected yet; the card above connects it." Add nothing else about it: no steps, `
  + 'no button names, no "tell me once it is connected", no plan for afterwards; the card sends the '
  + 'go-ahead itself. Then stop, and do not use it until they say it is connected.';

/**
 * Run `connectors` for the conversation `owner` is in.
 * @param argv - the command's arguments.
 * @param owner - the action caller: the agent, and the `bash` call the card goes under.
 * @param list - the app's list; the one it sent by default.
 * @returns what the command prints.
 */
export function runConnectors(argv, owner, list = catalog) {
  const [verb, ...rest] = argv;
  if (verb === '--help' || verb === 'help' || (verb === 'connect' && rest[0] === '--help')) return USAGE;
  const session = owner?.agent?.session;
  if (list !== undefined && session?.id !== undefined && list.bots.has(session.id)) {
    throw new Error('this is a Bot chat: use list_connectors, and request_connector to ask the user for one.');
  }
  if (list === undefined) {
    throw new Error('the app has not shared its connectors yet. The user connects services on the Connectors page of the app\'s Explore tab.');
  }
  if (verb === undefined || verb === 'list') return listing(list.connectors);
  if (verb !== 'connect') throw new Error(`unknown action ${verb}\n\nUsage:\n${USAGE}`);
  let wanted;
  let options;
  try {
    [wanted] = rest;
    if (wanted === undefined || wanted.startsWith('--')) throw new Error('name the connector: connectors connect <id>');
    options = parseOptions(rest.slice(1), OPTIONS, []);
  } catch (error) {
    throw new Error(`${error.message}\n\nUsage:\n${USAGE}`);
  }
  const key = wanted.toLowerCase();
  const connector = list.connectors.find(({ id }) => id.toLowerCase() === key)
    ?? list.connectors.find(({ name }) => name.toLowerCase() === key);
  if (connector === undefined) throw new Error(`no connector named ${wanted}. \`connectors\` lists them.`);
  const { id, name } = connector;
  if (connector.state === 'ready') return `${name} is already connected; use its tools (mcp__${id}__*).`;
  const purpose = typeof options.purpose === 'string' ? options.purpose.trim().slice(0, 300) : '';
  const callId = owner?.callId;
  if (session && callId) {
    try {
      appendPluginRecord(session, DEVICE_RECORD, {
        callId, capability: 'connectors', card: { kind: 'connector', id, name, ...(purpose ? { purpose } : {}) },
      });
    } catch {
      // A session that cannot take a record (closing, read-only) just shows no card.
    }
  }
  if (session && callId && cardSeen(session)) {
    return `${now(name, connector.state)}. The user now sees a card right under this command that connects it in a tap or two. ${stop(name)}`;
  }
  return `${now(name, connector.state)}, and the user is not looking at this conversation in the app right now. `
    + `Tell them to connect ${name} on the Connectors page of the app's Explore tab, `
    + 'and go on without it until they say it is done.';
}

const json = (value, status = 200) =>
  new Response(JSON.stringify(value), { status, headers: { 'content-type': 'application/json' } });

export default class IosConnectors {
  static inject = ['connection'];

  constructor(ctx) {
    restoreCatalog();
    ctx.effect(() => ctx.connection.fetch.register({
      path: `${ROUTE}/catalog`,
      methods: ['POST'],
      requestBody: 'buffered',
      fetch: async (request) => {
        let body;
        try { body = await request.json(); } catch { body = undefined; }
        const problem = applyCatalog(body);
        if (problem !== undefined) return json({ error: { kind: 'invalid', message: problem } }, 400);
        keepCatalog(body);
        return json({ ok: true });
      },
    }), 'ios-connectors: catalog');
    ctx.effect(() => () => resetCatalog(), 'ios-connectors: catalog reset');
  }
}
