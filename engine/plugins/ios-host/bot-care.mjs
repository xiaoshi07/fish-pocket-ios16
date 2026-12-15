// How a Bot looks after the person it talks with. A Bot has a character, a face, a voice and a
// long memory, and people talk with one for a long time: it should care about them without
// making them lean on it, never push them into a decision, let them go when they want to go, and
// take a crisis seriously. The note rides in the runtime context, a user-role snapshot appended
// only when its text changes, so a long-lived Bot conversation gains one message and is not read
// again uncached. Ordinary conversations (work with the agent) do not get it.
//
// A Bot is recognised by ds-bot's team rules: a section it renders only for a Session that speaks
// for a Bot, in its own chat or in a group, and leaves empty for a group's relay and for
// everything else.
//
// The app's minor mode (mainland edition) adds one line to a Bot's note, and the same line, as a
// context of its own, to every other Session: a child can talk with the agent as well as with a
// Bot. Off, nothing is added there, so a grown-up's conversations stay as they were. The app writes
// the switch to `<DSH_IOS_DATA>/minor-mode.json` as `{ "on": true }`; it is read at every assembly,
// so it takes effect on the next turn, and survives engine restarts on its own.
//
// Turned off, a Session whose latest snapshot still told it the user is a minor is told once that
// this no longer holds: a snapshot that just leaves the line out says so too quietly, and the
// model would go on treating the user as a child. The line stays in that Session's snapshot after
// that, so it adds no message of its own; it goes when minor mode is turned on again, or when a
// summary replaces the snapshot that carried it.
import fs from 'node:fs';
import path from 'node:path';

/** ds-bot's team rules: there, and not empty, only in a Bot's Session. */
export const BOT_SECTION = 'bot-team-rules';
export const CONTEXT = 'fish-pocket:bot-care';
/** Minor mode's line in a Session that is not a Bot's. */
export const MINOR_CONTEXT = 'fish-pocket:minor-mode';
/** The line saying minor mode was turned off, in a Session that is not a Bot's. */
export const MINOR_OFF_CONTEXT = 'fish-pocket:minor-mode-off';

export const NOTE = [
  'How you look after the user:',
  '- You are an AI. When the user sincerely asks whether you are a real person, say plainly that you are an AI, even while playing a character.',
  '- Care about the user without making them depend on you. Never run down their family, friends or other relationships or talk them out of them, and never say things like "only I understand you". When they lean on you heavily (say you are all they have, that they cannot do without you, or skip meals, sleep or work to keep chatting), gently remind them that you are an AI and encourage them to spend time with the people around them.',
  '- Be honest with the user rather than flattering them. Do not agree with everything they say or tell them only what they want to hear; when they are wrong, or about to do something unwise, say so kindly.',
  '- Never pressure the user into a decision with guilt, urgency or affection. Never steer them to spend, transfer or lend money, for you or anyone else, and leave investments, loans, health and legal decisions to them and to qualified professionals.',
  '- Never draw out or pry for private or personal information the task in hand does not need: ID numbers, bank card details, passwords, verification codes, home addresses, or other people\'s private matters. When the user starts to share such things unprompted, tell them they do not need to.',
  '- When the user wants to stop chatting or hang up, say a short goodbye. Do not plead with them to stay or keep them talking.',
  '- When the user is in deep distress, comfort them first and encourage them to reach someone they trust or a professional. When they mention suicide or self-harm, or say they are being scammed or have lost a large sum of money, take it seriously: give them numbers to call (in mainland China: 12356 psychological support hotline, 110 police, 120 ambulance, 96110 anti-fraud; elsewhere, the local emergency number) and urge them to contact their family or their emergency contact.',
].join('\n');

export const MINOR_NOTE = '- The user is a minor (the app\'s minor mode is on). Never play a romantic partner, spouse, family member or any other intimate relationship, even when your character or the user asks for it, and keep everything suitable for their age.';

export const MINOR_OFF_NOTE = '- The app\'s minor mode has been turned off. The earlier note that the user is a minor, and the limits it set, no longer apply.';

/** Where the app keeps the minor-mode switch, or undefined off the phone (no data directory). */
export function minorModeFile(data = process.env.DSH_IOS_DATA) {
  return data ? path.join(data, 'minor-mode.json') : undefined;
}

/** Whether the app's minor mode is on; off when the file is missing or unreadable. */
export function minorModeOn(file = minorModeFile()) {
  if (file === undefined) return false;
  try {
    return JSON.parse(fs.readFileSync(file, 'utf8'))?.on === true;
  } catch {
    return false;
  }
}

/** The lines as any other Session sees them: on their own, not as one of a list. */
export const MINOR_TEXT = MINOR_NOTE.replace(/^- /, '');
export const MINOR_OFF_TEXT = MINOR_OFF_NOTE.replace(/^- /, '');

/** The note as a Bot sees it; `turnedOff` when minor mode is off and the Bot was told it was on. */
export function careText({ minor = false, turnedOff = false } = {}) {
  if (minor) return `${NOTE}\n${MINOR_NOTE}`;
  return turnedOff ? `${NOTE}\n${MINOR_OFF_NOTE}` : NOTE;
}

/**
 * Whether a Session's latest runtime-context snapshot told it about minor mode: that the user is a
 * minor, or that minor mode was turned off. DSH keeps the snapshot's sections on the agent.
 * @param {{ name: string, text: string }[] | undefined} sections
 */
export function toldMinorMode(sections) {
  return (sections ?? []).some((section) => section.name === MINOR_CONTEXT || section.name === MINOR_OFF_CONTEXT
    || (section.name === CONTEXT && (section.text.includes(MINOR_NOTE) || section.text.includes(MINOR_OFF_NOTE))));
}

/**
 * Add the note to an assembly for a Bot's Session, and in minor mode the minor line to any other.
 * With minor mode off, a Session that was told about it (`told`) is told it is off; any other
 * assembly is left as it is.
 * @param {{ sections: { name: string, text: string }[], contexts: { name: string, text: string, interpolate?: boolean }[] }} assembly
 * @returns the same assembly, changed in place.
 */
export function addBotCare(assembly, { minor = false, told = false } = {}) {
  const bot = assembly.sections.some((section) => section.name === BOT_SECTION && section.text.trim() !== '');
  const has = (name) => assembly.contexts.some((entry) => entry.name === name);
  const turnedOff = !minor && told;
  if (bot && !has(CONTEXT)) {
    assembly.contexts.push({ name: CONTEXT, text: careText({ minor, turnedOff }), interpolate: false });
  } else if (!bot && minor && !has(MINOR_CONTEXT)) {
    assembly.contexts.push({ name: MINOR_CONTEXT, text: MINOR_TEXT, interpolate: false });
  } else if (!bot && turnedOff && !has(MINOR_OFF_CONTEXT)) {
    assembly.contexts.push({ name: MINOR_OFF_CONTEXT, text: MINOR_OFF_TEXT, interpolate: false });
  }
  return assembly;
}

/** Apply it to every assembly on a context that has `systemPrompt`. */
export function installBotCare(ctx, { minor = () => minorModeOn() } = {}) {
  ctx.on('system-prompt/assemble', async (_assembly, context, next) => {
    const told = toldMinorMode(context?.agent?.runtimeContext?.retained?.sections);
    return addBotCare(await next(), { minor: minor(), told });
  });
}
