import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import test from 'node:test';
import { Worker } from 'node:worker_threads';
import { withFileLock } from '@deepseek-ai/dsh-atomic-write';
import { removeOwnLocks } from '../runtime/own-locks.mjs';

const home = () => fs.mkdtempSync(path.join(os.tmpdir(), 'own-locks-'));
const put = (root, rel, text) => {
  const file = path.join(root, rel);
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, text);
  return file;
};

test('an engine cut off while holding a DSH lock keeps the next one out, until its lock is removed', async () => {
  const root = home();
  const credentials = put(root, '.credentials.yaml', 'a: 1\n');
  // The engine is a worker in this process, as on iOS: its lock records this process.
  const engine = new Worker(`
    const { parentPort, workerData } = require('node:worker_threads');
    import(workerData.module).then(({ withFileLock }) =>
      withFileLock(workerData.file, () => { parentPort.postMessage('held'); return new Promise(() => {}); }));
  `, { eval: true, workerData: { module: import.meta.resolve('@deepseek-ai/dsh-atomic-write'), file: credentials } });
  await new Promise((resolve, reject) => { engine.once('message', resolve); engine.once('error', reject); });
  await engine.terminate();
  assert.equal(fs.readFileSync(`${credentials}.lock`, 'utf8'), `${process.pid}\n`);

  await assert.rejects(withFileLock(credentials, async () => {}, { waitMs: 300 }), /timed out waiting for the writer lock/);
  assert.deepEqual(removeOwnLocks(root), [`${credentials}.lock`]);
  assert.equal(await withFileLock(credentials, async () => 'written', { waitMs: 300 }), 'written');
});

test('only locks withFileLock wrote for this process go, where DSH keeps them', () => {
  const root = home();
  const mine = `${process.pid}\n`;
  const gone = [
    put(root, '.credentials.yaml.lock', mine),
    put(root, 'llm-deepseek/files-v3.json.lock', mine),
    put(root, 'profiles/web/package.json.lock', mine),
    put(root, 'profiles/web/.plugin-market/repositories/0123456789abcdef01234567.lock', mine),
  ];
  const kept = [
    // Another process's: DSH takes it over once that process has exited.
    put(root, 'profiles/web/dsh-profile.json.lock', `${process.pid + 1}\n`),
    // DS Bot's own lock, which handles a holder with its own pid itself.
    put(root, 'bot/state.lock', JSON.stringify({ pid: process.pid, host: os.hostname(), token: 't' })),
    put(root, 'sessions/--ws--/session-1/session.lock', ''),
    put(root, 'profiles/web/node_modules/pkg/x.lock', mine),
    put(root, 'bot/workspace/app/yarn.lock', mine),
    put(root, 'a/b/c/d/e/deep.lock', mine),
    put(root, 'profiles/web/package.json', mine),
  ];
  assert.deepEqual(removeOwnLocks(root).sort(), gone.sort());
  for (const file of gone) assert.equal(fs.existsSync(file), false, file);
  for (const file of kept) assert.equal(fs.existsSync(file), true, file);
  assert.deepEqual(removeOwnLocks(root), []);
  assert.deepEqual(removeOwnLocks(path.join(root, 'missing')), []);
});
