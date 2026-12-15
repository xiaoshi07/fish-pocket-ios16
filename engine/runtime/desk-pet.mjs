// `desk-pet`: the agent's way to the app's desk pets. The agent writes a KuroCat skin (a `.kurocat`
// JSON file) or keyboard (`.kurokb`), looks at it in the workbench browser at fishpet://preview/,
// and hands it to the app, which checks it with the renderer that will draw it and keeps it
// (native/ios-native/caps_deskpet.m, app/DshIOS/Models/DeskPetAgent.swift). The desk-pet skill says
// how to write them.
import path from 'node:path';
import { capabilities, invoke } from '../plugins/ios-native/binding.mjs';
import { actionCaller, nativeCommand } from './action-command.mjs';

/** The size KuroCat's format allows a skin file. */
export const SKIN_LIMIT = 2 * 1024 * 1024;
/** A keyboard is a handful of colors; the app takes up to this much. */
export const KEYBOARD_LIMIT = 64 * 1024;

export const USAGE = [
  'desk-pet list                      the desk pets on this phone (id, kind, which one is selected) and the keyboard',
  'desk-pet add FILE [--replace ID]   add the KuroCat skin (.kurocat JSON) in FILE; the app checks it first',
  'desk-pet use ID                    show this pet as the desk pet (kurocat is the built-in one)',
  'desk-pet keyboard FILE|default     switch the keyboard to the KuroCat keyboard (.kurokb JSON) in FILE, or back to the default',
  'Only pets of kind "made in a conversation" can be replaced. Before adding, look at it in the browser:',
  'browser open "fishpet://preview/?cat=FULL_PATH&keyboard=FULL_PATH". Load the desk-pet skill before writing one.',
].join('\n');

const KINDS = {
  builtin: 'built in',
  agent: 'made in a conversation',
  skin: "the user's own skin file",
  workshop: 'from the KuroCat workshop',
  image: 'a picture the user imported',
};

export function deskPetAvailable() {
  return Boolean(capabilities()?.deskpet);
}

function made(entry) {
  return `${KINDS[entry.kind] ?? entry.kind}${entry.thisConversation ? ', in this conversation' : ''}`;
}

function listText({ enabled, pets, keyboard }) {
  const lines = pets.map(pet => `${pet.id}  ${pet.name}  (${made(pet)})${pet.inUse ? '  <- selected' : ''}`);
  if (!enabled) lines.push('The desk pet is switched off; desk-pet use ID switches it on.');
  if (keyboard) lines.push(keyboard.kind === 'default' ? 'Keyboard: the default' : `Keyboard: ${keyboard.name}  (${made(keyboard)})`);
  return lines.join('\n');
}

function parseAdd(rest) {
  let file, replace;
  for (let i = 0; i < rest.length; i++) {
    const arg = rest[i];
    if (arg === '--replace') {
      replace = rest[++i];
      if (!replace) throw new Error('--replace needs a pet id\n' + USAGE);
    } else if (arg.startsWith('--replace=')) {
      replace = arg.slice('--replace='.length);
    } else if (arg.startsWith('-') || file !== undefined) {
      throw new Error(`unexpected ${arg}\n` + USAGE);
    } else {
      file = arg;
    }
  }
  if (!file) throw new Error('add needs the skin file\n' + USAGE);
  return { file, replace };
}

async function readJSON(readFile, file, limit) {
  const text = await readFile(file, limit);
  try {
    JSON.parse(text);
  } catch (error) {
    throw new Error(`${file} is not valid JSON: ${error.message}`);
  }
  return text;
}

/**
 * @param argv - the command's arguments.
 * @param host - `readFile(file, limit)` gives the file's text, `session()` the conversation's id,
 *   `call(op, args)` reaches the app (injectable for tests).
 */
export async function runDeskPet(argv, { readFile, session, call = (op, args) => invoke('deskpet', op, args) }) {
  const [command, ...rest] = argv;
  if (!command || command === '--help' || command === 'help' || rest.includes('--help')) return USAGE;
  switch (command) {
    case 'list':
      if (rest.length) throw new Error('list takes no arguments');
      return listText(await call('list', { session: session() }));
    case 'add': {
      const { file, replace } = parseAdd(rest);
      const skin = await readJSON(readFile, file, SKIN_LIMIT);
      const added = await call('add', { skin, session: session(), ...(replace ? { replace } : {}) });
      return added.replaced
        ? `Replaced ${added.id} with "${added.name}". If it is the selected pet, it already shows the new look.`
        : `Added "${added.name}" as ${added.id}. The app showed the user a notice to preview it or use it now.`;
    }
    case 'use': {
      if (rest.length !== 1) throw new Error('use needs one pet id\n' + USAGE);
      const used = await call('use', { id: rest[0] });
      return `The desk pet is now "${used.name}" (${used.id}).`;
    }
    case 'keyboard': {
      if (rest.length !== 1) throw new Error('keyboard needs the keyboard file, or default\n' + USAGE);
      if (rest[0] === 'default') {
        await call('keyboard', { default: true });
        return 'The keyboard is back to the default. The app showed the user a notice that can undo it.';
      }
      const keyboard = await readJSON(readFile, rest[0], KEYBOARD_LIMIT);
      const switched = await call('keyboard', { keyboard, session: session() });
      return `The keyboard is now "${switched.name}". The app showed the user a notice that can undo it.`;
    }
    default:
      throw new Error(`unknown command ${command}\n` + USAGE);
  }
}

/** The command as a just-bash command. */
export function deskPetCommand(defineCommand) {
  return nativeCommand(defineCommand, 'desk-pet', (argv, shell) => runDeskPet(argv, {
    session: () => actionCaller().agent.session?.id,
    readFile: async (file, limit) => {
      const at = path.posix.resolve(shell.cwd, file);
      const stat = await shell.fs.stat(at);
      if (!stat.isFile) throw new Error(`${file} is not a file`);
      if (stat.size > limit) {
        throw new Error(limit === SKIN_LIMIT
          ? `${file} is over 2 MB; make the decorations and textures smaller`
          : `${file} is over 64 KB; a keyboard only needs its colors`);
      }
      return shell.fs.readFile(at, 'utf8');
    },
  }));
}
