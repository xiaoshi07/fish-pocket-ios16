// Whether the person the agent is answering is looking at this conversation in the app, so a card
// the app puts under a command reaches them. True when the message the turn answers was typed in
// the app: an ordinary conversation, a Bot chat, the 「继续」 a permission card sends. False when it
// came from somewhere the card does not show: a chat app (WeChat, Telegram…) through DS Bot, an
// automation, a group chat passing a message on to a member, another agent, a webhook. Also false
// in a subagent, whose page the user is not watching, and on a voice call, where the agent's words
// are spoken and the screen is the call.
import { onCall } from '../ios-call/index.mjs';

/** Message sources that start a turn nobody is watching in the app. */
const ELSEWHERE = new Set([
  'schedule', 'bot', 'agent-message', 'team-message', 'webhook', 'goal', 'tool-jobs',
  'cordis-host-runner', 'api', 'voice-call-idle',
]);

/** Per session: how far its log was read, and what the latest asking message said. */
const seen = new WeakMap();

/**
 * Whether the message the session is answering was typed in the app. Read incrementally: only
 * the events since the last look. Messages that answer something already under way (a hidden
 * context note, a retry, an answer to the agent's own question) keep what the turn was before.
 */
function askedInApp(session) {
  let entry = seen.get(session);
  if (entry === undefined) {
    entry = { offset: 0, inApp: false };
    seen.set(session, entry);
  }
  if (typeof session.snapshotEvents !== 'function' || entry.offset === session.seq) return entry.inApp;
  for (const event of session.snapshotEvents(entry.offset)) {
    const messages = event.type === 'user/message' ? [event.data]
      : event.type === 'agent/inbox/spliced' ? event.data?.inserted ?? [] : [];
    for (const message of messages) {
      const kind = message?.source?.kind;
      if (kind === 'user') {
        const rpcId = message.source.rpcId;
        entry.inApp = !(typeof rpcId === 'string' && rpcId.startsWith('im:'));
      } else if (ELSEWHERE.has(kind)) {
        entry.inApp = false;
      }
    }
  }
  entry.offset = session.seq;
  return entry.inApp;
}

/** Whether a card under a command in this session's current turn will be seen. */
export function cardSeen(session) {
  if (session === undefined || session === null) return false;
  if (session.header?.origin === 'subagent') return false;
  try {
    if (onCall(session.id)) return false;
    return askedInApp(session);
  } catch {
    return false;
  }
}
