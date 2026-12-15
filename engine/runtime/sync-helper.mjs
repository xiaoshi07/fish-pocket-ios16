// Runs the commands behind the emulated spawnSync (child-process.mjs) for one
// thread. That thread blocks in Atomics.wait while the command runs here
// through the asynchronous emulation, then reads the result from its port.
import os from 'node:os';
import { parentPort } from 'node:worker_threads';
import { spawn } from './child-process.mjs';

/** The most Node's spawnSync takes from a child's pipe in one read (libuv's buffer for it). */
const READ = 65536;

parentPort.on('message', ({ request, port, flag }) => {
  const finish = (result) => {
    port.postMessage(result);
    port.close();
    Atomics.store(flag, 0, 1);
    Atomics.notify(flag, 0);
  };
  const { file, args, options, input, timeout, killSignal, maxBuffer, name, kept } = request;
  const streams = ['stdout', 'stderr'];
  const chunks = { stdout: [], stderr: [] };
  // Why Node itself ends the command: the error libuv gives for it, under the name Node gives the command.
  const ended = (code) => ({ message: `spawnSync ${name} ${code}`, errno: -os.constants.errno[code], code, syscall: `spawnSync ${name}`, path: name });
  let error;
  let timer;
  let child;
  try {
    // What nobody gets is not collected.
    child = spawn(file, args, { ...options, stdio: ['pipe', ...kept.map((kind) => (kind === 'dropped' ? 'ignore' : 'pipe'))] });
  } catch (cause) {
    finish({ error: { message: cause.message, code: cause.code }, status: null, signal: null, stdout: Buffer.alloc(0), stderr: Buffer.alloc(0) });
    return;
  }
  // As Node's spawnSync counts (SyncProcessRunner): what the caller reads of
  // stdout and stderr, the two together, and only that. The read that passes
  // maxBuffer is kept and is the last: the command is killed, and nothing more
  // is read of either. A chunk here can be larger than a read of a pipe, one
  // write of a child's being one chunk: of such a chunk as much is kept as the
  // reads up to the one that passes the limit would hold.
  let read = 0;
  streams.forEach((stream, i) => {
    child[stream]?.on('data', (chunk) => {
      if (kept[i] === 'read' && maxBuffer > 0) {
        const room = maxBuffer - read;
        read += chunk.length;
        if (read > maxBuffer) {
          chunks[stream].push(Buffer.from(chunk.subarray(0, Math.ceil((room + 1) / READ) * READ)));
          error ??= ended('ENOBUFS');
          streams.forEach((other, j) => { if (kept[j] === 'read') child[other].destroy(); });
          child.kill(killSignal);
          return;
        }
      }
      chunks[stream].push(Buffer.from(chunk));
    });
  });
  if (timeout > 0) {
    timer = setTimeout(() => {
      error ??= ended('ETIMEDOUT');
      child.kill(killSignal);
    }, timeout);
  }
  child.on('error', (cause) => { error ??= { message: cause.message, code: cause.code, errno: cause.errno, syscall: cause.syscall, path: cause.path }; });
  child.on('close', (code, signal) => {
    clearTimeout(timer);
    finish({
      error,
      status: code === -2 ? null : code,
      signal,
      pid: child.pid,
      stdout: Buffer.concat(chunks.stdout),
      stderr: Buffer.concat(chunks.stderr),
    });
  });
  child.stdin.on('error', () => {});
  child.stdin.end(input ?? undefined);
});
