import path from 'node:path';
import { capabilities } from '../plugins/ios-native/binding.mjs';
import { deviceDefinitions, invokeDeviceTool } from '../plugins/ios-native/cli.mjs';
import { actionCaller, nativeCommand, resultText } from './action-command.mjs';
import { optionHelp, parseOptions } from './cli-arguments.mjs';

export function deviceAvailable() {
  return Object.keys(capabilities() ?? {}).some(name => name !== 'browser');
}

/** The first sentence of a description: what the capability is for, in one line. */
const summary = text => (/^[\s\S]*?[.!?](?=\s|$)/.exec(text)?.[0] ?? text).replace(/\s+/g, ' ').trim();

/** One line per capability, with its actions, so one `device --help` is enough to pick and call one. */
function overview(definitions) {
  return [
    'device <capability> [action] [--flag value]…  (flags are the parameter names; one device <capability> --help lists them for every action)',
    ...[...definitions].sort((a, b) => a.name.localeCompare(b.name)).map(def => {
      const actions = def.parameters.properties.action?.enum;
      return '  ' + def.name + (actions ? ' ' + actions.join('|') : '') + ' — ' + summary(def.description);
    }),
  ].join('\n');
}

function capabilityHelp(definition) {
  const { action, ...properties } = definition.parameters.properties;
  return [definition.description, ...(action ? ['Actions: ' + action.enum.join(', ')] : []), ...optionHelp(properties)].join('\n');
}


export function parseDeviceCommand(argv, definitions) {
  const help = argv[0] === 'help';
  const [name, ...rest] = help ? argv.slice(1) : argv;
  if (!name || name === '--help') return { help: overview(definitions) };
  const definition = definitions.find(def => def.name === name);
  if (!definition) throw new Error(name + ' is unavailable in this conversation.\n' + overview(definitions));
  const { action, ...properties } = definition.parameters.properties;
  const required = (definition.parameters.required ?? []).filter(key => key !== 'action');
  const op = action ? rest[0] : undefined;
  if (help || rest[0] === '--help' || (action && (!op || rest[1] === '--help'))) return { help: capabilityHelp(definition), helpFor: name };
  // A wrong call answers with the usage, so the next attempt needs no separate --help.
  try {
    if (op && !action.enum.includes(op)) throw new Error(name + ' action must be one of ' + action.enum.join(', '));
    const params = parseOptions(action ? rest.slice(1) : rest, properties, required);
    return { name, args: op ? { action: op, ...params } : params };
  } catch (error) {
    throw new Error(error.message + '\n\nUsage:\n' + capabilityHelp(definition));
  }
}

export function deviceCommand(defineCommand) {
  return nativeCommand(defineCommand, 'device', async (argv, shell) => {
    const owner = actionCaller();
    const parsed = parseDeviceCommand(argv, deviceDefinitions(owner.tools, owner.agent));
    if (parsed.helpFor !== undefined) {
      // `device calendar --help; device calendar list --help` in one command line: one page covers
      // every action, so the second time says so instead of printing it again.
      owner.helped ??= new Set();
      if (owner.helped.has(parsed.helpFor)) return '(same as the device ' + parsed.helpFor + ' help above: it covers every action)';
      owner.helped.add(parsed.helpFor);
    }
    if (parsed.help !== undefined) return parsed.help;
    const { name, args } = parsed;
    // These native operations take engine file paths, not the shell's virtual CWD.
    const absolute = file => typeof file === 'string' && file ? path.posix.resolve('/', shell.cwd, file) : file;
    if (typeof args.path === 'string') args.path = absolute(args.path);
    if (args.paths) args.paths = args.paths.map(absolute);
    if (args.attachments) args.attachments = args.attachments.map(absolute);
    const signal = shell.signal ?? owner.signal;
    signal.throwIfAborted();
    return resultText(await invokeDeviceTool(owner.tools, owner.agent, name, args, signal));
  });
}
