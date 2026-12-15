// Usage statistics of what the agent does, in every session: the tools it calls, how its turns
// end, and what started each turn. The app records what the user does itself
// (app/DshIOS/Core/Telemetry.swift), but most of what the agent does happens where no page of the
// app is open: an automation's run, a message from a chat app, a group's members, a Bot's work in
// the background. So it is counted here, where every session's events pass, and the app takes the
// totals each time it sends its statistics.
//
// Names only, never what was written: a tool's name, and for `bash` the command when it is one of
// the app's own or a common runtime (`cmd.git`, `cmd.device.calendar`); never its arguments.
// Counts only while the app says the statistics are on: off, nothing is counted and the totals go.
//
// GET /api/ios-telemetry?enabled=1 answers `{counts: {name: n}}` and starts over from zero (the
// app keeps what it took until it is sent); ?enabled=0 stops counting and drops the totals.
// The totals and the switch are kept in $DSH_IOS_DATA/telemetry-counts.json: the engine restarts
// its worker now and then, and an automation may run long before the app next looks.
import fs from 'node:fs';
import path from 'node:path';

const ROUTE = '/api/ios-telemetry';
const FILE = 'telemetry-counts.json';
/** The longest the totals wait in memory before they are written. */
const SAVE_AFTER_MS = 5_000;

/** The app's own commands and the common runtimes, counted by name; any other command is not. */
export const COMMANDS = new Set([
  'device', 'browser', 'mini-app', 'connectors', 'end-call', 'desk-pet', 'open', 'xdg-open',
  'python', 'python3', 'pip', 'pip3', 'node', 'pnpm', 'pnpx', 'git', 'ffmpeg', 'ffprobe', 'curl',
]);
/** `device <capability>`: the capabilities of the `device` command (engine/skills/device/SKILL.md). */
export const CAPABILITIES = new Set([
  'alarm', 'calendar', 'clipboard', 'compose', 'contacts', 'device_info', 'files', 'health', 'homekit',
  'image_analysis', 'location', 'maps', 'music', 'open_url', 'photos', 'reminders', 'text_analysis',
  'transcribe_audio', 'weather',
]);

const NAME = /^[a-z][a-z0-9_]{0,31}$/;

/** The counters a tool call adds: `tool.<name>` (a connector's tools as `tool.mcp`, a name out of
 * shape as `tool.other`), and for `bash` the command run: `cmd.<command>`, `cmd.device.<capability>`. */
export function toolCounters(name, args) {
  if (typeof name !== 'string') return ['tool.other'];
  if (name.startsWith('mcp__')) return ['tool.mcp'];
  const base = name.split('__').pop();
  const tool = base === 'vault_shell' ? 'bash' : base;
  if (!NAME.test(tool)) return ['tool.other'];
  const keys = [`tool.${tool}`];
  if (tool !== 'bash') return keys;
  let command;
  try {
    command = (typeof args === 'string' ? JSON.parse(args) : args)?.command;
  } catch {
    return keys;
  }
  if (typeof command !== 'string') return keys;
  const words = command.split(/[ \n\t]+/).filter(Boolean);
  const first = words[0]?.split('/').filter(Boolean).pop();
  if (first === 'device' && words.length > 1 && CAPABILITIES.has(words[1])) keys.push(`cmd.device.${words[1]}`);
  else if (COMMANDS.has(first)) keys.push(`cmd.${first}`);
  return keys;
}

/** An exhausted balance at a relay comes back as a bad key; its fixed wording says otherwise. */
const QUOTA_MARKERS = ['insufficient_user_quota', 'pre_consume_token_quota_failed', '该令牌额度已用尽'];

/** How a turn ended, as the app has always named it: `turn.completed`, `turn.failed.<code>`… Nil for a fork. */
export function turnCounter(reason) {
  const kind = reason?.kind;
  if (kind === 'forked') return undefined;
  let code;
  if (kind === 'error') {
    code = reason.error?.code ?? 'unknown';
    if (code === 'AUTH' && QUOTA_MARKERS.some((marker) => String(reason.error?.message ?? '').includes(marker))) code = 'QUOTA';
  } else if (kind === 'aborted' && reason.reason?.kind === 'hook' && reason.reason?.reason === 'deepseek-account/signed-out') {
    code = 'ACCOUNT_SIGNED_OUT';
  } else if (kind === 'interrupted') {
    code = 'INTERRUPTED';
  }
  if (code !== undefined) return `turn.failed.${String(code).toLowerCase().replace(/[^a-z0-9_-]/g, '_').slice(0, 32) || 'unknown'}`;
  return `turn.${typeof kind === 'string' && NAME.test(kind) ? kind : 'ended'}`;
}

/** Sources that start a turn of their own; any other message (a hidden note, an answer to the
 * agent's own question) answers the turn already under way and keeps what started it. */
const STARTERS = new Set([
  'user', 'schedule', 'bot', 'voice-call-idle', 'agent-message', 'team-message', 'webhook', 'goal',
  'tool-jobs', 'cordis-host-runner', 'api',
]);

/** What started a turn, from the message it answers: the app (`fp:` request ids), a chat app
 * through DS Bot (`im:`), the Bot API (`api:`), another client (the web UI), an automation, a
 * group passing a message to a member, the rest of DS Bot's relays, the quiet call's nudge. */
export function starter(source) {
  const kind = source?.kind;
  if (!STARTERS.has(kind)) return undefined;
  if (kind === 'user') {
    const id = typeof source.rpcId === 'string' ? source.rpcId : '';
    if (id.startsWith('fp:')) return 'app';
    if (id.startsWith('im:')) return 'im';
    if (id.startsWith('api:')) return 'api';
    return 'web';
  }
  if (kind === 'schedule') return 'schedule';
  if (kind === 'bot') return source.role === 'room' ? 'group' : 'team';
  if (kind === 'voice-call-idle') return 'call-idle';
  return 'other';
}

/** The totals and the switch, kept in `file` (none in tests). */
export function createCounts(file) {
  let enabled = false;
  let counts = {};
  let timer;
  if (file) {
    try {
      const saved = JSON.parse(fs.readFileSync(file, 'utf8'));
      enabled = saved.enabled === true;
      if (saved.counts && typeof saved.counts === 'object') counts = saved.counts;
    } catch {}
  }
  const save = () => {
    clearTimeout(timer);
    timer = undefined;
    if (!file) return;
    try {
      fs.mkdirSync(path.dirname(file), { recursive: true });
      const tmp = `${file}.tmp`;
      fs.writeFileSync(tmp, JSON.stringify({ enabled, counts }));
      fs.renameSync(tmp, file);
    } catch {}
  };
  return {
    get enabled() { return enabled; },
    add(name, by = 1) {
      if (!enabled || typeof name !== 'string' || name.length > 48) return;
      counts[name] = (counts[name] ?? 0) + by;
      if (file && timer === undefined) {
        timer = setTimeout(save, SAVE_AFTER_MS);
        timer.unref?.();
      }
    },
    /** The app's switch; on, what was counted is handed over and counting starts over. */
    take(on) {
      const taken = on && enabled ? counts : {};
      enabled = on;
      counts = {};
      save();
      return taken;
    },
    flush: save,
  };
}

export default class IosTelemetry {
  static inject = ['connection'];

  constructor(ctx, config = {}) {
    const dir = config.dataDir ?? process.env.DSH_IOS_DATA;
    const counts = createCounts(dir ? path.join(dir, FILE) : undefined);
    /** Per session: what started its turn now, the tool calls not yet answered, and whether the
     * user's own message is in the turn and the model has answered anything but thinking. */
    const sessions = new WeakMap();
    const stateOf = (session) => {
      let state = sessions.get(session);
      if (!state) {
        state = { from: undefined, calls: new Map(), asked: false, answered: false };
        sessions.set(session, state);
      }
      return state;
    };

    ctx.on('session/event', (session, event) => {
      if (!counts.enabled || !event) return;
      const state = stateOf(session);
      switch (event.type) {
        case 'user/message':
        case 'agent/inbox/spliced': {
          const messages = event.type === 'user/message' ? [event.data] : event.data?.inserted ?? [];
          for (const message of messages) state.from = starter(message?.source) ?? state.from;
          if (event.type === 'user/message' && event.data?.source?.kind === 'user' && (event.surfaceOp ?? 'append') === 'append') state.asked = true;
          break;
        }
        case 'assistant/message': {
          const parts = event.data?.message?.content ?? [];
          if (parts.some((part) => part?.type === 'text' ? String(part.text ?? '').trim() !== '' : part?.type !== 'reasoning')) state.answered = true;
          break;
        }
        case 'tool/call': {
          state.answered = true;
          const keys = toolCounters(event.data?.name, event.data?.arguments);
          for (const key of keys) counts.add(key);
          if (event.data?.callId) state.calls.set(event.data.callId, keys[0]);
          break;
        }
        case 'tool/result': {
          const message = event.data?.message;
          const id = message?.toolCallId;
          const key = state.calls.get(id) ?? (message?.toolName ? toolCounters(message.toolName)[0] : undefined);
          state.calls.delete(id);
          if (key && (message?.isError || event.data?.error)) counts.add(`${key}.error`);
          break;
        }
        case 'turn/end': {
          const key = turnCounter(event.data?.reason);
          const silent = key === 'turn.completed' && state.asked && !state.answered;
          state.asked = false;
          state.answered = false;
          if (!key) break;
          counts.add(key);
          // The user asked and the model only thought: no words, nothing done (the app says so under it).
          if (silent) counts.add('turn.silent');
          const from = session.header?.origin === 'subagent' ? 'subagent' : state.from ?? 'other';
          counts.add(`turn.from.${from}`);
          state.calls.clear();
          break;
        }
        default:
          break;
      }
    });

    ctx.effect(() => () => counts.flush(), 'ios-telemetry: keep the totals');
    ctx.effect(() => ctx.connection.fetch.register({
      path: ROUTE,
      methods: ['GET'],
      requestBody: 'buffered',
      fetch: async (request) => {
        const on = new URL(request.url).searchParams.get('enabled') === '1';
        return new Response(JSON.stringify({ counts: counts.take(on) }), {
          status: 200,
          headers: { 'content-type': 'application/json; charset=utf-8', 'cache-control': 'no-store' },
        });
      },
    }), 'ios-telemetry: route');
  }
}
