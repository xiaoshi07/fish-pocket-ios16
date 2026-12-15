// The engine runs scripts in shell workers (shell-worker.mjs), one script per
// worker at a time, instead of on its own thread. just-bash keeps the thread
// it runs on: a sed over a 10 MB file held the engine for 7 s, and every
// conversation, bot and group member with it — no streamed replies, no other
// commands, requests failing (#451). Here such a script holds only its own
// worker, and a second conversation's command gets another one.
//
// Idle workers are kept for the next script (starting one loads the whole
// interpreter): one indefinitely, the others for IDLE_MS. Not one a script left
// with a heap over RETIRE_HEAP_MB: an idle worker allocates nothing, so V8
// never collects what the script dropped — after a sed and a sort over a
// 10 MB file, 600 MB of garbage stayed for good (on the engine's thread the
// engine's own work collected it soon). Ending the worker frees it all; the
// next script starts a new one, about 0.1 s. At most MAX_WORKERS
// run at once, each an isolate of its own; further scripts wait for one to be
// free. Stopping a script asks its worker to abort, which just-bash honours
// between commands; one still computing after ABORT_GRACE_MS has its worker
// terminated, which also stops what used to run on until done.
//
// Commands that need the engine's thread (shell.mjs hostCommands) come back
// here and run as before: in the conversation that started the script (its
// action caller), over the same confined filesystem view.
//
// The engine's pool writes `[shell]` lines to engine.log: always for what is
// rare and worth knowing on a phone (a worker started or ended, with the
// process's memory; a script that ran over SLOW_MS, waited for a worker, or
// had its worker ended), and for every script in Debug builds. Never the
// script itself: only its first word.
import { Worker } from 'node:worker_threads';
import { createCommandContext } from 'just-bash';
import { PRELOAD } from './real-paths.mjs';
import { currentActionCaller, withActionCaller } from './action-command.mjs';
import { hostCommands, shell } from './shell.mjs';
import { normalizeWritable, shellFs, writableKey } from './shell-core.mjs';

const ENTRY = new URL('./shell-worker.mjs', import.meta.url);

export const MAX_WORKERS = 6;
export const IDLE_MS = 30_000;
export const ABORT_GRACE_MS = 500;
export const SLOW_MS = 1000;
export const RETIRE_HEAP_MB = 64;

/** What just-bash answers for a script stopped before it finished. */
const ABORTED = { stdout: '', stderr: 'bash: execution aborted\n', exitCode: 124 };

const ms = (since) => Math.round(performance.now() - since);
const rss = () => `rss ${Math.round(process.memoryUsage.rss() / 1048576)} MB`;
/** A script's first word, for the log: what ran, without its arguments. */
const firstWord = (script) => /^[\s;]*([\w./+-]{1,40})/.exec(String(script))?.[1] ?? '?';

export class ShellPool {
  idle = [];
  waiting = [];
  workers = new Set();
  fsViews = new Map();
  nextRun = 0;
  nextWorker = 1;

  /**
   * @param {object} [options]
   * @param {number} [options.max] - workers running at once.
   * @param {number} [options.idleMs] - how long an idle worker beyond the first is kept.
   * @param {number} [options.abortGraceMs] - how long an aborted script may take to stop on its own.
   * @param {(writable?: string[]) => Map<string, object>} [options.engineCommands] - the commands run on this thread.
   * @param {(line: string) => void} [options.log] - where `[shell]` lines go; none by default.
   * @param {boolean} [options.trace] - log every script, not just the slow or unusual ones.
   * @param {number} [options.slowMs] - a script running longer is logged.
   * @param {number} [options.retireHeapMB] - a worker left with a larger heap is ended, not kept.
   */
  constructor({ max = MAX_WORKERS, idleMs = IDLE_MS, abortGraceMs = ABORT_GRACE_MS, engineCommands = hostCommands, log, trace = false, slowMs = SLOW_MS, retireHeapMB = RETIRE_HEAP_MB } = {}) {
    this.max = max;
    this.idleMs = idleMs;
    this.abortGraceMs = abortGraceMs;
    this.log = log ?? (() => {});
    this.trace = trace;
    this.slowMs = slowMs;
    this.retireHeapMB = retireHeapMB;
    this.engineCommands = engineCommands;
    this.hostNames = [...engineCommands().keys()];
  }

  /**
   * Run a script as shell(writable).exec(script, options) would, in a worker.
   * @returns {Promise<{ stdout: string, stderr: string, exitCode: number, env?: object }>}
   */
  exec(writable, script, options = {}) {
    writable = normalizeWritable(writable);
    const { signal, ...rest } = options;
    const job = {
      id: this.nextRun++,
      script,
      options: rest,
      writable,
      // The conversation running the script, for device, browser… (action-command.mjs).
      owner: currentActionCaller(),
      calls: new Map(),
      hosted: [],
      signal,
      created: performance.now(),
    };
    return new Promise((resolve) => {
      job.resolve = resolve;
      if (signal?.aborted) return resolve(ABORTED);
      job.onAbort = () => this.abort(job);
      signal?.addEventListener('abort', job.onAbort, { once: true });
      const worker = this.take();
      if (worker) this.start(worker, job);
      else {
        this.waiting.push(job);
        this.log(`#${job.id} ${firstWord(script)} waits for a worker: all ${this.workers.size} busy, ${this.waiting.length} waiting`);
      }
    });
  }

  /** An idle worker, or a new one while under the limit. */
  take() {
    const worker = this.idle.pop();
    if (worker) {
      clearTimeout(worker.idleTimer);
      return worker;
    }
    return this.workers.size < this.max ? this.spawn() : undefined;
  }

  spawn() {
    const worker = new Worker(ENTRY, {
      workerData: { hostNames: this.hostNames },
      execArgv: [...PRELOAD],
      // Node's per-worker fd bookkeeping misreads module-loader fds on iOS (worker-defaults.mjs).
      trackUnmanagedFds: false,
    });
    worker.n = this.nextWorker++;
    worker.spawned = performance.now();
    this.workers.add(worker);
    worker.on('message', (message) => this.receive(worker, message));
    worker.on('error', (error) => { worker.failure = error; });
    worker.on('exit', () => this.lost(worker));
    return worker;
  }

  start(worker, job) {
    worker.job = job;
    job.worker = worker;
    job.started = performance.now();
    worker.ref();
    worker.postMessage({ run: { id: job.id, script: job.script, options: job.options, writable: job.writable } });
  }

  receive(worker, message) {
    if (message?.ready) {
      worker.ready = true;
      this.log(`worker ${worker.n} ready in ${ms(worker.spawned)} ms, heap ${message.ready.heapMB} MB (${this.workers.size} workers, ${rss()})`);
      return;
    }
    const job = worker.job;
    if (!job) return;
    if (message?.host) void this.host(worker, job, message.host);
    else if (message?.hostAbort !== undefined) job.calls.get(message.hostAbort)?.abort();
    else if (message?.done?.id === job.id) {
      worker.heapMB = message.done.heapMB;
      this.finish(job, message.done.result);
    } else if (message?.failed?.id === job.id) {
      worker.heapMB = message.failed.heapMB;
      this.finish(job, { stdout: '', stderr: `${message.failed.message}\n`, exitCode: 127 });
    }
  }

  /** Run one command on this thread for the script in `worker`. */
  async host(worker, job, { call, name, args, cwd, stdin, env, exportedEnv }) {
    const abort = new AbortController();
    job.calls.set(call, abort);
    const began = performance.now();
    let reply;
    try {
      const command = this.engineCommands(job.writable).get(name);
      if (!command) throw new Error(`${name}: command not found`);
      const ctx = createCommandContext({
        fs: this.fsView(job.writable), cwd, env: new Map(Object.entries(env ?? {})), exportedEnv, stdin, signal: abort.signal,
      });
      const result = await withActionCaller(job.owner, () => command.execute(args, ctx));
      reply = { hostResult: { call, result } };
    } catch (error) {
      reply = { hostError: { call, message: error?.message ?? String(error) } };
    } finally {
      job.calls.delete(call);
      job.hosted.push(`${name} ${ms(began)} ms`);
    }
    if (worker.job !== job) return;
    try {
      worker.postMessage(reply);
    } catch {
      // Not cloneable (a result carrying more than an ExecResult): what the shell reads of it.
      const { stdout = '', stderr = '', exitCode = 1 } = reply.hostResult?.result ?? {};
      worker.postMessage({ hostResult: { call, result: { stdout, stderr, exitCode } } });
    }
  }

  /** The filesystem view the interpreter has under this confinement, for commands run here. */
  fsView(writable) {
    const key = writableKey(writable);
    let view = this.fsViews.get(key);
    if (!view) {
      view = shellFs(writable);
      this.fsViews.set(key, view);
    }
    return view;
  }

  abort(job) {
    if (job.settled) return;
    const queued = this.waiting.indexOf(job);
    if (queued >= 0) {
      this.waiting.splice(queued, 1);
      return this.finish(job, ABORTED);
    }
    for (const call of job.calls.values()) call.abort();
    const { worker } = job;
    worker.postMessage({ abort: job.id });
    // A script computing in one command does not see the abort until that command ends.
    job.graceTimer = setTimeout(() => {
      if (job.settled) return;
      this.log(`#${job.id} ${firstWord(job.script)} still running ${this.abortGraceMs} ms after stop: ending worker ${worker.n}`);
      worker.terminating = true;
      worker.endedFor = 'stopped mid-command';
      this.finish(job, ABORTED);
      void worker.terminate();
    }, this.abortGraceMs);
  }

  finish(job, result) {
    if (job.settled) return;
    job.settled = true;
    clearTimeout(job.graceTimer);
    const took = ms(job.created);
    if (this.trace || took >= this.slowMs) {
      const waited = job.started === undefined ? 'never started' : `waited ${Math.round(job.started - job.created)} ms`;
      const hosted = job.hosted.length ? `; on the engine: ${job.hosted.join(', ')}` : '';
      const heap = job.worker?.heapMB === undefined ? '' : `, heap ${job.worker.heapMB} MB`;
      this.log(`#${job.id} ${firstWord(job.script)} ${took} ms, exit ${result.exitCode} (${waited}${job.worker ? `, worker ${job.worker.n}` : ''}${heap}${hosted})`);
    }
    job.signal?.removeEventListener('abort', job.onAbort);
    for (const call of job.calls.values()) call.abort();
    job.resolve(result);
    const { worker } = job;
    if (!worker || worker.job !== job) return;
    worker.job = undefined;
    // Terminated after the grace period: lost() hands its place to the next script.
    if (!this.workers.has(worker) || worker.terminating) return;
    this.release(worker);
  }

  /** A worker done with its script: the next waiting script, or the idle list. */
  release(worker) {
    if (worker.heapMB > this.retireHeapMB) {
      // lost() starts a waiting script on a new worker in its place.
      worker.terminating = true;
      worker.endedFor = `heap ${worker.heapMB} MB`;
      void worker.terminate();
      return;
    }
    const next = this.waiting.shift();
    if (next) return this.start(worker, next);
    worker.unref();
    this.idle.push(worker);
    // The first idle worker stays; the others go after a while.
    if (this.idle.length > 1) {
      worker.idleTimer = setTimeout(() => {
        const at = this.idle.indexOf(worker);
        if (at < 0) return;
        this.idle.splice(at, 1);
        worker.terminating = true;
        worker.endedFor = `idle ${Math.round(this.idleMs / 1000)} s`;
        void worker.terminate();
      }, this.idleMs);
      worker.idleTimer.unref?.();
    }
  }

  /** A worker exited: settle its script, and start a waiting one in its place. */
  lost(worker) {
    this.workers.delete(worker);
    const at = this.idle.indexOf(worker);
    if (at >= 0) this.idle.splice(at, 1);
    clearTimeout(worker.idleTimer);
    const { job } = worker;
    worker.job = undefined;
    const why = worker.endedFor ?? (worker.failure ? `failed: ${worker.failure.message}` : 'exited');
    if (!this.closing) this.log(`worker ${worker.n} ended (${why}${job && !job.settled ? ` during #${job.id}` : ''}; ${this.workers.size} left, ${rss()})`);
    if (job && !job.settled) {
      const reason = worker.failure?.message ?? 'the shell worker stopped';
      this.finish(job, { stdout: '', stderr: `bash: ${reason}\n`, exitCode: 127 });
    }
    const next = this.waiting.shift();
    if (next) {
      const replacement = this.take();
      if (replacement) this.start(replacement, next);
      else this.waiting.unshift(next);
    }
  }

  /** Stop every worker; running scripts end as aborted. */
  async close() {
    this.closing = true;
    for (const job of this.waiting.splice(0)) this.finish(job, ABORTED);
    const all = [...this.workers];
    for (const worker of all) {
      worker.terminating = true;
      if (worker.job) this.finish(worker.job, ABORTED);
    }
    await Promise.all(all.map((worker) => worker.terminate()));
  }
}

let pool;

/** Run the engine's scripts in shell workers from now on (boot.mjs), logging to engine.log. */
export function useShellWorkers(options) {
  pool ??= new ShellPool({
    log: (line) => console.log(`[shell] ${line}`),
    // Debug builds (NodeEngine.swift): every script, not just the slow ones.
    trace: process.env.DSH_IOS_DEBUG === '1',
    ...options,
  });
  return pool;
}

/**
 * Run a script under a confinement: in a shell worker once useShellWorkers()
 * has been called on this thread (the engine's), otherwise on this thread —
 * a Node child's child_process and the spawnSync helper are threads of their own.
 */
export function execShell(writable, script, options) {
  return pool ? pool.exec(writable, script, options) : shell(writable).exec(script, options);
}
