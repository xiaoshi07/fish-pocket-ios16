// A shell worker: one thread running just-bash for the engine (shell-pool.mjs),
// so a script that computes for seconds — sed over a large file, a long bash
// loop — holds this thread and not the engine's, and one conversation's
// command does not wait behind another's. The pool gives a worker one script
// at a time.
//
// The commands that need the engine's thread (shell.mjs hostCommands: device,
// browser, node, git, python…) are stand-ins here: each sends its arguments,
// working directory, environment and stdin to the engine, which runs the real
// command for the conversation that started the script and sends its result
// back. Everything else, the interpreter and its own commands, runs here.
//
// Messages from the engine: { run: { id, script, options, writable } },
// { abort: id }, { hostResult: { call, result } }, { hostError: { call, message } }.
// To the engine: { ready: { heapMB } } once loaded, { host: { call, name, args,
// cwd, stdin, env, exportedEnv } }, { hostAbort: call }, { done: { id, result, heapMB } },
// { failed: { id, message, heapMB } }.
import { parentPort, workerData } from 'node:worker_threads';
import { defineCommand } from 'just-bash';
import { LOCAL_COMMANDS, createShell, writableKey } from './shell-core.mjs';
import { installSegmenter } from './intl-segmenter.mjs';
import { installTextDecoder } from './text-decoder.mjs';

// What the engine's thread has (boot.mjs), for the commands that run here.
installSegmenter();
installTextDecoder();

/** This worker's heap, garbage included: the pool retires a worker that a script left large. */
const heapMB = () => Math.round(process.memoryUsage().heapUsed / 1048576);

let nextCall = 0;
const calls = new Map();
const runs = new Map();

/** A command run on the engine's thread: forwards the call, returns its result. */
function engineCommand(name) {
  return defineCommand(name, (args, ctx) => new Promise((resolve, reject) => {
    const call = nextCall++;
    const onAbort = () => parentPort.postMessage({ hostAbort: call });
    calls.set(call, {
      resolve: (result) => { ctx.signal?.removeEventListener('abort', onAbort); resolve(result); },
      reject: (error) => { ctx.signal?.removeEventListener('abort', onAbort); reject(error); },
    });
    ctx.signal?.addEventListener('abort', onAbort, { once: true });
    parentPort.postMessage({
      host: { call, name, args, cwd: ctx.cwd, stdin: ctx.stdin, env: Object.fromEntries(ctx.env), exportedEnv: ctx.exportedEnv },
    });
  }));
}

const engineCommands = (workerData?.hostNames ?? []).map(engineCommand);
const shells = new Map();

/** One interpreter per confinement, kept for the scripts that follow (as on the engine's thread before). */
function interpreter(writable) {
  const key = writableKey(writable);
  let bash = shells.get(key);
  if (!bash) {
    bash = createShell(writable, [...LOCAL_COMMANDS, ...engineCommands]);
    shells.set(key, bash);
  }
  return bash;
}

async function run({ id, script, options, writable }) {
  const abort = new AbortController();
  runs.set(id, abort);
  try {
    const result = await interpreter(writable).exec(script, { ...options, signal: abort.signal });
    const { stdout, stderr, exitCode, env } = result;
    parentPort.postMessage({ done: { id, result: { stdout, stderr, exitCode, env }, heapMB: heapMB() } });
  } catch (error) {
    parentPort.postMessage({ failed: { id, message: error?.message ?? String(error), heapMB: heapMB() } });
  } finally {
    runs.delete(id);
  }
}

parentPort.on('message', (message) => {
  if (message?.run) void run(message.run);
  else if (message?.abort !== undefined) runs.get(message.abort)?.abort();
  else if (message?.hostResult) {
    calls.get(message.hostResult.call)?.resolve(message.hostResult.result);
    calls.delete(message.hostResult.call);
  } else if (message?.hostError) {
    calls.get(message.hostError.call)?.reject(new Error(message.hostError.message));
    calls.delete(message.hostError.call);
  }
});

// Loaded: how long a cold start takes, and what one interpreter costs (shell-pool.mjs logs it).
parentPort.postMessage({ ready: { heapMB: heapMB() } });
