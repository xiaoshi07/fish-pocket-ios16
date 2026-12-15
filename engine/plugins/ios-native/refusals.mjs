// What the agent is told when a capability refuses and the user can see the card the app puts
// under the command. The addon's own sentence tells the agent where in the app or in iOS Settings
// the user goes to fix it, which is right when they cannot see the card (a chat app, an
// automation) and a wasted paragraph when they can: the card does it in a tap. So in a turn the
// user typed in the app the agent points at the card in one short line instead and stops, without
// naming a button (the card may read 「开启」, 「去设置」 or something else by then) and without
// trying again until the user says it is done. The 「继续」 on the card sends that message.
//
// Only the words of the tool result change. The tool list and the device skill's description stay
// as they are, so no conversation's prompt cache is touched.

// Measured with DeepSeek V4 Flash: told "one short sentence" and then a list of what not to add, it
// still wrote three — what it could not do, that a tap turns it on, and "tell me once it is on and
// I will…". The prompt itself said the card "lets them tell you to carry on", which it took up. A
// sentence to imitate holds it better than a list of don'ts.
const STOP = example => 'Your whole reply about this is one short sentence in the user\'s language, like '
  + `"${example}" One sentence covers every such card in this turn. Add nothing else about it: no `
  + 'steps, no button names, no "tell me once it is on", no plan for afterwards; the card sends the '
  + 'go-ahead itself. Then stop, and do not run it again until they say it is done.';

const named = capability => capability.charAt(0).toUpperCase() + capability.slice(1);

const SAID = {
  off: capability => `the user has not switched '${capability}' on for this app yet, so nothing was read or `
    + 'changed. The app has put a card right under this command that turns it on in a tap. '
    + STOP(`${named(capability)} isn't on yet; the card above turns it on.`),
  denied: capability => `'${capability}' is turned off for this app in iOS Settings, and iOS will not ask again, so `
    + 'nothing was read or changed. The app has put a card right under this command that opens this app\'s '
    + `page in Settings. ${STOP(`${named(capability)} is off in Settings; the card above takes you there.`)}`,
  insufficient: capability => `this app may only add to '${capability}', not read or change what is there, so `
    + 'nothing was read or changed. The app has put a card right under this command that opens this app\'s '
    + `page in Settings, where they can allow full access. ${STOP(`${named(capability)} is only partly allowed; the card above opens Settings to change that.`)}`,
  'read-only': capability => `the user has set '${capability}' to read-only in this app, so nothing was changed. `
    + 'The app has put a card right under this command that opens that setting for them. '
    + STOP(`${named(capability)} can only be viewed for now; the card above lets you allow changes.`),
};

/**
 * The sentence for a refusal the user can see answered by a card, or the addon's own sentence when
 * the card has nothing to offer (`restricted`: Screen Time or a profile, nothing in the app fixes it).
 * @param kind - the refusal's kind (`off`, `denied`…).
 * @param capability - the native capability (`calendar`, `transcribe`…).
 * @param message - the addon's own sentence.
 */
export function refusalBesideCard(kind, capability, message) {
  return SAID[kind]?.(capability) ?? message;
}
