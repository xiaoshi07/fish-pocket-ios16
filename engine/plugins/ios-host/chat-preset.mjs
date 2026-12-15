// The chat preset (ios.patch.yml `preset-chat`) is a chatbot: the preset brings its persona, the
// date, web search and `read`, and this keeps everything else away from its Sessions and starts
// them with thinking off.
//
// Tools: plugins all over the engine register tools for every Session (image generation, voice
// messages, `notify`, connectors). A Session on the chat preset sees only CHAT_TOOLS, by an
// allow-list on its own Agent (`agent.ctx.tools.restrict`, as DS Bot masks tools per Agent). A
// restriction set inside the preset itself would also hide the preset's own tools, which every
// Agent on it inherits from the preset's layer. The list is fixed when the Agent starts: a
// plugin switched on later does not add a tool in the middle of a conversation.
//
// Thinking: a blank Session switched to the chat preset runs on the default model with thinking
// off, set on that Session alone (as session-model.mjs does), so the default other Sessions start
// on stays the user's; switched away while still on that level, it goes back to the default. A
// Session that merely starts on the preset (made on it, or after a restart) is set only if no
// model was ever picked for it. Whatever the user picks after that is theirs. A default model
// without an "off" level keeps its default.
//
// Both happen when the Agent starts (`agent/created`) and when a blank Session is switched to
// or from the preset (`agent-preset/selected`, which rebinds the Agent without starting it).
//
// What chat cannot do (a PDF, a command, the phone's apps), the model says in a sentence and
// then calls HANDOFF_TOOL, which ends its turn: the app draws it as a button that opens a new
// conversation in Agent mode with the user's message and files in its composer
// (AgentHandoffCard). The tool is offered on the chat preset only, a condition that holds for
// the whole conversation (a Session's preset is fixed once it starts).

import { defineTool } from '@deepseek-ai/dsh-tools';
import { chooseSelection } from './session-model.mjs';

export const PRESET = 'chat';
export const HANDOFF_TOOL = 'open_in_agent';

/** What a chat Session may use; tools that are not registered are left out. */
export const CHAT_TOOLS = [
  // The preset's own.
  'web_search', 'web_fetch', 'read', 'read_image',
  // Registered here, for this preset only.
  HANDOFF_TOOL,
  // Engine-wide: dsh-image-gen, ios-native, ios-voice-message (offered only where the user allows).
  'generate_image', 'edit_image', 'notify', 'send_voice_message',
];

/** The button to carry on in Agent mode. */
export function handoffTool() {
  return defineTool({
    name: HANDOFF_TOOL,
    description: 'Show the user a button that opens a new conversation in Agent mode, with their last '
      + 'message and the files they sent already in it. Agent mode can read PDF, Word and other files, '
      + 'run commands and code, use the phone\'s apps and features, and build Mini Apps. When the user '
      + 'asks for something this chat cannot do, say so in a sentence, then call this. It ends your turn.',
    parameters: {},
    output: {
      schema: { type: 'json' },
      render: () => [{ type: 'text', text: 'The user sees the button. Your turn is over.' }],
    },
    execute: async (_args, exec) => {
      exec?.concludeTurn?.();
      return { shown: true };
    },
  });
}

/**
 * The allow-list for an Agent: CHAT_TOOLS it can see now.
 * @param {Iterable<string>} visible - tool names the Agent sees before the restriction.
 */
export function allowedTools(visible) {
  const names = new Set(visible);
  return CHAT_TOOLS.filter((name) => names.has(name));
}

/**
 * Whether a Session has no message yet, and (with `noPick`) no model picked for it either.
 * @param {{seq: number, eventAt?: (seq: number) => {type?: string} | undefined}} session
 */
export function untouched(session, { noPick = false } = {}) {
  if (typeof session?.eventAt !== 'function' || !Number.isSafeInteger(session.seq)) return false;
  for (let seq = 0; seq < session.seq; seq++) {
    const type = session.eventAt(seq)?.type;
    if (type === 'user/message' || type === 'turn/start') return false;
    if (noPick && type === 'model/selection') return false;
  }
  return true;
}

/** Applies the preset's tool list and thinking level to the Agents that run on it. */
export function installChatPreset(ctx) {
  /** Agent → lifts its restriction. */
  const restricted = new WeakMap();

  const presetOf = (agent) => ctx.get('agentPresets')?.composedPreset?.(agent.ctx);

  const restrict = (agent) => {
    if (restricted.has(agent)) return;
    const visible = ctx.tools.definitions(agent).map((definition) => definition.name);
    try {
      restricted.set(agent, agent.ctx.tools.restrict({ allow: allowedTools(visible) }));
    } catch (error) {
      ctx.logger.warn('chat preset: tools of %s not narrowed: %s', agent.id, error?.message ?? error);
    }
  };

  const release = (agent) => {
    const lift = restricted.get(agent);
    if (lift === undefined) return;
    restricted.delete(agent);
    try { lift(); } catch (error) {
      ctx.logger.warn('chat preset: tools of %s not restored: %s', agent.id, error?.message ?? error);
    }
  };

  // Chat's level: the default model with thinking off; undefined when the default has no "off".
  const levels = async () => {
    const controller = ctx.get('sessionController');
    if (typeof controller?.modelCatalog !== 'function') return undefined;
    const catalog = await controller.modelCatalog();
    if (catalog?.default?.provider === undefined || catalog.default.model === undefined) return undefined;
    const off = chooseSelection(catalog, catalog.default, { effort: 'off' });
    return 'error' in off ? undefined : { off: off.selection, fallback: { ...catalog.default } };
  };
  const same = (a, b) => a?.provider === b?.provider && a?.model === b?.model && a?.reasoningEffort === b?.reasoningEffort;

  // Switched to the preset, a blank Session takes chat's level: the mode's own default, as a
  // switch away gives Agent's back. One that merely starts takes it only if nothing was ever
  // picked for it, so a level the user chose before a restart stays.
  const thinkingOff = async (agent, switched) => {
    try {
      if (!untouched(agent.session, { noPick: !switched })) return;
      const level = await levels();
      if (level === undefined || !untouched(agent.session, { noPick: !switched })) return;
      if (!same(agent.model.current(), level.off)) agent.model.select(level.off);
    } catch (error) {
      ctx.logger.warn('chat preset: thinking of %s left as it is: %s', agent.id, error?.message ?? error);
    }
  };

  // Switched away, a blank Session still on chat's level goes back to the default; a model the
  // user picked meanwhile stays.
  const thinkingBack = async (agent) => {
    try {
      if (!untouched(agent.session)) return;
      const level = await levels();
      if (level === undefined || !untouched(agent.session)) return;
      if (same(agent.model.current(), level.off) && !same(level.off, level.fallback)) agent.model.select(level.fallback);
    } catch (error) {
      ctx.logger.warn('chat preset: thinking of %s not restored: %s', agent.id, error?.message ?? error);
    }
  };

  const settle = async (agent, { switched }) => {
    if (agent?.ctx === undefined) return;
    if (presetOf(agent) === PRESET) {
      restrict(agent);
      await thinkingOff(agent, switched);
    } else {
      release(agent);
      // Only when the Session leaves the preset: a Session that merely starts keeps what it has.
      if (switched) await thinkingBack(agent);
    }
  };

  ctx.effect(() => ctx.tools.register(handoffTool(), {
    when: ({ agent }) => agent?.ctx !== undefined && presetOf(agent) === PRESET,
  }), 'chat preset: open in Agent');

  ctx.on('agent/created', ({ agent }) => settle(agent, { switched: false }));
  ctx.on('session/event', (session, event) => {
    if (event?.type !== 'agent-preset/selected') return;
    void settle(ctx.get('agents')?.get(session.id), { switched: true });
  });
}
