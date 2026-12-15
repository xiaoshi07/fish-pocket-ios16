// A Node child that signals its own pid (the app's) signals only itself, as on Unix (self-signal.cjs).
// Were it to reach the app, the SIGKILL cases here would kill the test process.
import test from 'node:test';
import assert from 'node:assert/strict';
import net from 'node:net';
import { promisify } from 'node:util';
import { installChildProcess } from '../runtime/child-process.mjs';
import { startNodeWorker } from '../runtime/node-worker.mjs';

installChildProcess();
const cp = await import('node:child_process');

/** Spawn `node -e code` through the emulation; resolves with its output and how it ended. */
function run(code) {
  return new Promise((resolve) => {
    const child = cp.spawn('node', ['-e', code]);
    let stdout = '';
    child.stdout.on('data', (chunk) => { stdout += chunk; });
    child.on('exit', (exitCode, signal) => resolve({ stdout, exitCode, signal }));
  });
}

test("a child's watchdog worker that SIGKILLs its pid ends the child, which frees its port", async () => {
  // billion-context's proxy: listening, with an event-loop watchdog started from a string.
  const { stdout, exitCode, signal } = await run(`
    const { Worker } = require('node:worker_threads');
    const server = require('node:net').createServer().listen(0, '127.0.0.1', () => {
      console.log(server.address().port);
      new Worker("process.kill(process.pid, 'SIGKILL')", { eval: true });
    });
  `);
  assert.deepEqual({ exitCode, signal }, { exitCode: null, signal: 'SIGKILL' });
  const port = Number(stdout.trim());
  const again = net.createServer();
  await new Promise((resolve, reject) => { again.once('error', reject); again.listen(port, '127.0.0.1', resolve); });
  await promisify(again.close.bind(again))();
});

test('a signal the child listens for reaches its listener; one ignored by default does nothing', async () => {
  const { stdout, exitCode, signal } = await run(`
    process.once('SIGTERM', () => console.log('caught'));
    process.kill(process.pid, 'SIGTERM');
    process.kill(process.pid, 'SIGWINCH');
    console.log('alive', process.kill(process.pid, 0));
  `);
  assert.deepEqual({ stdout, exitCode, signal }, { stdout: 'caught\nalive true\n', exitCode: 0, signal: null });
});

test('a child ended by its own signal exits with 128 plus its number, as a shell reports it', async () => {
  const child = startNodeWorker({ code: "process.kill(process.pid, 'SIGTERM'); setTimeout(() => {}, 10000)", cwd: process.cwd() });
  assert.equal(await child.exited, 143);
  assert.equal(child.signal, 'SIGTERM');
});

test("the engine's own threads are left alone: their process is the app's", async () => {
  const kill = process.kill;
  await import('../runtime/self-signal.cjs');
  assert.equal(process.kill, kill);
});
