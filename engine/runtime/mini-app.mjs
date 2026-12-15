// `mini-app`: everything the agent does to one of the Mini Apps beyond writing its files.
// `check` runs the mini-apps skill's checker (skills/mini-apps/scripts/check.mjs) in a Node child,
// anywhere. `pinned`, `pin` and `unpin` put one on the app's tab bar, where it opens with a tap (one
// at most): the pin is the app's
// (native/ios-native/caps_miniapp.m, app/DshIOS/MiniApps/MiniAppPinAgent.swift). The skill says when.
import { fileURLToPath } from 'node:url';
import { capabilities, invoke } from '../plugins/ios-native/binding.mjs';

export const USAGE = [
  'mini-app check ID             check ~/apps/ID the way the app loads it; fix what it reports',
  'mini-app pinned               which Mini App is pinned to the tab bar, if any',
  'mini-app pin ID [--replace]   pin ~/apps/ID to the tab bar; one pinned already stays unless --replace',
  'mini-app unpin                take the pinned Mini App off the tab bar',
  'One at a time. Pin, replace or unpin only when the user asked for it.',
].join('\n');

/** The checker, where the bundle has it (the skill's own file; older skills name its path). */
export const CHECKER = fileURLToPath(new URL('../skills/mini-apps/scripts/check.mjs', import.meta.url));

export function miniAppAvailable() {
  return Boolean(capabilities()?.miniapp);
}

const named = (app) => `${app.id} ("${app.name}")`;

/**
 * @param argv - the command's arguments.
 * @param host - `call(op, args)` reaches the app (injectable for tests).
 */
// What the tab shows, when it is not the app's own mark.
const TAB_MARK = {
  default: ' Its tab shows the default Mini App mark: it has no tab icon of its own ("tabIcon" in app.json, see the mini-apps skill).',
  review: ' Its tab shows the default mark until Fish Pocket\'s content review passes the icon.',
  'sign-in': ' Its own icon shows once the user signs in to Fish Pocket and the icon passes content review; until then the app shows its emoji, and its tab the default mark.',
  refused: ' Its icon did not pass Fish Pocket\'s content review: the app shows its emoji, and its tab the default mark.',
};

export async function runMiniApp(argv, { call = (op, args) => invoke('miniapp', op, args) } = {}) {
  const [command, ...rest] = argv;
  if (!command || command === '--help' || command === 'help' || rest.includes('--help')) return USAGE;
  switch (command) {
    case 'pinned': {
      if (rest.length) throw new Error('pinned takes no arguments');
      const { pinned } = await call('pinned', {});
      return pinned ? `${named(pinned)} is pinned to the tab bar.` : `No Mini App is pinned to the tab bar.`;
    }
    case 'pin': {
      const replace = rest.includes('--replace');
      const ids = rest.filter((arg) => arg !== '--replace');
      if (ids.length !== 1 || ids[0].startsWith('-')) {
        throw new Error('pin needs one Mini App id, its folder name in ~/apps\n' + USAGE);
      }
      const done = await call('pin', { id: ids[0], replace });
      if (done.already) return `${named(done.app)} was pinned to the tab bar already.`;
      const instead = done.replaced ? `, in place of ${named(done.replaced)}` : '';
      return `Pinned ${named(done.app)} to the tab bar${instead}. The user opens it from there with one tap.${TAB_MARK[done.tab] ?? ''}`;
    }
    case 'unpin': {
      if (rest.length) throw new Error('unpin takes no arguments');
      const done = await call('unpin', {});
      return done.unpinned ? `Took ${named(done.unpinned)} off the tab bar.` : 'No Mini App was pinned.';
    }
    default:
      throw new Error(`unknown command ${command}\n` + USAGE);
  }
}

/**
 * The command as a just-bash command.
 * @param runScript - `(script, args, ctx)` runs a script in a Node child, as `node` does.
 */
export function miniAppCommand(defineCommand, runScript) {
  return defineCommand('mini-app', async (argv, ctx) => {
    const fail = (message) => ({ stdout: '', stderr: `mini-app: ${message}\n`, exitCode: 1 });
    if (argv[0] === 'check') {
      const ids = argv.slice(1);
      if (ids.length !== 1 || ids[0].startsWith('-')) return fail('check needs one Mini App id, its folder name in ~/apps');
      return runScript(CHECKER, ids, ctx);
    }
    const pinning = ['pinned', 'pin', 'unpin'].includes(argv[0]);
    if (pinning && !miniAppAvailable()) return fail('pinning is done by the app, and it is not reachable here');
    try {
      return { stdout: (await runMiniApp(argv)) + '\n', stderr: '', exitCode: 0 };
    } catch (error) {
      return fail(error?.message ?? String(error));
    }
  });
}
