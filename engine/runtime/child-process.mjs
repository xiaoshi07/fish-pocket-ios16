// node:child_process for a platform without processes. iOS forbids fork/exec,
// so the async APIs (spawn, execFile, exec, fork) are re-implemented on the
// in-process execution world: JavaScript programs (node, pnpm, npx, `#!…node`
// scripts, .bin shims — see direct.mjs) run as worker threads, the programs
// linked into the app (Python, ffmpeg: native-programs.mjs) on threads of their
// own, everything else through just-bash. The
// returned objects are ChildProcess instances with the usual streams and
// events, so execa, cross-spawn and plugins' own spawns keep working. The
// *Sync variants run the same emulation on a helper thread (sync-helper.mjs)
// while the calling thread blocks in Atomics.wait.
import cp from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import util from 'node:util';
import { EventEmitter } from 'node:events';
import { MessageChannel, Worker, receiveMessageOnPort } from 'node:worker_threads';
import { PassThrough, Writable } from 'node:stream';
import { syncBuiltinESMExports } from 'node:module';
import { parseNodeArgv, readToEnd, startNodeWorker } from './node-worker.mjs';
import { planDirect } from './direct.mjs';
import { COMMANDS, planArgv, stringEnv } from './shell.mjs';
import { execShell } from './shell-pool.mjs';
import { planNative, startNative } from './native-programs.mjs';

let nextPid = 10000;
// When a caller keeps stdin open without ending it, run a non-JS command with
// what arrived so far after this much quiet (most commands never read stdin).
const STDIN_SETTLE_MS = 100;

/** How a spawn will be served: a Node worker, a linked program, the shell, or not at all. */
function route(file, args, options, env) {
  // Node itself under the app's executable name (process.execPath is the app on iOS).
  if (file === process.execPath) return { kind: 'node', ...parseNodeArgv(args, options.cwd) };
  // A command that is just "run this Node program" streams from a worker (direct.mjs).
  const direct = planDirect(options.shell ? ['sh', '-c', [file, ...args].join(' ')] : [file, ...args], { cwd: options.cwd, env });
  if (direct) return { kind: 'node', ...direct };
  const native = planNative(options.shell ? ['sh', '-c', [file, ...args].join(' ')] : [file, ...args], { cwd: options.cwd, env });
  if (native) return { kind: 'native', native };
  if (options.shell) return { kind: 'shell', plan: { script: [file, ...args].join(' ') } };
  if (COMMANDS.has(path.basename(file))) return { kind: 'shell', plan: planArgv([file, ...args], (f) => fs.readFileSync(path.resolve(options.cwd, f), 'utf8')) };
  return { kind: 'missing' };
}

/**
 * stdin, stdout and stderr as the emulation serves them: 'pipe', 'ignore',
 * `{ std: 1 | 2 }` for our own stdout or stderr, or `{ fd }` for a descriptor
 * the caller opened. Stdin is piped or nothing: there is no stdin of ours to
 * hand on.
 */
function normalizeStdio(stdio) {
  const all = typeof stdio === 'string' ? [stdio, stdio, stdio] : [...(stdio ?? [])];
  return [0, 1, 2].map((i) => {
    const value = all[i] ?? 'pipe';
    if (value === 'pipe' || value === 'overlapped') return 'pipe';
    if (i === 0) return 'ignore';
    if (value === 'inherit') return { std: i };
    // Our own streams themselves. In a child they hold no descriptor to go by:
    // they are its thread's, not a process's.
    if (value === process.stdout) return { std: 1 };
    if (value === process.stderr) return { std: 2 };
    // A descriptor, or a stream holding one (`process.stderr`).
    const fd = typeof value === 'number' ? value : value?.fd;
    // Ours, in either slot: a real child would write where we do, so it goes
    // through our stream, which also copies it into engine.log.
    if (fd === 1 || fd === 2) return { std: fd };
    return Number.isInteger(fd) && fd >= 0 ? { fd } : 'ignore';
  });
}

/** Our own stdout or stderr. */
const ourStream = (std) => (std === 1 ? process.stdout : process.stderr);

/**
 * DSH_IOS_TRACE_SPAWN=1 prints each spawn, how it is served, where its output
 * goes and what goes wrong on the way (debugging aid).
 */
function trace(line) {
  if (process.env.DSH_IOS_TRACE_SPAWN === '1') process.stderr.write(`[spawn] ${line}\n`);
}

/** A command and where its output goes, for the trace. */
function described(file, args, stdio) {
  const streams = stdio.map((s) => (typeof s === 'string' ? s : s.std ? `our ${s.std === 1 ? 'stdout' : 'stderr'}` : `fd ${s.fd}`));
  return `${JSON.stringify([file, ...args]).slice(0, 300)} stdio=[${streams.join(', ')}]`;
}

/** native/root's binding in the app; undefined on a development machine. */
function linkedRoot() {
  try { return process._linkedBinding('dsh_root'); } catch { return undefined; }
}

/**
 * A descriptor of our own for what `fd` refers to, or undefined. In the app it
 * is native/root's dup(): the iOS sandbox refuses to open /dev/fd/N. On a
 * development machine opening /dev/fd/N duplicates N (Darwin) or reopens its
 * file (Linux).
 */
function copyDescriptor(fd) {
  const root = linkedRoot();
  try {
    const copy = root ? root.dup(fd) : fs.openSync(`/dev/fd/${fd}`, fs.constants.O_WRONLY);
    trace(`fd ${fd} held as fd ${copy} (${root ? 'dup' : '/dev/fd'})`);
    return copy;
  } catch (error) {
    trace(`fd ${fd} could not be held, its output is dropped: ${error.message}`);
    return undefined;
  }
}

/**
 * A real child inherits copies of the descriptors it is given, so callers
 * close theirs right after spawning (Claude Code's Bash tool, billion-context's
 * proxy log). Keep copies of our own. Without a copy the output is dropped, not
 * written to the caller's number: once the caller closes it, the next file,
 * socket or worker event loop opened takes that number, and the child's output
 * would land in it (writes to a worker's kqueue fail with ENXIO). Returns the
 * copies to close when the child is done.
 */
function holdDescriptors(stdio) {
  const copies = new Map();
  for (const [i, entry] of stdio.entries()) {
    if (entry?.fd === undefined) continue;
    if (!copies.has(entry.fd)) copies.set(entry.fd, copyDescriptor(entry.fd));
    const copy = copies.get(entry.fd);
    stdio[i] = copy === undefined ? 'ignore' : { fd: copy };
  }
  return [...copies.values()].filter((copy) => copy !== undefined);
}

/**
 * Writes straight to a descriptor, so the bytes are there once the child exits.
 * A write that fails (the descriptor went away: ENXIO, EBADF, EPIPE) loses that
 * child's output and nothing else, as it would for a real child. Passing the
 * error on would be an uncaught exception in the engine, and the stream piped
 * in would stop flowing, so the child would never be reported as exited and
 * whoever waits for it would wait forever.
 */
function fdSink(fd) {
  let broken = false;
  return new Writable({
    write(chunk, encoding, callback) {
      if (!broken) broken = !writeAll(fd, chunk);
      callback();
    },
  });
}

/**
 * Write all of `data` to `fd` (one write to a pipe or socket may take less).
 * False if a write fails: the descriptor went away (ENXIO, EBADF, EPIPE).
 */
function writeAll(fd, data) {
  try {
    for (let at = 0; at < data.length;) {
      const written = fs.writeSync(fd, data, at);
      if (written <= 0) break;
      at += written;
    }
    return true;
  } catch (error) {
    trace(`fd ${fd} cannot be written, output dropped: ${error.message}`);
    return false;
  }
}

/**
 * The arguments and the options of a call, as Node reads them
 * (normalizeSpawnArguments): either may be left out, and arguments that are
 * undefined or null are none, with the options still the ones that follow.
 */
function argsAndOptions(args, options) {
  if (Array.isArray(args)) return [args, options];
  return args == null ? [[], options] : [[], args];
}

/** Node's AbortError (lib/internal/errors.js): what a child tells that its `signal` stopped, with the signal's reason for its cause. */
class AbortError extends Error {
  constructor(reason) {
    super('The operation was aborted', { cause: reason });
    this.code = 'ABORT_ERR';
    this.name = 'AbortError';
  }
}

function spawn(file, args, options) {
  [args, options] = argsAndOptions(args, options);
  options = { ...options, cwd: options?.cwd ? path.resolve(String(options.cwd)) : process.cwd() };
  args = args.map(String);
  const stdio = normalizeStdio(options.stdio);
  const dups = holdDescriptors(stdio);
  const child = Object.create(cp.ChildProcess.prototype);
  EventEmitter.call(child);
  Object.assign(child, {
    pid: nextPid++, connected: false, killed: false, exitCode: null, signalCode: null,
    spawnfile: file, spawnargs: [file, ...args],
    stdin: stdio[0] === 'pipe' ? new PassThrough() : null,
    stdout: stdio[1] === 'pipe' ? new PassThrough() : null,
    stderr: stdio[2] === 'pipe' ? new PassThrough() : null,
  });
  // As in Node, an entry for each one `stdio` has. Past the third there is no
  // stream to give: an 'ipc' has none, and none other is served.
  const beyond = Array.isArray(options.stdio) ? options.stdio.slice(3) : [];
  child.stdio = [child.stdin, child.stdout, child.stderr, ...beyond.map(() => null)];
  const sinks = [];
  const sink = (i) => {
    if (stdio[i] === 'pipe') return child.stdio[i];
    if (stdio[i]?.std) return ourStream(stdio[i].std);
    if (stdio[i]?.fd !== undefined) return (sinks[i] ??= fdSink(stdio[i].fd));
    return null;
  };
  // What the child's output is read from. Going to a descriptor or to our own
  // stream, it is awaited before 'exit': a process has written it by then.
  // Going to a stream of the caller's, that stream ends when it has all of it.
  const draining = [];
  const fed = new Map();
  const feed = (source, target) => {
    if (!target) { source.resume(); return; }
    source.pipe(target, { end: false });
    if (target === child.stdout || target === child.stderr) fed.set(target, readToEnd(source));
    else draining.push(readToEnd(source));
  };
  const env = stringEnv(options.env ?? process.env);
  const plan = route(file, args, options, env);
  trace(`${plan.kind} ${described(file, args, stdio)} shell=${Boolean(options.shell)}`);
  // An 'ipc' among the stdio asks for a channel, as fork's does. A child that is
  // Node has one: process.send and 'message' there, send and 'message' here.
  // What the shell serves and the programs linked into the app have none.
  const ipc = plan.kind === 'node' && Array.isArray(options.stdio) && options.stdio.includes('ipc');
  // Until the child has started there is nothing to stop: a kill in the tick of
  // the call is kept for when it has, the first one if there are several.
  let early = null;
  let stop = (signal) => { early ??= signal; };
  // What is sent before the worker starts is queued.
  const outbox = [];
  let post = (data) => { outbox.push(data); };
  // The channel is gone: the child closed it, or has ended.
  const disconnected = () => {
    if (!child.connected) return;
    child.connected = false;
    child.emit('disconnect');
  };
  if (ipc) {
    const error = (message, code) => Object.assign(new Error(message), { code });
    child.connected = true;
    child.send = (message, handle, sendOptions, callback) => {
      callback = [handle, sendOptions, callback].find((value) => typeof value === 'function');
      if (!child.connected) {
        const failure = error('Channel closed', 'ERR_IPC_CHANNEL_CLOSED');
        process.nextTick(() => (callback ? callback(failure) : child.emit('error', failure)));
        return false;
      }
      try { post({ ipc: message }); } catch {}
      if (callback) process.nextTick(callback, null);
      return true;
    };
    child.disconnect = () => {
      if (!child.connected) { child.emit('error', error('IPC channel is already disconnected', 'ERR_IPC_DISCONNECTED')); return; }
      post({ ipcDisconnect: true });
      child.connected = false;
      process.nextTick(() => child.emit('disconnect'));
    };
  }
  child.ref = () => {};
  child.unref = () => {};
  child.kill = (signal = 'SIGTERM') => {
    if (child.exitCode !== null || child.signalCode !== null) return false;
    child.killed = true;
    stop(signal);
    return true;
  };

  /**
   * The child is gone, and what it wrote may not be read yet: a reader slower
   * than the child has megabytes still to come. As in Node
   * (lib/internal/child_process.js), 'exit' says so at once, whoever is reading;
   * each stream of the caller's ends when all the child wrote has gone through
   * it; a tick after 'exit' what nobody reads is pulled through (flushStdio), so
   * that it ends too; and 'close' follows the last stream to close.
   */
  const finish = async (code, signal) => {
    await Promise.all(draining);
    for (const fd of dups) { try { fs.closeSync(fd); } catch {} }
    child.exitCode = code;
    child.signalCode = signal;
    disconnected();
    child.emit('exit', code, signal);
    // Node destroys the stdin pipe of a child that has exited. execa waits for
    // every stdio stream to settle, so one left open hangs it — pnpm resolving a
    // git dependency (`git config --get core.sshCommand`) never got past it.
    if (child.stdin && !child.stdin.destroyed) child.stdin.destroy();
    const streams = [child.stdout, child.stderr].filter(Boolean);
    for (const stream of streams) {
      const source = fed.get(stream);
      if (source) source.then(() => stream.end()); else stream.end();
    }
    process.nextTick(() => { for (const stream of streams) if (stream.readable) stream.resume(); });
    await Promise.all(streams.map((stream) => new Promise((resolve) => (stream.closed ? resolve() : stream.once('close', resolve)))));
    child.emit('close', code, signal);
  };

  process.nextTick(() => {
    if (plan.kind === 'missing') {
      const error = Object.assign(new Error(`spawn ${file} ENOENT`), { errno: -2, code: 'ENOENT', syscall: `spawn ${file}`, path: file, spawnargs: args });
      child.emit('error', error);
      child.exitCode = -2;
      child.stdin?.destroy();
      child.stdout?.end();
      child.stderr?.end();
      child.emit('close', -2, null);
      return;
    }
    child.emit('spawn');
    // Killed before it started: it ends there, as a process just started would, having done nothing.
    if (early) { finish(null, early); return; }
    if (plan.kind === 'node') runNode(plan);
    else if (plan.kind === 'native') runNative(plan.native);
    else runShell(plan.plan);
  });

  // What stops the child before its time, as in Node's spawn (lib/child_process.js),
  // whatever serves it: a `timeout` that has passed, called off when the child ends
  // first, and a `signal` that aborts, each with `killSignal`. A signal that had
  // aborted before the call stops the child a tick after it has started. When the
  // kill has gone out the child tells an 'error' of it, an AbortError. To a child
  // that has ended none goes out, and nothing listens to the signal by then.
  const killSignal = options.killSignal ?? 'SIGTERM';
  if (options.timeout > 0) {
    const timer = setTimeout(() => child.kill(killSignal), options.timeout);
    child.once('exit', () => clearTimeout(timer));
  }
  if (options.signal) {
    const aborted = () => { if (child.kill(killSignal)) child.emit('error', new AbortError(options.signal.reason)); };
    if (options.signal.aborted) process.nextTick(aborted);
    else {
      options.signal.addEventListener('abort', aborted, { once: true });
      child.once('exit', () => options.signal.removeEventListener('abort', aborted));
    }
  }

  function runNode(parsed) {
    if (parsed.version) { sink(1)?.write(`${process.version}\n`); return finish(0, null); }
    const worker = startNodeWorker({ ...parsed, cwd: options.cwd, env: parsed.env ?? env, stdin: stdio[0] === 'pipe', ipc });
    if (ipc) {
      worker.worker.on('message', (data) => {
        if (data?.ipcDisconnect) disconnected();
        else if (data && 'ipc' in data) child.emit('message', data.ipc);
      });
      post = (data) => worker.worker.postMessage(data);
      for (const data of outbox.splice(0)) post(data);
    }
    if (child.stdin) child.stdin.pipe(worker.stdin);
    feed(worker.stdout, sink(1));
    feed(worker.stderr, sink(2));
    let killedWith = null;
    stop = (signal) => { killedWith = signal; worker.worker.terminate(); };
    worker.exited.then((code) => {
      const signal = killedWith ?? worker.signal;
      finish(signal ? null : code, signal);
    });
  }

  function runNative(planned) {
    let running;
    try {
      running = startNative(planned, options.cwd);
    } catch (error) {
      sink(2)?.write(`${error?.message ?? error}\n`);
      return finish(127, null);
    }
    if (child.stdin) child.stdin.pipe(running.stdin); else running.stdin.end();
    // A linked program closes its pipes as it ends (native/python, native/ffmpeg), so each of these is read to its end.
    feed(running.stdout, sink(1));
    feed(running.stderr, sink(2));
    stop = (signal) => running.kill(signal);
    running.exited.then(({ code, signal }) => finish(code, signal));
  }

  async function runShell({ script, args: shellArgs, scriptFromStdin }) {
    const abort = new AbortController();
    let killedWith = null;
    stop = (signal) => { killedWith = signal; abort.abort(); };
    const input = await readStdin(child.stdin);
    let result;
    try {
      result = await execShell(undefined, scriptFromStdin ? input : script, {
        ...(shellArgs ? { args: shellArgs } : {}),
        ...(scriptFromStdin ? {} : { stdin: input }),
        cwd: options.cwd, env, replaceEnv: true, rawScript: true, signal: abort.signal,
      });
    } catch (error) {
      result = { stdout: '', stderr: `${error?.message ?? error}\n`, exitCode: 127 };
    }
    sink(1)?.write(result.stdout ?? '');
    sink(2)?.write(result.stderr ?? '');
    finish(killedWith ? null : result.exitCode, killedWith);
  }

  return child;
}

function readStdin(stream) {
  if (!stream) return Promise.resolve('');
  return new Promise((resolve) => {
    const parts = [];
    let timer;
    const done = () => { clearTimeout(timer); stream.removeAllListeners('data'); resolve(Buffer.concat(parts).toString('utf8')); };
    const settle = () => { clearTimeout(timer); timer = setTimeout(done, STDIN_SETTLE_MS); };
    stream.on('data', (chunk) => { parts.push(Buffer.from(chunk)); settle(); });
    stream.once('end', done);
    stream.once('finish', () => setImmediate(done));
    settle();
  });
}

/** What exec, execFile and the synchronous three collect of a child's output, unless the caller says: Node's 1 MB. */
const DEFAULT_MAX_BUFFER = 1024 * 1024;

/** Node's check of a `maxBuffer`, and its error (validateMaxBuffer). */
function checkMaxBuffer(maxBuffer) {
  if (maxBuffer == null || (typeof maxBuffer === 'number' && maxBuffer >= 0)) return;
  throw Object.assign(new RangeError(`The value of "options.maxBuffer" is out of range. It must be a positive number. Received ${util.inspect(maxBuffer)}`), { code: 'ERR_OUT_OF_RANGE' });
}

/**
 * execFile(), collecting the child's output as Node does (lib/child_process.js):
 * stdout and stderr each up to `maxBuffer`, decoded as it comes and counted in
 * bytes. The chunk that passes the limit is cut where the count says, in
 * characters when it is text, the child is killed, and the callback gets what
 * was read with ERR_CHILD_PROCESS_STDIO_MAXBUFFER.
 */
function execFile(file, args, options, callback) {
  // The arguments, the options and the callback as Node reads them
  // (normalizeExecFileArgs): each may be left out, and arguments or options
  // that are undefined or null are none, with the rest where it stands. So
  // what stands first and is no list of arguments is the options, with the
  // callback after it, and a function where the options would be is the callback.
  if (args != null && !Array.isArray(args)) { callback = options; options = args; args = null; }
  if (typeof options === 'function') { callback = options; options = null; }
  args ??= [];
  options = { encoding: 'utf8', maxBuffer: DEFAULT_MAX_BUFFER, ...options };
  checkMaxBuffer(options.maxBuffer);
  // Of the options, spawn is handed what Node's execFile hands it and no more:
  // where the child runs, its environment, whether a shell runs it, and what
  // aborts it. (Node's hands on four more, which nothing here acts on: uid, gid,
  // windowsHide, windowsVerbatimArguments.) So nothing is read of a `stdio`: the
  // child's stdin, stdout and stderr are pipes whatever it says, its output
  // being what the callback is handed, and an 'ipc' in it gets no channel.
  const child = spawn(file, args, { cwd: options.cwd, env: options.env, shell: options.shell, signal: options.signal });
  const encoding = options.encoding !== 'buffer' && Buffer.isEncoding(options.encoding) ? options.encoding : null;
  let past;
  /** Collect `child[name]`; the result gives what was read. */
  const collect = (name) => {
    const stream = child[name];
    const parts = [];
    let length = 0;
    if (encoding) stream?.setEncoding(encoding);
    stream?.on('data', (chunk) => {
      const text = stream.readableEncoding;
      const size = text ? Buffer.byteLength(chunk, text) : chunk.length;
      length += size;
      // Nothing is past Infinity, nor past a maxBuffer that is there and undefined.
      if (!(length > options.maxBuffer)) { parts.push(chunk); return; }
      const room = options.maxBuffer - (length - size);
      parts.push(text ? chunk.slice(0, room) : chunk.subarray(0, room));
      past = Object.assign(new RangeError(`${name} maxBuffer length exceeded`), { code: 'ERR_CHILD_PROCESS_STDIO_MAXBUFFER' });
      child.stdout?.destroy();
      child.stderr?.destroy();
      child.kill(options.killSignal ?? 'SIGTERM');
    });
    return () => (encoding || stream?.readableEncoding ? parts.join('') : Buffer.concat(parts));
  };
  const out = collect('stdout');
  const err = collect('stderr');
  let timer;
  if (options.timeout > 0) timer = setTimeout(() => child.kill(options.killSignal ?? 'SIGTERM'), options.timeout);
  let settled = false;
  const settle = (error, code, signal) => {
    if (settled) return;
    settled = true;
    clearTimeout(timer);
    const stdout = out();
    const stderr = err();
    const cmd = [file, ...args].join(' ');
    error ??= past;
    if (!error && (code !== 0 || signal)) {
      error = Object.assign(new Error(`Command failed: ${cmd}\n${stderr}`), { code, killed: child.killed, signal });
    }
    if (error) error.cmd = cmd;
    callback?.(error ?? null, stdout, stderr);
  };
  // An 'error' of the child is the callback's at once, as in Node (errorhandler):
  // the command is not there, or the signal stopped the child. The callback has
  // what was read by then, nothing more is read, and how the child ends after
  // that is not told a second time.
  child.on('error', (error) => {
    child.stdout?.destroy();
    child.stderr?.destroy();
    settle(error);
  });
  child.once('close', (code, signal) => settle(null, code, signal));
  return child;
}

function exec(command, options, callback) {
  if (typeof options === 'function') { callback = options; options = {}; }
  return execFile(command, [], { ...options, shell: true }, callback);
}

for (const fn of [execFile, exec]) {
  Object.defineProperty(fn, util.promisify.custom, {
    value: (...args) => {
      let child;
      const promise = new Promise((resolve, reject) => {
        child = fn(...args, (error, stdout, stderr) => (error ? reject(Object.assign(error, { stdout, stderr })) : resolve({ stdout, stderr })));
      });
      promise.child = child;
      return promise;
    },
  });
}

/**
 * fork(): a Node worker with an IPC channel (process.send / 'message'), started
 * with the `execArgv` it is given: node's own options, ahead of the script.
 * Given none, the child gets none, where Node passes on those of the process
 * that forks. Here process.execArgv is not that: in the engine it is the app's
 * own, and in a child what its thread was started with (node-worker.mjs), not
 * the options the child was given.
 *
 * The child's stdin, stdout and stderr are what `stdio` names, read as Node's
 * fork reads it: one word for all three, or an array, whose first three they
 * are and which has to ask for the channel with an 'ipc' of its own. Given
 * neither, all three are piped when `silent`, and the caller's own otherwise.
 * The 'ipc' is what gets the child its channel, as for any spawn.
 */
function fork(modulePath, args, options) {
  [args, options] = argsAndOptions(args, options);
  const all = (word) => [word, word, word, 'ipc'];
  let stdio = options?.stdio;
  if (typeof stdio === 'string') {
    if (!['pipe', 'overlapped', 'ignore', 'inherit'].includes(stdio)) throw Object.assign(new TypeError(`The argument 'stdio' is invalid. Received ${util.inspect(stdio)}`), { code: 'ERR_INVALID_ARG_VALUE' });
    stdio = all(stdio);
  } else if (!Array.isArray(stdio)) {
    stdio = all(options?.silent ? 'pipe' : 'inherit');
  } else if (!stdio.includes('ipc')) {
    throw Object.assign(new Error("Forked processes must have an IPC channel, missing value 'ipc' in options.stdio"), { code: 'ERR_CHILD_PROCESS_IPC_REQUIRED' });
  }
  return spawn(process.execPath, [...(options?.execArgv ?? []), String(modulePath), ...args], { ...options, stdio });
}

// One helper per thread, created on first use; unref'd so it never keeps the thread alive.
let helper;
function syncHelper() {
  if (helper) return helper;
  helper = new Worker(new URL('./sync-helper.mjs', import.meta.url), { execArgv: [] });
  helper.unref();
  helper.on('exit', () => { helper = undefined; });
  return helper;
}

/**
 * spawnSync(): run the emulated spawn on the helper thread and block until it
 * settles. The helper holds what the caller reads of stdout and stderr to
 * `maxBuffer`, the two together, as Node's spawnSync does; 0, null and a
 * maxBuffer that is there and undefined are no limit there.
 */
function spawnSync(file, args, options) {
  [args, options] = argsAndOptions(args, options);
  options = { maxBuffer: DEFAULT_MAX_BUFFER, ...options };
  checkMaxBuffer(options.maxBuffer);
  const { input, timeout = 0, killSignal = 'SIGTERM', maxBuffer, encoding = 'buffer' } = options;
  const stdio = normalizeStdio(options.stdio);
  // What Node's errors call the command: run by a shell, the shell and its `-c`.
  const shell = options.shell ? (typeof options.shell === 'string' ? options.shell : '/bin/sh') : undefined;
  const named = shell ? { file: shell, args: ['-c', [file, ...args].join(' ')] } : { file: String(file), args: args.map(String) };
  const request = {
    file: String(file),
    args: args.map(String),
    options: {
      cwd: options.cwd ? path.resolve(String(options.cwd)) : process.cwd(),
      env: stringEnv(options.env ?? process.env),
      shell: options.shell,
    },
    input: input === undefined ? undefined : typeof input === 'string' ? Buffer.from(input, options.encoding && options.encoding !== 'buffer' ? options.encoding : 'utf8') : Buffer.from(input),
    timeout, killSignal, maxBuffer,
    name: named.file,
    // Of stdout and stderr: what the caller reads, what is written elsewhere once the command is done, what nobody gets.
    kept: [1, 2].map((i) => (stdio[i] === 'pipe' ? 'read' : stdio[i] === 'ignore' ? 'dropped' : 'passed')),
  };
  const flag = new Int32Array(new SharedArrayBuffer(4));
  const { port1, port2 } = new MessageChannel();
  syncHelper().postMessage({ request, port: port2, flag }, [port2]);
  Atomics.wait(flag, 0, 0);
  const result = receiveMessageOnPort(port1).message;
  port1.close();
  const decode = (buffer) => (encoding && encoding !== 'buffer' ? Buffer.from(buffer).toString(encoding) : Buffer.from(buffer));
  const stdout = decode(result.stdout);
  const stderr = decode(result.stderr);
  // Output not piped back goes out once the command has finished: to our own
  // stream, or to the caller's descriptor, still open since the caller was blocked.
  trace(`sync ${described(file, args, stdio)} status=${result.status} out=${result.stdout.length}B err=${result.stderr.length}B`);
  for (const [i, data] of [[1, result.stdout], [2, result.stderr]]) {
    if (stdio[i].std) ourStream(stdio[i].std).write(data);
    else if (stdio[i].fd !== undefined) writeAll(stdio[i].fd, data);
  }
  const out = {
    pid: result.pid ?? 0,
    output: [null, stdout, stderr],
    stdout,
    stderr,
    status: result.status,
    signal: result.signal,
  };
  if (result.error) {
    out.error = Object.assign(new Error(result.error.message), result.error, { spawnargs: named.args });
  }
  return out;
}

/** execFileSync(): stdout on success, or a thrown error carrying status/stdout/stderr — as Node does. */
function execFileSync(file, args, options) {
  [args, options] = argsAndOptions(args, options);
  // As Node: given no stdio, stderr is read like stdout, counted with it against
  // maxBuffer, and shown on our own stderr once the command is done.
  const result = spawnSync(file, args, options);
  if (!options?.stdio && result.stderr) process.stderr.write(result.stderr);
  if (result.error) throw Object.assign(result.error, result);
  if (result.status !== 0 || result.signal) {
    const command = [file, ...args].join(' ');
    const stderr = Buffer.isBuffer(result.stderr) ? result.stderr.toString() : result.stderr;
    throw Object.assign(new Error(`Command failed: ${command}${stderr ? `\n${stderr}` : ''}`), {
      status: result.status, signal: result.signal, stdout: result.stdout, stderr: result.stderr, output: result.output, pid: result.pid,
    });
  }
  return result.stdout;
}

function execSync(command, options) {
  return execFileSync(String(command), [], { ...options, shell: true });
}

let installed = false;
/** Replace child_process's APIs; ESM named imports see it through syncBuiltinESMExports. */
export function installChildProcess() {
  if (installed) return;
  installed = true;
  Object.assign(cp, { spawn, execFile, exec, fork, spawnSync, execFileSync, execSync });
  syncBuiltinESMExports();
}

export { spawn, execFile, exec, fork, spawnSync, execFileSync, execSync };
