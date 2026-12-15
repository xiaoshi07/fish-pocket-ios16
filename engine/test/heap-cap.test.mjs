// A child given `--max-old-space-size`, and what becomes of it and of the process around it when it
// grows past that. Given to V8 as the child's own limit, a cap ended the whole process with the child
// whenever one allocation did not fit under it, so each case runs in a process of its own
// (heap-cap/case.mjs), started here with Node's real spawn: the case is that this process lives, and
// says how the child ended.
import test from 'node:test';
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import v8 from 'node:v8';

const CASE = fileURLToPath(new URL('./heap-cap/case.mjs', import.meta.url));
/** What a child that passed its cap leaves on stderr: Node's words for a Worker that reached its limit. */
const OUT_OF_MEMORY = /^Error \[ERR_WORKER_OUT_OF_MEMORY\]: Worker terminated due to reaching memory limit: JS heap out of memory$/m;
const CAP = 64;
/** A cap this thread's own limit is already under. */
const ABOVE = Math.ceil(v8.getHeapStatistics().heap_size_limit / 2 ** 20) * 4;

/** Run one case: how its process ended, and what it said of the child. */
function run(how, ...argv) {
  return new Promise((resolve) => {
    const child = spawn(process.execPath, [CASE, how, JSON.stringify(argv)], { stdio: ['ignore', 'pipe', 'pipe'] });
    const read = { stdout: '', stderr: '' };
    for (const name of ['stdout', 'stderr']) child[name].on('data', (chunk) => { read[name] += chunk; });
    child.on('close', (code, signal) => {
      let said;
      try { said = JSON.parse(read.stdout.trim().split('\n').at(-1)); } catch { said = { unsaid: /^.*FATAL ERROR.*$/m.exec(read.stderr)?.[0] ?? read.stderr.slice(-300) }; }
      resolve({ process: signal ?? code, ...said });
    });
  });
}
const ended = ({ process, code, signal }) => ({ process, code, signal });
const alone = { process: 0, code: 1, signal: null };

// Each of these grows in a way that asks V8 for more at once than Node gives a Worker beyond its limit:
// the table of a Map or Set as it doubles, an array doubled, one array half again as large as the cap.
const runaways = {
  'a Map that grows': 'const m = new Map(); for (let i = 0; ; i++) m.set("key" + i, { i })',
  'a Set that grows': 'const s = new Set(); for (let i = 0; ; i++) s.add(i + 0.5)',
  'an array doubled again and again': 'let a = [1.5]; for (;;) a = [...a, ...a]',
  'one array half again as large as the cap, kept': `const a = new Array(${CAP * 2 ** 20 / 8 * 1.5}).fill(1.5); setInterval(() => { for (let i = 0; i < a.length; i += 4096) a[i]++; }, 1);`,
};
for (const [name, code] of Object.entries(runaways)) {
  test(`a child that passes its heap cap ends alone: ${name}`, async () => {
    const result = await run('spawn', `--max-old-space-size=${CAP}`, '-e', code);
    assert.deepEqual(ended(result), alone, JSON.stringify(result).slice(0, 400));
    assert.match(result.stderr, OUT_OF_MEMORY);
  });
}

test('a child that takes more than its cap at once and is done leaves the process alive', async () => {
  const result = await run('spawn', `--max-old-space-size=${CAP}`, '-e', `console.log(new Array(${CAP * 2 ** 20 / 8 * 1.5}).fill(1.5).length)`);
  assert.equal(result.process, 0, JSON.stringify(result).slice(0, 400));
  // Done before its heap was looked at, or ended for it.
  assert.ok(result.code === 0 ? result.stdout === `${CAP * 2 ** 20 / 8 * 1.5}\n` : OUT_OF_MEMORY.test(result.stderr), JSON.stringify(result).slice(0, 400));
});

test('a child run synchronously that passes its heap cap ends alone', async () => {
  const result = await run('spawnSync', `--max-old-space-size=${CAP}`, '-e', runaways['a Map that grows']);
  assert.deepEqual(ended(result), alone, JSON.stringify(result).slice(0, 400));
  assert.match(result.stderr, OUT_OF_MEMORY);
});

test('a forked child that passes the heap cap in its execArgv ends alone', async () => {
  const result = await run('fork', `--max-old-space-size=${CAP}`, '-e', runaways['a Map that grows']);
  assert.deepEqual(ended(result), alone, JSON.stringify(result).slice(0, 400));
  assert.match(result.stderr, OUT_OF_MEMORY);
});

// 8 MB kept, and busy for 600 ms: looked at as it runs, and left to finish.
const busy = 'const a = new Array(1e6).fill(1.5); const until = Date.now() + 600; let n = 0; while (Date.now() < until) n += a[n % a.length]; console.log("done");';

test('a child that stays under its cap runs to its end, looked at while it runs', async () => {
  const result = await run('spawn', `--max-old-space-size=${CAP}`, '-e', busy);
  assert.deepEqual({ ...ended(result), stdout: result.stdout, stderr: result.stderr }, { process: 0, code: 0, signal: null, stdout: 'done\n', stderr: '' });
  assert.ok(result.looks >= 2, `${result.looks} looks`);
});

test('a cap this thread\'s own limit is already under is not watched', async () => {
  for (const flags of [[`--max-old-space-size=${ABOVE}`], []]) {
    const result = await run('spawn', ...flags, '-e', busy);
    assert.deepEqual({ ...ended(result), stdout: result.stdout, looks: result.looks }, { process: 0, code: 0, signal: null, stdout: 'done\n', looks: 0 }, flags.join(' '));
  }
});

// A look interrupts the child, so one is taken for each 100 ms it has run (LOOK_AFTER_MS in node-worker.mjs),
// and none for the time it waits. Its start is running too: loading this runtime, and what that goes on
// loading after the child's own code has begun (just-bash's fetch); on a busy machine, several looks. So the
// child says how long it ran, and is looked at no more often than that pays for: one look more at most, for
// the 100 ms it may be crossing as it says so, as read here from another thread.
test('a capped child that waits is not interrupted', async () => {
  const result = await run('spawn', `--max-old-space-size=${CAP}`, '-e', 'setTimeout(() => console.log(performance.eventLoopUtilization().active), 1500)');
  assert.deepEqual(ended(result), { process: 0, code: 0, signal: null }, JSON.stringify(result).slice(0, 400));
  const ran = Number(result.stdout);
  assert.ok(ran > 0 && ran < 1500, `ran ${result.stdout}`);
  assert.ok(result.looks <= Math.floor(ran / 100) + 1, `${result.looks} looks for ${ran.toFixed(0)} ms run`);
});
