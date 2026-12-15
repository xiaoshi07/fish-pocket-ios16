import assert from 'node:assert/strict';
import fs from 'node:fs';
import { createRequire } from 'node:module';
import os from 'node:os';
import path from 'node:path';
import test from 'node:test';
import zlib from 'node:zlib';
import {
  encodeSegment, findMisplacedSessions, narrowCredentials, projectKey, quarantineSessions,
} from '../runtime/self-repair.mjs';

const require = createRequire(import.meta.url);
const temp = () => fs.mkdtempSync(path.join(os.tmpdir(), 'self-repair-'));

test('a .credentials.yaml readable beyond its owner is narrowed to 600, and only then', () => {
  const home = temp();
  assert.equal(narrowCredentials(home), undefined);
  const file = path.join(home, '.credentials.yaml');
  fs.writeFileSync(file, 'a: 1\n', { mode: 0o600 });
  assert.equal(narrowCredentials(home), undefined);
  fs.chmodSync(file, 0o644);
  assert.equal(narrowCredentials(home), 0o644);
  assert.equal(fs.statSync(file).mode & 0o777, 0o600);
  assert.equal(fs.readFileSync(file, 'utf8'), 'a: 1\n');
});

// The way DSH writes a log: the header line alone in the first Zstandard frame, events after.
const header = (id, cwd) => ({ type: 'session', version: 4, id, createdAt: 1, isSeeded: false, delegationDepth: 0, ...(cwd ? { cwd } : {}) });
function writeLog(dir, name, head, { zstd = name.endsWith('.zstd') } = {}) {
  fs.mkdirSync(dir, { recursive: true });
  const line = `${JSON.stringify(head)}\n`;
  const events = `${JSON.stringify({ type: 'message', text: 'x'.repeat(20000) })}\n`;
  const data = zstd
    ? Buffer.concat([zlib.zstdCompressSync(Buffer.from(line)), zlib.zstdCompressSync(Buffer.from(events))])
    : Buffer.from(line + events);
  fs.writeFileSync(path.join(dir, name), data);
}

test('session folders whose log names another folder are found; only those the user agreed to are moved, whole', () => {
  const home = temp();
  const sessions = path.join(home, 'sessions');
  const cwd = '/home/dsh/Documents/deepseek-harness/default-workspace';
  const project = path.join(sessions, projectKey(cwd));
  assert.equal(path.basename(project), '--home-dsh-Documents-deepseek-harness-default-workspace--');

  writeLog(path.join(project, 'session-a'), 'session.v4.jsonl.zstd', header('session-a', cwd));
  // Renamed by hand: the folder says b, the log says c.
  writeLog(path.join(project, 'session-b'), 'session.v4.jsonl.zstd', header('session-c', cwd));
  fs.writeFileSync(path.join(project, 'session-b', 'session.lock'), '');
  // Copied into another project's folder.
  writeLog(path.join(sessions, '--elsewhere--', 'session-a'), 'session.v4.jsonl.zstd', header('session-a', cwd));
  // No cwd goes in _no-cwd; plain logs are read too.
  writeLog(path.join(sessions, '_no-cwd', 'session-d'), 'session.v4.jsonl', header('session-d'));
  writeLog(path.join(sessions, '_no-cwd', 'session-e'), 'session.v4.jsonl', header('session-f'));
  // DSH reads the highest generation; an older one that matches does not save it.
  writeLog(path.join(project, 'session-g'), 'session.jsonl.zstd', header('session-g', cwd));
  writeLog(path.join(project, 'session-g'), 'session.v4.jsonl.zstd', header('session-h', cwd));
  // Logs DSH cannot read are its own to skip, not ours to move.
  fs.mkdirSync(path.join(project, 'session-garbled'));
  fs.writeFileSync(path.join(project, 'session-garbled', 'session.v4.jsonl.zstd'), 'not zstd');
  writeLog(path.join(project, 'session-other'), 'session.v4.jsonl.zstd', { type: 'nonsense' });
  fs.mkdirSync(path.join(project, 'session-empty'));

  const found = findMisplacedSessions(home);
  assert.deepEqual(found.map((dir) => path.relative(sessions, dir)).sort(), [
    path.join('--elsewhere--', 'session-a'),
    path.join(path.basename(project), 'session-b'),
    path.join(path.basename(project), 'session-g'),
    path.join('_no-cwd', 'session-e'),
  ].sort());
  // Finding moves nothing.
  for (const dir of found) assert.ok(fs.existsSync(dir));

  // The user agreed to all but one; another was put right since; a request cannot reach outside.
  const agreed = found.filter((dir) => !dir.endsWith(path.join('_no-cwd', 'session-e')));
  fs.renameSync(path.join(project, 'session-g'), path.join(project, 'session-h'));
  const quarantine = path.join(home, 'quarantine');
  const { moved, folder } = quarantineSessions(home, quarantine, [
    ...agreed, path.join(project, 'session-a'), path.join(sessions, '..', 'outside'), sessions, project,
  ], new Date('2026-12-09T12:00:00.123Z'));
  assert.equal(folder, path.join(quarantine, '2026-12-09T12-00-00'));
  assert.deepEqual(moved.map(({ from }) => path.relative(sessions, from)).sort(), [
    path.join('--elsewhere--', 'session-a'),
    path.join(path.basename(project), 'session-b'),
  ].sort());
  for (const { from, to } of moved) {
    assert.equal(to, path.join(folder, path.relative(sessions, from)));
    assert.ok(!fs.existsSync(from));
  }
  assert.ok(fs.existsSync(path.join(folder, path.basename(project), 'session-b', 'session.lock')));
  for (const kept of ['session-a', 'session-h', 'session-garbled', 'session-other', 'session-empty']) assert.ok(fs.existsSync(path.join(project, kept)));
  assert.ok(fs.existsSync(path.join(sessions, '_no-cwd', 'session-e')));
  assert.deepEqual(findMisplacedSessions(home).map((dir) => path.relative(sessions, dir)), [path.join('_no-cwd', 'session-e')]);
});

test('no sessions folder yet is nothing to find', () => {
  assert.deepEqual(findMisplacedSessions(temp()), []);
});

// DSH does not export how it names a session's folder; self-repair.mjs copies it. Run DSH's
// own functions from its bundle and check the copies give the same names.
test('folder names are the ones dsh-session-persistence-jsonl gives', () => {
  const source = fs.readFileSync(require.resolve('@deepseek-ai/dsh-session-persistence-jsonl'), 'utf8');
  const dsh = (name) => {
    const match = new RegExp(`\\nfunction ${name}\\(\\w+\\) \\{\\n[^]*?\\n\\}\\n`).exec(source);
    assert.ok(match, `${name} is no longer in dsh-session-persistence-jsonl`);
    return new Function(`${match[0]}; return ${name};`)();
  };
  for (const [name, ours] of [['encodeSegment', encodeSegment], ['projectKey', projectKey]]) {
    const theirs = dsh(name);
    for (const sample of ['session-4bf1fe0f-5119-4e3c-8c8a-f5eac27b9eac', '/home/dsh/.dsh/bot/workspace', '/', '.', '..', 'a~b', '会话 1', 'C:\\x//y::z', '-x', '\ud800', 'x'.repeat(400)]) {
      assert.equal(ours(sample), theirs(sample), `${name}(${JSON.stringify(sample)})`);
    }
    assert.throws(() => theirs(''));
    assert.throws(() => ours(''));
  }
  // And where it looks for a log in a session folder: the same names LOG_NAME reads.
  const { sessionFormatLogFilename } = require('@deepseek-ai/dsh-session-format');
  assert.equal(sessionFormatLogFilename(0), 'session.jsonl');
  assert.equal(sessionFormatLogFilename(4), 'session.v4.jsonl');
  assert.match(source, /function sessionDir\(root, cwd, id\) \{\n\treturn join\(projectDir\(root, cwd\), encodeSegment\(id\)\);/);
  assert.match(source, /if \(cwd === void 0\) return join\(root, "_no-cwd"\);/);
});
