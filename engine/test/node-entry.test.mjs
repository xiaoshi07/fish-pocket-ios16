// The on-disk `node` (runtime/node-entry.mjs): programs that search PATH for
// node before spawning it find /usr/bin/node, and spawning it runs Node.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { placeNodeEntry } from '../runtime/node-entry.mjs';
import { planDirect } from '../runtime/direct.mjs';
import { installChildProcess } from '../runtime/child-process.mjs';

installChildProcess();
const cp = await import('node:child_process');

test('the placeholder is written executable, and rewritten when changed', () => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-ios-node-entry-'));
  const file = placeNodeEntry(root);
  assert.equal(file, path.join(root, 'usr/bin/node'));
  assert.ok(fs.statSync(file).mode & 0o100);
  const content = fs.readFileSync(file, 'utf8');
  fs.writeFileSync(file, 'broken');
  fs.chmodSync(file, 0o644);
  placeNodeEntry(root);
  assert.equal(fs.readFileSync(file, 'utf8'), content);
  assert.ok(fs.statSync(file).mode & 0o100);
});

test('spawning the placeholder runs a Node program', async () => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-ios-node-entry-'));
  const node = placeNodeEntry(root);
  assert.ok(planDirect([node, '-e', '1'], { cwd: root, env: {} }));
  const out = await new Promise((resolve, reject) => {
    cp.execFile(node, ['-e', 'console.log(6 * 7)'], { cwd: root }, (error, stdout) => (error ? reject(error) : resolve(stdout)));
  });
  assert.equal(out.trim(), '42');
});

test('node options reach the worker, not just the argv parser', async () => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-ios-node-entry-'));
  const out = await new Promise((resolve, reject) => {
    cp.execFile(process.execPath, ['--experimental-vm-modules', '-e', 'console.log(typeof require("node:vm").SourceTextModule)'], { cwd: root }, (error, stdout) => (error ? reject(error) : resolve(stdout)));
  });
  assert.equal(out.trim(), 'function');
});

// The cap is not handed to V8: the thread that starts the child watches its heap, and
// test/heap-cap.test.mjs has the children that pass it. So whatever cap a child was
// given, the limit it reads of itself is V8's default.
test("a heap cap is not the child's own limit, which stays V8's default", async () => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-ios-node-entry-'));
  const limit = (flags) => new Promise((resolve, reject) => {
    cp.execFile(process.execPath, [...flags, '-e', 'console.log(require("node:v8").getHeapStatistics().heap_size_limit)'], { cwd: root }, (error, stdout) => (error ? reject(error) : resolve(Number(stdout.trim()))));
  });
  const plain = await limit([]);
  assert.ok(Number.isSafeInteger(plain) && plain > 0, String(plain));
  assert.equal(await limit(['--max-old-space-size=64']), plain);
  assert.equal(await limit(['--max-old-space-size', '64']), plain);
  assert.equal(await limit([`--max-old-space-size=${Math.ceil(plain / 2 ** 20) * 4}`]), plain);
});
