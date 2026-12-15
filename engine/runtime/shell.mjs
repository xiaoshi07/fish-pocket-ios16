// The in-process "execution world" on iOS: just-bash (a bash interpreter in
// TypeScript, shell-core.mjs) over the real filesystem, plus the JavaScript
// CLIs — node, pnpm — run as worker threads, and the programs the app links
// (Python, ffmpeg: native-programs.mjs) when it has them.
// Used by ctx.subprocess and by the child_process shim, through shell-pool.mjs.
import path from 'node:path';
import { decodeBytesToUtf8, defineCommand, getCommandNames, getNetworkCommandNames } from 'just-bash';
import { LOCAL_COMMANDS, createShell, normalizeWritable, writableKey } from './shell-core.mjs';
import { NODE_CLIS, parseNodeArgv, startNodeWorker } from './node-worker.mjs';
import { gitAvailable, gitCommand } from './git/index.mjs';
import { nativeShellCommands } from './native-programs.mjs';
import { openAvailable, openShellCommands } from './open-url.mjs';
import { endCallCommand } from './end-call.mjs';
import { deskPetAvailable, deskPetCommand } from './desk-pet.mjs';
import { miniAppCommand } from './mini-app.mjs';
import { browserAvailable, browserCommand } from './browser-cli.mjs';
import { deviceAvailable, deviceCommand } from './device-cli.mjs';
import { connectorsCommand } from './connectors-cli.mjs';

export const SHELLS = new Set(['bash', 'sh', 'dash', 'zsh']);
export const BIN = '/bin';

/** A JavaScript CLI as a shell command; `script` fixed for pnpm-like CLIs, parsed for node. */
function nodeLikeCommand(name, script) {
  return defineCommand(name, (args, ctx) => runNode(script ? { script: script(), args } : undefined, args, ctx));
}

/** Run a script (`parsed`), or a `node` argv, in a Node child of the shell's command. */
async function runNode(parsed, args, ctx) {
  // just-bash can hand commands a root-relative cwd ("private/tmp/x").
  const cwd = path.resolve('/', ctx.cwd);
  const input = decodeBytesToUtf8(ctx.stdin ?? '');
  parsed ??= parseNodeArgv(args, cwd);
  if (parsed.version) return { stdout: `${process.version}\n`, stderr: '', exitCode: 0 };
  // `node` with neither a script nor -e runs its stdin.
  if (parsed.script === undefined && parsed.code === undefined) parsed.code = input;
  const child = startNodeWorker({ ...parsed, cwd, env: ctx.exportedEnv ?? Object.fromEntries(ctx.env), stdin: true });
  child.stdin.end(parsed.code === input ? '' : input);
  let stdout = '';
  let stderr = '';
  child.stdout.on('data', (chunk) => { stdout += chunk; });
  child.stderr.on('data', (chunk) => { stderr += chunk; });
  const stop = () => child.worker.terminate();
  ctx.signal?.addEventListener('abort', stop, { once: true });
  const exitCode = await child.exited;
  ctx.signal?.removeEventListener('abort', stop);
  return { stdout, stderr, exitCode };
}

/**
 * The commands that need the engine's thread: the action commands (device,
 * connectors, browser, desk-pet, mini-app, end-call) act for the conversation that runs them, the
 * JavaScript CLIs start Node workers, the linked programs (git, Python,
 * ffmpeg, open) reach the app's native addons. A shell worker
 * (shell-worker.mjs) runs each of them back on the engine's thread
 * (shell-pool.mjs). `writable` is the normalized confinement, which git
 * checks itself.
 */
function engineCommands(writable) {
  return [
    endCallCommand(defineCommand),
    ...(deviceAvailable() ? [deviceCommand(defineCommand)] : []),
    connectorsCommand(defineCommand),
    ...(browserAvailable() ? [browserCommand(defineCommand)] : []),
    ...(deskPetAvailable() ? [deskPetCommand(defineCommand)] : []),
    // Always there: `check` runs anywhere; pinning answers that it needs the app where there is none.
    miniAppCommand(defineCommand, (script, args, ctx) => runNode({ script, args }, args, ctx)),
    nodeLikeCommand('node'),
    ...Object.entries(NODE_CLIS).map(([name, script]) => nodeLikeCommand(name, script)),
    // git writes through libgit2, not the interpreter's filesystem, so it gets the confinement itself.
    ...(gitAvailable() ? [gitCommand(defineCommand, decodeBytesToUtf8, writable)] : []),
    // Python and ffmpeg, like node, run outside the interpreter's filesystem fence.
    ...nativeShellCommands(defineCommand, decodeBytesToUtf8),
    // open / xdg-open hand URLs to the system (open-url.mjs).
    ...(openAvailable() ? openShellCommands(defineCommand) : []),
  ];
}

const hosted = new Map();

/** engineCommands() for one confinement, by name; built once per confinement. */
export function hostCommands(writable) {
  writable = normalizeWritable(writable);
  const key = writableKey(writable);
  let commands = hosted.get(key);
  if (!commands) {
    commands = new Map(engineCommands(writable).map((command) => [command.name, command]));
    hosted.set(key, commands);
  }
  return commands;
}

/** Every command name this world can run (git, python and ffmpeg when the app links them). */
export const COMMANDS = new Set([
  ...getCommandNames(), ...getNetworkCommandNames(), ...LOCAL_COMMANDS.map((c) => c.name), ...hostCommands().keys(),
]);

const shells = new Map();

/**
 * One interpreter per confinement, on the calling thread, with every command
 * of this world. The engine's own callers run scripts in shell workers instead
 * (shell-pool.mjs); a Node child's child_process and the spawnSync helper,
 * already threads of their own, use this.
 */
export function shell(writable) {
  writable = normalizeWritable(writable);
  const key = writableKey(writable);
  let bash = shells.get(key);
  if (!bash) {
    bash = createShell(writable, [...LOCAL_COMMANDS, ...hostCommands(writable).values()]);
    shells.set(key, bash);
  }
  return bash;
}

/**
 * Turn an argv into one shell invocation: `bash -c script`, `bash file`,
 * `bash` reading stdin, or a single command with its arguments.
 */
export function planArgv(argv, readFile) {
  const [file, ...args] = argv;
  const name = path.basename(file);
  if (SHELLS.has(name)) {
    // Like bash, options come first and may follow -c (`bash -c -l cmd`, as
    // Claude Code runs commands); the first operand is the command string
    // under -c, else a script file.
    let command = false;
    let i = 0;
    for (; i < args.length && /^[-+]./.test(args[i]); i++) {
      if (args[i] === '--') { i++; break; }
      if (/^-[a-z]*c[a-z]*$/i.test(args[i])) command = true;
      else if (args[i] === '-o' || args[i] === '+o' || args[i] === '-O' || args[i] === '+O') i++;
    }
    if (command) return { script: args[i] ?? '' };
    if (args[i] !== undefined) return { script: readFile(args[i]) };
    return { scriptFromStdin: true };
  }
  return { script: name, args };
}

/**
 * Environment values the interpreter accepts (strings only), with /bin first
 * on PATH: the interpreter's own commands (node, pnpm, rg…) live there, and a
 * caller's PATH may name host directories holding same-named scripts it would
 * otherwise try to interpret.
 */
export function stringEnv(env) {
  const result = Object.fromEntries(Object.entries(env ?? {}).filter(([, value]) => typeof value === 'string'));
  // The working directory is the caller's `cwd`; a shell sets these from it.
  delete result.PWD;
  delete result.OLDPWD;
  result.PATH = [BIN, ...(result.PATH ?? '').split(':').filter((entry) => entry && entry !== BIN)].join(':');
  return result;
}
