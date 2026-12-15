// Shell workers (runtime/shell-pool.mjs): scripts run off this thread, one per
// worker, and the commands that need the engine come back here.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { threadId } from 'node:worker_threads';
import { defineCommand } from 'just-bash';
import { ShellPool } from '../runtime/shell-pool.mjs';
import { currentActionCaller, withActionCaller } from '../runtime/action-command.mjs';

const tmp = fs.realpathSync(os.tmpdir());
const opts = (extra = {}) => ({ cwd: tmp, env: { PATH: '/bin:/usr/bin', HOME: tmp }, replaceEnv: true, ...extra });
// A bash loop: computes without yielding until it ends (about 0.3 s here, seconds on a phone).
const LOOP = 'i=0; while [ $i -lt 30000 ]; do i=$((i+1)); done; echo $i';

/** A pool whose engine commands are these, by name. */
const poolWith = (commands, options) => new ShellPool({ engineCommands: () => new Map(commands.map((c) => [c.name, c])), ...options });
/**
 * Until `done()` holds, for at most `limit` ms. A worker the pool ends leaves
 * the pool when it has exited, a few ms after the script it ran has settled,
 * and over 50 ms on a busy machine.
 */
const until = async (done, limit = 2000) => {
  for (const end = performance.now() + limit; !done() && performance.now() < end;) await new Promise((r) => setTimeout(r, 5));
};

test('a computing script holds neither this thread nor another script', async () => {
  const pool = new ShellPool();
  try {
    await pool.exec(undefined, 'true', opts());
    let gap = 0;
    let last = performance.now();
    const tick = setInterval(() => { const now = performance.now(); gap = Math.max(gap, now - last); last = now; }, 5);
    let heavyDone = 0;
    const heavy = pool.exec(undefined, LOOP, opts()).then((r) => { heavyDone = performance.now(); return r; });
    await new Promise((r) => setTimeout(r, 30));
    const light = await pool.exec(undefined, 'echo light', opts());
    const lightDone = performance.now();
    const result = await heavy;
    clearInterval(tick);
    assert.equal(light.stdout, 'light\n');
    assert.equal(result.stdout, '30000\n');
    assert.ok(lightDone < heavyDone, 'the second script finished while the first was still computing');
    assert.ok(gap < 100, `this thread's timers ran on time (longest gap ${Math.round(gap)} ms)`);
  } finally {
    await pool.close();
  }
});

test('stopping a computing script ends its worker; the next script gets a fresh one', async () => {
  const pool = new ShellPool({ abortGraceMs: 20 });
  try {
    await pool.exec(undefined, 'true', opts());
    const abort = new AbortController();
    setTimeout(() => abort.abort(), 50);
    const started = performance.now();
    const result = await pool.exec(undefined, `${LOOP}; ${LOOP}; ${LOOP}`, opts({ signal: abort.signal }));
    assert.deepEqual(result, { stdout: '', stderr: 'bash: execution aborted\n', exitCode: 124 });
    assert.ok(performance.now() - started < 250, 'stopped without waiting for the loops');
    await until(() => pool.workers.size === 0);
    assert.equal(pool.workers.size, 0, 'its worker was ended');
    assert.equal((await pool.exec(undefined, 'echo next', opts())).stdout, 'next\n');
  } finally {
    await pool.close();
  }
});

test('a script between commands stops on its own, as on the engine thread', async () => {
  const pool = new ShellPool();
  try {
    await pool.exec(undefined, 'true', opts());
    const abort = new AbortController();
    setTimeout(() => abort.abort(), 50);
    const result = await pool.exec(undefined, 'echo before; sleep 5; echo after', opts({ signal: abort.signal }));
    assert.equal(result.exitCode, 124);
    assert.match(result.stderr, /execution aborted/);
    assert.equal(pool.workers.size, 1, 'the worker is kept');
    const already = new AbortController();
    already.abort();
    assert.equal((await pool.exec(undefined, 'echo never', opts({ signal: already.signal }))).exitCode, 124);
  } finally {
    await pool.close();
  }
});

test('engine commands run on this thread, for the conversation that started the script', async () => {
  const probe = defineCommand('probe', async (args, ctx) => ({
    stdout: `${JSON.stringify({
      owner: currentActionCaller()?.name,
      thread: threadId,
      args,
      cwd: ctx.cwd,
      stdin: ctx.stdin,
      fromEnv: ctx.env.get('GREETING'),
      exported: ctx.exportedEnv?.EXPORTED,
    })}\n`,
    stderr: '',
    exitCode: 0,
  }));
  const pool = poolWith([probe]);
  try {
    const script = 'export EXPORTED=yes; cd /; echo piped | probe one "two words" | cat';
    const run = (name) => withActionCaller({ name }, () => pool.exec(undefined, script, opts({ env: { PATH: '/bin', GREETING: name } })));
    const [a, b] = await Promise.all([run('alice'), run('bob')]);
    for (const [result, name] of [[a, 'alice'], [b, 'bob']]) {
      assert.equal(result.exitCode, 0, result.stderr);
      assert.deepEqual(JSON.parse(result.stdout), {
        owner: name, thread: threadId, args: ['one', 'two words'], cwd: '/', stdin: 'piped\n', fromEnv: name, exported: 'yes',
      });
    }
  } finally {
    await pool.close();
  }
});

test('an engine command that fails reads as it did on the engine thread', async () => {
  const fail = defineCommand('fail', async () => { throw new Error('no conversation'); });
  const pool = poolWith([fail]);
  try {
    const result = await pool.exec(undefined, 'fail; echo $?', opts());
    assert.match(result.stdout + result.stderr, /no conversation/);
  } finally {
    await pool.close();
  }
});

test('engine commands write through the confined filesystem view', async () => {
  const write = defineCommand('write', async (args, ctx) => {
    await ctx.fs.writeFile(path.posix.resolve(ctx.cwd, args[0]), 'written');
    return { stdout: 'ok\n', stderr: '', exitCode: 0 };
  });
  const pool = poolWith([write]);
  const ws = fs.mkdtempSync(path.join(tmp, 'dsh-pool-ws-'));
  const outside = fs.mkdtempSync(path.join(tmp, 'dsh-pool-out-'));
  try {
    assert.equal((await pool.exec([ws], 'write inside.txt', opts({ cwd: ws }))).stdout, 'ok\n');
    assert.equal(fs.readFileSync(path.join(ws, 'inside.txt'), 'utf8'), 'written');
    const escape = await pool.exec([ws], `write ${outside}/x.txt`, opts({ cwd: ws }));
    assert.notEqual(escape.exitCode, 0);
    assert.match(escape.stderr, /EROFS/);
    assert.equal(fs.existsSync(path.join(outside, 'x.txt')), false);
  } finally {
    await pool.close();
    fs.rmSync(ws, { recursive: true, force: true });
    fs.rmSync(outside, { recursive: true, force: true });
  }
});

test('stopping a script stops the engine command it is waiting on', async () => {
  let sawAbort = false;
  let started;
  const running = new Promise((resolve) => { started = resolve; });
  const hold = defineCommand('hold', (args, ctx) => new Promise((resolve) => {
    ctx.signal.addEventListener('abort', () => { sawAbort = true; resolve({ stdout: '', stderr: '', exitCode: 130 }); }, { once: true });
    started();
  }));
  const pool = poolWith([hold]);
  try {
    const abort = new AbortController();
    const pending = pool.exec(undefined, 'hold; echo after', opts({ signal: abort.signal }));
    await running;
    abort.abort();
    const result = await pending;
    assert.equal(result.exitCode, 124);
    assert.equal(sawAbort, true);
  } finally {
    await pool.close();
  }
});

test('scripts beyond the limit wait for a free worker', async () => {
  const pool = new ShellPool({ max: 2 });
  try {
    const results = await Promise.all([1, 2, 3, 4, 5].map((n) => pool.exec(undefined, `sleep 0.05; echo ${n}`, opts())));
    assert.deepEqual(results.map((r) => r.stdout), ['1\n', '2\n', '3\n', '4\n', '5\n']);
    assert.ok(pool.workers.size <= 2);
    // One waiting for a worker is stopped without one.
    const blockers = [pool.exec(undefined, 'sleep 0.2', opts()), pool.exec(undefined, 'sleep 0.2', opts())];
    const abort = new AbortController();
    const queued = pool.exec(undefined, 'echo never', opts({ signal: abort.signal }));
    abort.abort();
    assert.equal((await queued).exitCode, 124);
    await Promise.all(blockers);
  } finally {
    await pool.close();
  }
});

test('a worker that dies takes only its own script with it', async () => {
  const pool = new ShellPool();
  try {
    const dying = pool.exec(undefined, 'sleep 5', opts());
    await new Promise((r) => setTimeout(r, 50));
    const [worker] = pool.workers;
    await worker.terminate();
    const result = await dying;
    assert.equal(result.exitCode, 127);
    assert.match(result.stderr, /shell worker stopped/);
    assert.equal((await pool.exec(undefined, 'echo still', opts())).stdout, 'still\n');
  } finally {
    await pool.close();
  }
});

test('one idle worker is kept; the others go after a while', async () => {
  const pool = new ShellPool({ idleMs: 30 });
  try {
    const runs = [1, 2, 3].map(() => pool.exec(undefined, 'sleep 0.05', opts()));
    // Counted now: on a busy machine one finishes more than idleMs before another and has already gone.
    assert.equal(pool.workers.size, 3, 'a worker for each');
    await Promise.all(runs);
    await new Promise((r) => setTimeout(r, 200));
    await until(() => pool.workers.size <= 1);
    assert.equal(pool.workers.size, 1);
    assert.equal(pool.idle.length, 1);
  } finally {
    await pool.close();
  }
});

test('a worker left with a large heap is ended, not kept; the next script gets a new one', async () => {
  const lines = [];
  // Any worker is over 1 MB: each script ends its worker.
  const pool = new ShellPool({ retireHeapMB: 1, log: (line) => lines.push(line) });
  try {
    assert.equal((await pool.exec(undefined, 'echo one', opts())).stdout, 'one\n');
    await until(() => pool.workers.size === 0);
    assert.equal(pool.workers.size, 0);
    assert.match(lines.at(-1), /^worker 1 ended \(heap \d+ MB; 0 left, rss \d+ MB\)$/);
    // Waiting scripts still run, each on a new worker.
    const two = new ShellPool({ max: 1, retireHeapMB: 1 });
    try {
      const results = await Promise.all([1, 2, 3].map((n) => two.exec(undefined, `echo ${n}`, opts())));
      assert.deepEqual(results.map((r) => r.stdout), ['1\n', '2\n', '3\n']);
    } finally {
      await two.close();
    }
  } finally {
    await pool.close();
  }
  // Under the limit the worker stays.
  const kept = new ShellPool();
  try {
    await kept.exec(undefined, 'echo one', opts());
    assert.equal(kept.idle.length, 1);
  } finally {
    await kept.close();
  }
});

test('the default engine commands are this world\'s: node runs from a script', async () => {
  const pool = new ShellPool();
  try {
    const result = await pool.exec(undefined, 'node -e "console.log(6*7)" | cat', opts());
    assert.equal(result.stdout, '42\n', result.stderr);
  } finally {
    await pool.close();
  }
});

test('the log says when a worker starts and ends and what ran long, never the script itself', async () => {
  const lines = [];
  const pool = new ShellPool({ log: (line) => lines.push(line), slowMs: 200, abortGraceMs: 20 });
  try {
    // The first script also waits for the worker to start, over slowMs on a busy machine.
    await pool.exec(undefined, 'true', opts());
    await pool.exec(undefined, 'echo secret-token-1 >/dev/null', opts());
    await pool.exec(undefined, `${LOOP} >/dev/null; echo secret-token-2`, opts());
    const abort = new AbortController();
    setTimeout(() => abort.abort(), 30);
    await pool.exec(undefined, `${LOOP}; ${LOOP}`, opts({ signal: abort.signal }));
    await until(() => pool.workers.size === 0);
    assert.match(lines[0], /^worker 1 ready in \d+ ms, heap \d+ MB \(1 workers, rss \d+ MB\)$/);
    assert.ok(lines.some((l) => /^#2 i \d+ ms, exit 0 \(waited 0 ms, worker 1, heap \d+ MB\)$/.test(l)), lines.join('\n'));
    assert.ok(!lines.some((l) => l.startsWith('#1 ')), 'a quick script is not logged');
    assert.ok(lines.some((l) => /^#3 i still running 20 ms after stop: ending worker 1$/.test(l)), lines.join('\n'));
    assert.ok(lines.some((l) => /^worker 1 ended \(stopped mid-command; 0 left, rss \d+ MB\)$/.test(l)), lines.join('\n'));
    assert.ok(!lines.some((l) => l.includes('secret')), 'no script text');
  } finally {
    await pool.close();
  }
});
