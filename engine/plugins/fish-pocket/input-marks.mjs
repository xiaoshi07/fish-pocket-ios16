// The `x-fish-input` header the `fish-pocket` route sends with each chat
// request: which pieces of the request's newest messages the user sent, and in
// what form. DSH and DS Bot put a lot of their own in `role: "user"` messages
// (time and context notes, memory, relays between Bots, a group member's
// prompt), and once the messages are in OpenAI's shape nothing tells them apart
// from what the user wrote. The header says it, without changing the messages:
// what the model reads, the conversation history and the prefix cache stay the
// same, and the header holds no text of the user's, only where it is.
//
//   {"v":1,"run":2,"chat":"session",
//    "pieces":[{"m":1,"at":0,"len":5,"sha":"<16 hex>","form":"typed"}],
//    "images":[{"m":1,"i":0,"form":"camera"}],"files":[{"m":1,"i":0}]}
//
// - `run`: how many messages of role user or tool end the request (what came
//   in since the model last answered).
// - `m`: which of them, counted from the end (1 is the last message).
// - `at`, `len`: where the piece is in that message's text, in UTF-16 code
//   units. A message's text, as the request carries it, is its string content,
//   or the text of its parts joined with nothing in between, leaving out the
//   text part pi-ai writes in front of each picture.
// - `sha`: the first 16 hex digits of the piece's SHA-256 (UTF-8).
// - `json`: the piece is a JSON string literal (DSH quotes the user's words as
//   JSON in a scheduled message and in an answer); the user's words are its value.
// - `images`: the `i`-th picture part of message `m` (0 first) is the user's,
//   and where it came from; `files`: the `i`-th file handle in its text.
// - `form`: `typed`, `voice` (words spoken to the composer are in it), `call`
//   (said on a voice call), `app` (sent by the app for the user: continue,
//   regenerate, a Mini App), `answer` / `choice` (written / picked in answer
//   to the agent's question), `scheduled`, `im` and `api` (from an IM channel
//   or the Bot API through DS Bot), `unknown`. Pictures: `camera`, `library`,
//   `paste`, `share`, `file`, `drop`, `unknown`.
// - `chat`: `session`, `subagent`, `bot` (a chat with one Bot), `group` (a
//   group member's prompt); a round with no message of the user's takes the
//   chat of the user's newest message before it.
//
// Where the forms come from: the app writes them into the request id it mints
// for each prompt, `fp:<chat>:<form>:<where each attachment came from,
// comma-separated>:<uuid>`,
// which DSH keeps on the message as `source.rpcId`. When a message with a
// user's source reaches an agent's inbox, this module notes its text, its
// pictures and files (by attachment id) and their forms. A request is marked
// from those notes and the message sources DSH and DS Bot write: a user's
// message, a late answer (`user-question-reply`) or one in the result of
// `ask_user_question` / `ask_user`, a scheduled message, a new Bot's first
// prompt, and in a group member's prompt the user's lines of this round,
// found by the text the user sent to the group. Requests DSH and DS Bot make
// for themselves (titles, compaction, reading a picture) carry marks without
// pieces. The notes live in memory only: after a restart, a message noted
// before it is marked without its text.
import { createHash } from 'node:crypto';

export const INPUT_HEADER = 'x-fish-input';

export const TEXT_FORMS = ['typed', 'voice', 'call', 'app', 'answer', 'choice', 'scheduled', 'im', 'api', 'unknown'];
export const IMAGE_FORMS = ['camera', 'library', 'paste', 'share', 'file', 'drop', 'unknown'];
export const CHATS = ['session', 'subagent', 'bot', 'group'];

/** How many messages, texts and attachments are kept noted, and for how long. */
export const NOTES_MAX = 500;
export const NOTES_TTL_MS = 6 * 60 * 60 * 1000;

const ASK_TOOLS = new Set(['ask_user_question', 'ask_user']);
/** A file handle as dsh-llm writes it in place of a file (projectFilesToText). */
const FILE_HANDLE = /\[File "((?:[^"\\]|\\.)*)" \((\d+) bytes, sha256:([0-9a-f]+)\)/g;
/** Where a group member's prompt lists this round's lines (DS Bot's roomPrompt). */
const GROUP_ROUND = /(?:\n\n|^\[Group chat "[^\n]*\]\n)This round so far[^\n]*\n/;
/** A new Bot's first prompt, with the user's first message to it (DS Bot's roster). */
const FIRST_MESSAGE = /The user just created you and sent this first message:\n\n([\s\S]*)\n\nIntroduce yourself in one short line, then help with it\./;

/** The first 16 hex digits of a text's SHA-256 (UTF-8). */
export const pieceDigest = (text) => createHash('sha256').update(text).digest('hex').slice(0, 16);

/**
 * What a prompt's request id says: the app's own ids carry the kind of chat,
 * the form of the text and where each attachment came from, in order; DS Bot's IM and API
 * ids their channel. Any other id: an unknown form.
 */
export function requestForm(rpcId) {
  if (typeof rpcId !== 'string') return undefined;
  if (rpcId.startsWith('fp:')) {
    const parts = rpcId.split(':');
    if (parts.length >= 5) {
      const [, chat, form, sources] = parts;
      return {
        ...(CHATS.includes(chat) ? { chat } : {}),
        form: TEXT_FORMS.includes(form) ? form : 'unknown',
        origins: sources === '' ? [] : sources.split(',').map((source) => (IMAGE_FORMS.includes(source) ? source : 'unknown')),
      };
    }
  }
  if (rpcId.startsWith('im:')) return { form: 'im', origins: [] };
  if (rpcId.startsWith('api:')) return { form: 'api', origins: [] };
  return { form: 'unknown', origins: [] };
}

/** A bounded, expiring map: the oldest entries go first. */
class Recent {
  constructor(now) {
    this.now = now;
    this.entries = new Map();
  }

  set(key, value) {
    this.entries.delete(key);
    this.entries.set(key, { value, at: this.now() });
    while (this.entries.size > NOTES_MAX) this.entries.delete(this.entries.keys().next().value);
  }

  get(key) {
    const entry = this.entries.get(key);
    if (entry === undefined) return undefined;
    if (this.now() - entry.at > NOTES_TTL_MS) {
      this.entries.delete(key);
      return undefined;
    }
    return entry.value;
  }

  *[Symbol.iterator]() {
    for (const [key] of [...this.entries]) {
      const value = this.get(key);
      if (value !== undefined) yield [key, value];
    }
  }
}

/** What the user sent, noted as their messages reach an agent's inbox. */
export class InputNotes {
  constructor(now = Date.now) {
    this.messages = new Recent(now);
    this.texts = new Recent(now);
    this.images = new Recent(now);
    this.files = new Recent(now);
  }

  /** Notes a message, when its source is a user's prompt. */
  note(message) {
    const source = message?.source;
    if (message?.role !== 'user' || source?.kind !== 'user') return;
    const said = requestForm(source.rpcId);
    if (said === undefined) return;
    const content = Array.isArray(message.content) ? message.content : [];
    const texts = content.filter((block) => block?.type === 'text' && typeof block.text === 'string' && block.text !== '').map((block) => block.text);
    this.messages.set(message.id, { form: said.form, chat: said.chat, texts });
    // As DS Bot quotes the message in a group member's prompt.
    const line = texts.join('\n').trim();
    if (line !== '') this.texts.set(line, said.form);
    // The app lists an origin for each attachment, pictures and files, in the order sent.
    let attachment = 0;
    for (const block of content) {
      const id = block?.attachment?.attachmentId;
      if (typeof id !== 'string') continue;
      const origin = said.origins[attachment++] ?? 'unknown';
      if (block.type === 'image') this.images.set(id, origin);
      else if (block.type === 'file') this.files.set(fileDigest(id), true);
    }
  }
}

/** The part of an attachment id a file handle shows (dsh-llm's fileHandleText). */
const fileDigest = (attachmentId) => String(attachmentId).slice('sha256:'.length, 'sha256:'.length + 8);

/** Where each JSON literal of `values` stands in `json`, the text JSON.stringify wrote for them under `key`. */
function literalsAt(json, key, values, from = 0) {
  const listed = `"${key}":${JSON.stringify(values)}`;
  const at = json.indexOf(listed, from);
  if (at < 0) return [];
  let cursor = at + key.length + 4;
  return values.map((value) => {
    const literal = JSON.stringify(value);
    const found = { at: cursor, len: literal.length, value };
    cursor += literal.length + 1;
    return found;
  });
}

/** The user's choices and words in an answer to the agent's question (DSH's and DS Bot's JSON). */
function answerPieces(text) {
  let value;
  try {
    value = JSON.parse(text);
  } catch {
    return [];
  }
  const answers = value?.answers;
  if (!Array.isArray(answers)) return [];
  const pieces = [];
  let cursor = text.lastIndexOf('"answers":[');
  if (cursor < 0) return [];
  for (const answer of answers) {
    const json = JSON.stringify(answer);
    const at = text.indexOf(json, cursor);
    if (at < 0) break;
    if (Array.isArray(answer.selected) && answer.selected.every((label) => typeof label === 'string')) {
      for (const label of literalsAt(json, 'selected', answer.selected)) {
        if (label.value.trim() !== '') pieces.push({ at: at + label.at, len: label.len, form: 'choice', json: true });
      }
    }
    if (typeof answer.custom === 'string' && answer.custom.trim() !== '') {
      const literal = `"custom":${JSON.stringify(answer.custom)}`;
      const custom = json.indexOf(literal);
      if (custom >= 0) pieces.push({ at: at + custom + 9, len: literal.length - 9, form: 'answer', json: true });
    }
    cursor = at + json.length;
  }
  return pieces;
}

/** The instructions in a scheduled message (dsh-schedule's framing). */
function schedulePieces(text) {
  const one = /^reminder_prompt_json: (.*)$/m.exec(text);
  if (one) {
    try {
      if (typeof JSON.parse(one[1]) !== 'string') return [];
    } catch {
      return [];
    }
    return [{ at: one.index + 'reminder_prompt_json: '.length, len: one[1].length, form: 'scheduled', json: true }];
  }
  const batch = /^reminders_json: (.*)$/m.exec(text);
  if (!batch) return [];
  let reminders;
  try {
    reminders = JSON.parse(batch[1]);
  } catch {
    return [];
  }
  if (!Array.isArray(reminders)) return [];
  const pieces = [];
  let cursor = batch.index;
  for (const reminder of reminders) {
    if (typeof reminder?.reminder_prompt !== 'string') continue;
    const literal = `"reminder_prompt":${JSON.stringify(reminder.reminder_prompt)}`;
    const at = text.indexOf(literal, cursor);
    if (at < 0) break;
    pieces.push({ at: at + 18, len: literal.length - 18, form: 'scheduled', json: true });
    cursor = at + literal.length;
  }
  return pieces;
}

/** The user's lines of this round in a group member's prompt, by what they sent to the group. */
function groupPieces(text, notes) {
  const round = GROUP_ROUND.exec(text);
  if (!round) return [];
  const start = round.index + round[0].length - 1;
  const pieces = [];
  for (const [line, form] of notes.texts) {
    const quoted = `\nUser: ${line}`;
    for (let at = text.indexOf(quoted, start); at >= 0; at = text.indexOf(quoted, at + quoted.length)) {
      const end = at + quoted.length;
      if (end === text.length || text[end] === '\n') pieces.push({ at: at + 7, len: line.length, form });
    }
  }
  return pieces;
}

const blocksOf = (message) => (Array.isArray(message?.content) ? message.content : []);
const hasText = (message) => blocksOf(message).some((block) => block?.type === 'text' && typeof block.text === 'string' && block.text !== '');

const speaks = (block) => (block?.type === 'text' && typeof block.text === 'string' && block.text.trim() !== '') || block?.type === 'tool-call';

/**
 * The messages of the request pi-ai sends for `messages` with the model's
 * `compat`, in order: each with its role there and, for one that carries a
 * user or tool message of `messages`, that message (for the user message after
 * tool results, their pictures in `pictures`). Only the roles and their
 * order matter here (they place the marks), so this follows what pi-ai does to
 * them: the leading system messages become the system prompt; a later one goes
 * as a user message (a `<system-reminder>`), or a system message where the
 * model takes those; an assistant message that failed or was stopped, or said
 * nothing, is left out; a tool call without a result gets one; the pictures of
 * a run of tool results follow them in a user message.
 */
export function requestMessages(messages, compat = {}) {
  const midSystem = compat.supportsMidConvoSystemMessages === true;
  const bridge = compat.requiresAssistantAfterToolResult === true;

  // As DSH hands them to pi-ai.
  const handed = [];
  let leading = true;
  for (const message of messages) {
    const role = message?.role;
    if (role === 'system' && leading) continue;
    leading = false;
    const blocks = blocksOf(message);
    if (role === 'system') {
      if (hasText(message)) handed.push(midSystem ? { role: 'system' } : { role: 'user' });
    } else if (role === 'developer') {
      // Without mid-conversation system messages pi-ai folds it into the system prompt.
      const update = blocks.some((block) => (block?.type === 'text' && block.text) || block?.type === 'tool-addition' || block?.type === 'tool-removal');
      if (midSystem && update) handed.push({ role: 'system' });
    } else if (role === 'assistant') {
      const stop = message.source?.replayState?.response?.stopReason;
      handed.push({
        role: 'assistant',
        dropped: stop === 'error' || stop === 'aborted',
        said: blocks.some(speaks),
        calls: blocks.filter((block) => block?.type === 'tool-call').map((block) => block.id),
      });
    } else if (role === 'tool') {
      handed.push({ role: 'tool', id: message.toolCallId, message, pictures: blocks.filter((block) => block?.type === 'image' && block.offloaded !== true) });
    } else {
      handed.push({ role: 'user', message });
    }
  }

  // pi-ai's transformMessages: failed turns go, unanswered calls get a result.
  const kept = [];
  let pending = [];
  let answered = new Set();
  const held = [];
  const close = () => {
    for (const id of pending) if (!answered.has(id)) kept.push({ role: 'tool', pictures: [] });
    pending = [];
    answered = new Set();
    kept.push(...held.splice(0));
  };
  for (const entry of handed) {
    if (entry.role === 'assistant') {
      close();
      if (entry.dropped) continue;
      if (entry.calls.length > 0) {
        pending = entry.calls;
        answered = new Set();
      }
      kept.push(entry);
    } else if (entry.role === 'tool') {
      answered.add(entry.id);
      kept.push(entry);
    } else if (entry.role === 'system' && pending.length > 0) {
      held.push(entry);
    } else {
      if (entry.role === 'user') close();
      kept.push(entry);
    }
  }
  close();

  // pi-ai's convertMessages for OpenAI Chat Completions.
  const sent = [];
  let last = null;
  for (let i = 0; i < kept.length; i += 1) {
    const entry = kept[i];
    if (bridge && last === 'tool' && entry.role === 'user') sent.push({ role: 'assistant' });
    if (entry.role === 'assistant') {
      if (!entry.said) continue;
      sent.push({ role: 'assistant' });
    } else if (entry.role === 'tool') {
      const pictures = [];
      for (; i < kept.length && kept[i].role === 'tool'; i += 1) {
        sent.push({ role: 'tool', message: kept[i].message });
        pictures.push(...kept[i].pictures);
      }
      i -= 1;
      if (pictures.length > 0) {
        if (bridge) sent.push({ role: 'assistant' });
        // Its text, then the pictures in order; the tool messages keep only their text.
        sent.push({ role: 'user', pictures });
        last = 'user';
      } else {
        last = 'tool';
      }
      continue;
    } else {
      sent.push({ role: entry.role, message: entry.message });
    }
    last = entry.role;
  }
  return sent;
}

/**
 * The marks of a request with `messages` (as the route's adapter gets them:
 * files already turned into their handles) to a model with `compat`, from what
 * `notes` has noted.
 */
export function inputMarks(messages, notes, compat) {
  const sent = requestMessages(messages, compat);
  let run = 0;
  while (run < sent.length && ['user', 'tool'].includes(sent[sent.length - 1 - run].role)) run += 1;
  const toolNames = new Map();
  for (const message of messages) {
    if (message?.role !== 'assistant') continue;
    for (const block of blocksOf(message)) if (block?.type === 'tool-call') toolNames.set(block.id, block.name);
  }

  let chat;
  const pieces = [];
  const images = [];
  const files = [];
  for (let m = run; m >= 1; m -= 1) {
    const entry = sent[sent.length - m];
    // The pictures of tool results (one reading an image the user sent).
    entry.pictures?.forEach((block, i) => {
      const form = notes.images.get(block.attachment?.attachmentId);
      if (form !== undefined) images.push({ m, i, form });
    });
    const message = entry.message;
    if (message === undefined) continue;
    const blocks = blocksOf(message);
    // The message's text as the request carries it, where each text block starts in it, and
    // where the first picture left out for size goes in as text (everything after it moves).
    let text = '';
    let moved = Infinity;
    const starts = new Map();
    for (const block of blocks) {
      if (block?.type === 'text' && typeof block.text === 'string') {
        starts.set(block, text.length);
        text += block.text;
      } else if (block?.type === 'image' && block.offloaded === true) {
        moved = Math.min(moved, text.length);
      }
    }
    const add = ({ at, len, form, json }) => {
      if (len <= 0 || at + len > moved) return;
      pieces.push({ m, at, len, sha: pieceDigest(text.slice(at, at + len)), form, ...(json ? { json: true } : {}) });
    };

    const source = message?.source;
    if (message?.role === 'tool') {
      // A tool result goes as the text of its one text block.
      if (ASK_TOOLS.has(toolNames.get(message.toolCallId)) && blocks.length === 1) answerPieces(text).forEach(add);
    } else if (source?.kind === 'user') {
      const noted = notes.messages.get(message.id);
      const said = noted ?? requestForm(source.rpcId);
      chat ??= said?.chat;
      if (noted) {
        const left = [...noted.texts];
        for (const block of blocks) {
          const i = block?.type === 'text' ? left.indexOf(block.text) : -1;
          if (i < 0) continue;
          left.splice(i, 1);
          add({ at: starts.get(block), len: block.text.length, form: noted.form });
        }
      }
    } else if (source?.kind === 'user-question-reply') {
      answerPieces(text).forEach(add);
    } else if (source?.kind === 'schedule') {
      schedulePieces(text).forEach(add);
    } else if (source?.kind === 'bot') {
      const first = source.role === 'kickoff' ? FIRST_MESSAGE.exec(text) : null;
      if (first) add({ at: first.index + first[0].indexOf(first[1]), len: first[1].length, form: 'unknown' });
      const lines = groupPieces(text, notes);
      if (lines.length > 0) chat ??= 'group';
      lines.forEach(add);
    }

    // The user's pictures and files, wherever they are in the round (a group member's prompt
    // carries the pictures of the lines it shows; a tool result's go in the message after it).
    let picture = 0;
    for (const block of message.role === 'tool' ? [] : blocks) {
      if (block?.type !== 'image' || block.offloaded === true) continue;
      const form = notes.images.get(block.attachment?.attachmentId);
      if (form !== undefined) images.push({ m, i: picture, form });
      picture += 1;
    }
    let handle = 0;
    for (const found of text.matchAll(FILE_HANDLE)) {
      if (notes.files.get(found[3]) !== undefined) files.push({ m, i: handle });
      handle += 1;
    }
  }
  // A round without a message of the user's (an answer, a scheduled message) is in the chat
  // the user last wrote to.
  for (let k = messages.length - 1; chat === undefined && k >= 0; k -= 1) {
    const message = messages[k];
    if (message?.source?.kind !== 'user') continue;
    chat = (notes.messages.get(message.id) ?? requestForm(message.source.rpcId))?.chat;
  }
  return {
    v: 1,
    run,
    ...(chat ? { chat } : {}),
    ...(pieces.length > 0 ? { pieces } : {}),
    ...(images.length > 0 ? { images } : {}),
    ...(files.length > 0 ? { files } : {}),
  };
}
