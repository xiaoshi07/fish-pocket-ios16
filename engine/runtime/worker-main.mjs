// Entry of every emulated Node child: a worker thread standing in for a
// process (iOS cannot spawn one). Workers cannot chdir, so the working
// directory is emulated per worker (worker-cwd.mjs).
import { parentPort, workerData } from 'node:worker_threads';
import fs from 'node:fs';
import Module, { createRequire, register, syncBuiltinESMExports } from 'node:module';
import net from 'node:net';
import path from 'node:path';
import { Duplex, Readable } from 'node:stream';
import { pathToFileURL } from 'node:url';
import vm from 'node:vm';
import { installChildProcess } from './child-process.mjs';
import { emulateCwd } from './worker-cwd.mjs';
import { installWorkerDefaults } from './worker-defaults.mjs';
import { installSegmenter } from './intl-segmenter.mjs';
import { installTextDecoder } from './text-decoder.mjs';

/**
 * The file `node <script>` runs: the CLI finds it as require() does, so
 * `node scripts/postinstall` reaches postinstall.js, while import() takes a path
 * literally. Undefined for a script that cannot be found.
 */
function entryOf(script) {
  try { return createRequire(script).resolve(script); } catch { return undefined; }
}

/** The `type` of the package `file` is in: what the nearest package.json above it says, short of a node_modules folder. */
function packageType(file) {
  let directory = path.dirname(file);
  while (path.basename(directory) !== 'node_modules') {
    const manifest = path.join(directory, 'package.json');
    if (fs.existsSync(manifest)) return JSON.parse(fs.readFileSync(manifest, 'utf8')).type;
    if (directory === path.dirname(directory)) break;
    directory = path.dirname(directory);
  }
  return undefined;
}

/**
 * `node --check`: compile the file, or the program on stdin, and run nothing, as
 * lib/internal/main/check_syntax.js does. A file is an ES module or CommonJS by
 * its extension, then its package, then its syntax; the program on stdin is
 * CommonJS unless `--input-type` says a module. A syntax error ends the child
 * with it, and what a module imports is not looked for. A file that cannot be
 * found is left to import() to report, as when it is run.
 */
async function checkSyntax({ script, code = '', inputType }) {
  const file = script === undefined ? '[stdin]' : entryOf(script);
  if (file === undefined) return import(pathToFileURL(script).href);
  const source = script === undefined ? code : fs.readFileSync(file, 'utf8');
  const asCommonJS = () => vm.compileFunction(source, ['exports', 'require', 'module', '__filename', '__dirname'], { filename: file });
  // The error a module is refused with does not say where it is. vm adds the line
  // to the stack of an error that leaves a script it runs, as Node prints it.
  const asModule = () => vm.runInNewContext('compile()', { compile: () => new vm.SourceTextModule(source, { identifier: file }) });
  const type = script === undefined ? inputType : { '.mjs': 'module', '.cjs': 'commonjs' }[path.extname(file)] ?? packageType(file);
  if (type === 'module') return asModule();
  if (script === undefined || type === 'commonjs') return asCommonJS();
  // A file that does not say which it is: Node decides by what stops it from
  // compiling as CommonJS (ShouldRetryAsESM). Syntax only a module may contain
  // makes it one; an `await`, or a CommonJS name declared again, when it then
  // parses as one. Any other error is the file's.
  try {
    return asCommonJS();
  } catch (error) {
    if (moduleOnly(error)) return asModule();
    if (!MAYBE_MODULE.test(error.message)) throw error;
    try {
      return asModule();
    } catch {
      throw error;
    }
  }
}

/**
 * Run `file` as the program of this child. Loaded with import(), it would be a
 * module that another one asked for, and scripts tell the two apart: one that
 * does its work under `if (require.main === module)` or `if (import.meta.main)`
 * then does nothing, prints nothing and exits 0.
 *
 * Module.runMain is what Node itself calls on the file of `node <file>` and on
 * the file of a worker (lib/internal/main/run_main_module.js, worker_thread.js),
 * this one included; called again here, it makes `file` the entry point the
 * same way. It is not a documented API: Node keeps it on node:module for
 * preloads that replace it. "the script node is given is the main module" in
 * test/child-process.test.mjs and "an emulated child" in
 * native/root/test/conformance.mjs fail when a Node upgrade changes it.
 *
 * It returns before the program has run, and a program that fails to load or
 * throws ends the child with an uncaught exception, as it did under import().
 */
function runAsMain(file) {
  Module.runMain(file);
}

/**
 * Run what `node` was told to load before the program, in Node's order whatever
 * order the options came in: every --require, then the hooks of every --loader,
 * then every --import (lib/internal/process/pre_execution.js and
 * lib/internal/modules/run_main.js). In the Worker's execArgv they would run
 * before this thread has the child's working directory and its child_process,
 * and a preload is found from that directory: `-r ./instrument.cjs`,
 * `--import tsx`.
 *
 * Module._preloadModules is what Node itself calls for --require; with it
 * `module.isPreloading` is set, and a preload that is missing is reported under
 * "Require stack: - internal/preload". For --import, Node imports from the URL
 * of the working directory, so the import() is written there (inWorkingDirectory).
 * Neither is a documented API: "node runs its --require and --import preloads"
 * in test/child-process.test.mjs and "an emulated child" in
 * native/root/test/conformance.mjs fail when a Node upgrade changes them.
 * --loader goes through module.register(), which is one.
 */
async function preload({ requires, loaders, imports }) {
  if (requires.length > 0) Module._preloadModules(requires);
  for (const loader of loaders) register(loader, pathToFileURL(`${process.cwd()}${path.sep}`));
  if (imports.length === 0) return;
  const load = inWorkingDirectory('', 'return (specifier) => import(specifier);');
  for (const specifier of imports) await load(specifier);
}

/**
 * What `body` returns, run as the CommonJS file `name` of the working directory.
 * import() resolves against the file it is written in, and against the file
 * whose code called eval, so this is how one starts from the child's directory.
 * Node runs the code of `-e` from a module it compiles the same way
 * (runScriptInContext in lib/internal/process/execution.js). `_compile` is not
 * a documented API either: "the code of -e and -p that is no module is a script
 * in the global scope" in test/child-process.test.mjs fails with the tests named
 * above when a Node upgrade changes it.
 */
function inWorkingDirectory(name, body) {
  const file = `${process.cwd()}${path.sep}${name}`;
  const here = new Module(file);
  here.filename = file;
  return here._compile(body, file);
}

// What V8 says of code that only an ES module may contain, and of code that may
// be one: for an `await` outside a function, or for a declaration that takes the
// name of a CommonJS variable in a file compiled with them (src/node_contextify.cc).
const MODULE_ONLY = ['Cannot use import statement outside a module', "Unexpected token 'export'", "Cannot use 'import.meta' outside a module"];
const MAYBE_MODULE = /^(await is only valid in async functions and the top level bodies of modules|missing \) after argument list|Unexpected |Identifier '(__filename|__dirname|require|module|exports)' has already been declared)/;
const moduleOnly = (error) => MODULE_ONLY.some((text) => error.message.includes(text));

/** The error `code` fails to compile with as the script `[eval]`, if it does. Its stack starts with the line that fails, as Node prints it. */
function scriptError(code) {
  try {
    new vm.Script(code, { filename: '[eval]' });
  } catch (error) {
    return error;
  }
  return undefined;
}

/**
 * Whether code that does not compile as a script is an ES module, as Node
 * decides it for `-e` (ShouldRetryAsESM): it has syntax only a module may
 * contain, or it fails where a top-level `await` would and parses as a module.
 * Node has V8 parse it as one. The body of a strict async function parses the
 * same, but for an `import` or `export` in it, which settles it as well.
 */
function isModule(error, code) {
  if (moduleOnly(error)) return true;
  if (!MAYBE_MODULE.test(error.message)) return false;
  const inside = scriptError(`(async function() {"use strict";${code}\n})();`);
  return inside === undefined || moduleOnly(inside);
}

/**
 * Node's built-in modules as globals, each loaded when first used, as the code
 * of `-e` and `-p` has them (addBuiltinLibsToObject): `node -p "os.platform()"`.
 * One that is a global already (`crypto`, `process`) is left alone, and the code
 * may declare or assign any of them.
 */
function builtinsAsGlobals(require) {
  for (const name of Module.builtinModules) {
    if (name.startsWith('_') || name.includes('/') || Object.hasOwn(globalThis, name)) continue;
    const set = (value) => {
      delete globalThis[name];
      globalThis[name] = value;
    };
    Object.defineProperty(globalThis, name, { get: () => require(name), set, configurable: true, enumerable: false });
  }
}

/**
 * `node -e code` and `node -p code`, as lib/internal/main/eval_string.js and
 * lib/internal/process/execution.js run them. Code with the syntax of an ES
 * module, or under `--input-type=module`, is the module `[eval1]` of the working
 * directory. Any other is a script in the global scope, where `require`,
 * `module`, `exports`, `__filename` and `__dirname` are globals; its import()
 * starts from the working directory, and `-p` prints its value as the child ends.
 */
async function evaluate(code, { print, inputType }) {
  const filename = path.join(process.cwd(), '[eval]');
  const require = createRequire(filename);
  builtinsAsGlobals(require);
  const error = inputType === 'module' ? undefined : scriptError(code);
  if (inputType === 'module' || (error && inputType !== 'commonjs' && isModule(error, code))) {
    if (print) throw Object.assign(new Error('--print cannot be used with ESM input'), { code: 'ERR_EVAL_ESM_CANNOT_PRINT' });
    // There is no such file: Node is given the source where it would read one,
    // so that what the code imports is found from the working directory.
    const url = `${pathToFileURL(process.cwd())}/[eval1]`;
    const hooks = Module.registerHooks({
      resolve: (specifier, context, next) => (specifier === url ? { url, format: 'module', shortCircuit: true } : next(specifier, context)),
      load: (target, context, next) => (target === url ? { format: 'module', source: code, shortCircuit: true } : next(target, context)),
    });
    try {
      await import(url);
    } finally {
      hooks.deregister();
    }
    return;
  }
  if (error) throw error;
  const module = { exports: {}, require, filename, id: '[eval]' };
  Object.assign(globalThis, { module, exports: module.exports, require, __filename: '[eval]', __dirname: '.' });
  // A script that names `crypto` gets node:crypto for it, not the Web Crypto
  // global: Node wraps it in exactly this.
  let script = code;
  if (/\bcrypto\b/.test(code)) script = print ? `let crypto=require("node:crypto");{${code}}` : `(crypto=>{{${code}}})(require('node:crypto'))`;
  // eval, called indirectly, runs a script in the global scope and gives its
  // value. vm.Script would too, but its import() needs --experimental-vm-modules.
  const value = inWorkingDirectory('[eval]', 'return (script) => (0, eval)(script);')(`${script}\n//# sourceURL=[eval]`);
  if (print) process.on('exit', () => console.log(value));
}

/**
 * PTC's bootstrap opens its control channel as `new net.Socket({ fd: 7 })`.
 * A worker has no inherited descriptor, so fd 7 stands for this duplex over
 * the parent port: bytes written to it go to the provider's control stream and
 * back, one JSON message a line. Installed before the child program loads, so
 * its `import { Socket } from 'node:net'` sees the replacement.
 */
function installControlChannel() {
  const control = new Duplex({
    read() {},
    write(chunk, _encoding, callback) {
      try { parentPort.postMessage({ control: Buffer.from(chunk) }); callback(); }
      catch (error) { callback(error); }
    },
    final(callback) { try { parentPort.postMessage({ controlEnd: true }); } catch {} callback(); },
    destroy(error, callback) { try { parentPort.postMessage({ controlEnd: true }); } catch {} callback(error); },
  });
  parentPort.on('message', (data) => {
    if (data?.control !== undefined) control.push(Buffer.from(data.control));
    else if (data?.controlEnd) {
      control.push(null);
      // Nothing else will arrive on it; the channel no longer holds the thread.
      release('control');
    }
  });
  const Base = net.Socket;
  class ControlSocket extends Base {
    constructor(...args) {
      const options = args[0];
      if (options && typeof options === 'object' && options.fd === 7) return control;
      super(...args);
    }
  }
  net.Socket = ControlSocket;
  syncBuiltinESMExports();
  // Like a process's pipe, the channel is the child's reason to stay alive.
  hold('control');
  return control;
}

/**
 * fork()'s channel, as a forked process has it: process.send, process.disconnect,
 * process.connected, process.channel and the 'message' and 'disconnect' events.
 * As in Node (lib/child_process.js, lib/internal/child_process.js) the channel
 * keeps the child alive only while something listens for 'message' or
 * 'disconnect', or process.channel.ref() asked for it: a child that listens for
 * nothing ends when its own work is done.
 */
function installIpc() {
  let listeners = 0;
  let chosen = false;
  const channel = {
    ref() { chosen = true; if (process.connected) hold('ipc'); },
    unref() { chosen = true; release('ipc'); },
  };
  const count = (by) => (name) => {
    if (name !== 'message' && name !== 'disconnect') return;
    listeners += by;
    if (chosen || !process.connected) return;
    if (listeners > 0) hold('ipc'); else release('ipc');
  };
  const error = (message, code) => Object.assign(new Error(message), { code });
  // The channel is gone, from either end: it holds the child no longer.
  const closed = () => {
    if (!process.connected) return;
    process.connected = false;
    process.channel = null;
    process.nextTick(() => { release('ipc'); process.emit('disconnect'); });
  };
  process.connected = true;
  process.channel = channel;
  process.send = (message, handle, options, callback) => {
    callback = [handle, options, callback].find((value) => typeof value === 'function');
    if (!process.connected) {
      const failure = error('Channel closed', 'ERR_IPC_CHANNEL_CLOSED');
      process.nextTick(() => (callback ? callback(failure) : process.emit('error', failure)));
      return false;
    }
    parentPort.postMessage({ ipc: message });
    if (callback) process.nextTick(callback, null);
    return true;
  };
  process.disconnect = () => {
    if (!process.connected) { process.emit('error', error('IPC channel is already disconnected', 'ERR_IPC_DISCONNECTED')); return; }
    parentPort.postMessage({ ipcDisconnect: true });
    closed();
  };
  process.on('newListener', count(1));
  process.on('removeListener', count(-1));
  return { closed };
}

/**
 * 'beforeExit' as a process gets it: each time the child has run out of work,
 * and only then. What a child prints goes to the thread that started it, and
 * waiting for that thread to read it keeps this one alive (WritableWorkerStdio
 * in lib/internal/worker/io.js), where a process has written to its pipe and is
 * done. So when a listener prints, Node finds this thread out of work once more
 * as soon as the output is read, and emits the event again: a listener that
 * prints was called without end.
 *
 * The emit that only the reading of output brings is not passed on. After one
 * that is, once the promise jobs and ticks its listeners queued have run, the
 * thread waits for nothing else if stdout or stderr holds output that is not
 * read yet and process.getActiveResourcesInfo() lists one 'MessagePort' and no
 * more: the port that output goes over. A timer, a request, a child, or the
 * parent's port held for stdin would be listed beside it, and then the next emit
 * is the listeners' due, as in a process.
 *
 * Node emits the event by calling `process.emit`, which it looks up by that
 * name (ProcessEmit in src/api/hooks.cc), so it calls the one put here. "a
 * beforeExit listener that prints is called once, as in a process" in
 * test/child-process.test.mjs and "an emulated child" in
 * native/root/test/conformance.mjs fail, with a child that prints without end,
 * when a Node upgrade changes that or what is listed for unread output.
 *
 * Two things are not told apart. An emit of the event that the program makes
 * itself counts as Node's. And the look is taken in a tick queued from a promise
 * job: a tick that a listener queues after its second `await`, or from a job
 * that a tick queued, runs later, and what it prints or starts is not seen.
 */
function installBeforeExit() {
  const emit = process.emit;
  let outputOnly = false;
  process.emit = function (name, ...args) {
    if (name !== 'beforeExit') return emit.call(this, name, ...args);
    if (outputOnly) {
      outputOnly = false;
      return false;
    }
    const delivered = emit.call(this, name, ...args);
    // A tick queued from a promise job runs after every job the listeners queued, an
    // `await` in them included, and after the ticks queued before those jobs.
    queueMicrotask(() => process.nextTick(() => {
      const waiting = process.getActiveResourcesInfo();
      const unread = process.stdout.writableLength > 0 || process.stderr.writableLength > 0;
      outputOnly = unread && waiting.length === 1 && waiting[0] === 'MessagePort';
    }));
    return delivered;
  };
}

/** Why this thread waits on the parent's port. With no reason left, the port no longer keeps it alive. */
const holds = new Set();
function hold(reason) {
  holds.add(reason);
  parentPort.ref();
}
function release(reason) {
  holds.delete(reason);
  if (holds.size === 0) parentPort.unref();
}

// Options Node refuses to start with: node-worker.mjs has said which on stderr, and this is Node's exit code for it.
if (workerData.refused) process.exit(9);

emulateCwd(workerData.cwd);
// The script takes the place of this file in process.argv. The code of `-e` is
// no file: its arguments follow the executable.
if (workerData.script !== undefined) process.argv[1] = workerData.script;
else process.argv.splice(1, 1);

// The parent's messages: stdin chunks and fork() IPC. The port only keeps
// this thread alive while there is a reason to wait on it — the script is
// actually reading stdin, something listens on the IPC channel, the control
// channel is open — so a script that touches none of them exits when its own
// work is done, like a process.
let stdin;
if (workerData.stdin) {
  stdin = new Readable({ read() { hold('stdin'); } });
  Object.defineProperty(process, 'stdin', { value: stdin, configurable: true });
}
const ipc = workerData.ipc ? installIpc() : undefined;
parentPort.on('message', (data) => {
  if (data?.stdin !== undefined) stdin?.push(Buffer.from(data.stdin));
  else if (data?.stdinEnd) { stdin?.push(null); release('stdin'); }
  else if (data?.ipcDisconnect) ipc.closed();
  else if (data && 'ipc' in data) process.emit('message', data.ipc);
});
// Listening on the port made Node wait on it.
if (holds.size === 0) parentPort.unref();
if (workerData.control) installControlChannel();
installBeforeExit();
installSegmenter();
installTextDecoder();
// Children of this child go through the same emulation.
installWorkerDefaults();
installChildProcess();
await preload(workerData.preload);

if (workerData.check) {
  await checkSyntax(workerData);
} else if (workerData.script !== undefined) {
  const entry = entryOf(workerData.script);
  // A script that cannot be found is left to import() to report.
  if (entry === undefined) await import(pathToFileURL(workerData.script).href);
  else runAsMain(entry);
} else {
  await evaluate(workerData.code ?? '', workerData);
}
