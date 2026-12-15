// Exercise the iOS subprocess provider through a real cordis context, the way
// bash-local and the terminal controller call it.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { Writable } from 'node:stream';
import { Context } from '@deepseek-ai/cordis';
import IosSubprocessRuntime from '../plugins/subprocess-ios/index.mjs';
import { useShellWorkers } from '../runtime/shell-pool.mjs';
import { buildGlobCommand, buildGrepCommand } from '@deepseek-ai/dsh-tool-fs-search';

// As in the app (boot.mjs): scripts run in shell workers, not on this thread.
useShellWorkers({ log: () => {} });

async function runtime() {
  const ctx = new Context();
  ctx.plugin(IosSubprocessRuntime);
  await ctx.inject(['subprocess'], () => {});
  await new Promise((r) => setTimeout(r, 10));
  return ctx.get('subprocess');
}

const collect = { maxBytes: 1 << 20 };
const spec = (argv, cwd, extra = {}) => ({ argv, cwd, graceMs: 100, stdio: { stdin: 'ignore', stdout: collect, stderr: collect }, env: { PATH: '/bin', HOME: cwd }, ...extra });

test('bash -c runs on the real filesystem with cwd', async () => {
  const sp = await runtime();
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-ios-'));
  fs.writeFileSync(path.join(dir, 'a.txt'), 'hello\nworld\n');
  const h = sp.spawn(spec(['bash', '-c', 'grep -n world a.txt && echo made > b.txt && pwd'], dir));
  const outcome = await h.done;
  assert.equal(outcome.exitCode, 0);
  const out = h.collected.stdout.readFrom(0).text;
  assert.match(out, /2:world/);
  assert.equal(fs.readFileSync(path.join(dir, 'b.txt'), 'utf8'), 'made\n');
});

test('exit codes and stderr propagate', async () => {
  const sp = await runtime();
  const h = sp.spawn(spec(['bash', '-c', 'echo oops >&2; exit 3'], os.tmpdir()));
  assert.equal((await h.done).exitCode, 3);
  assert.match(h.collected.stderr.readFrom(0).text, /oops/);
});

test('node runs in a worker thread', async () => {
  const sp = await runtime();
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-ios-'));
  fs.writeFileSync(path.join(dir, 's.mjs'), 'console.log("args", process.argv.slice(2).join(","))');
  const h = sp.spawn(spec(['bash', '-c', 'node s.mjs x y && node -e "console.log(6*7)"'], dir));
  assert.equal((await h.done).exitCode, 0);
  const out = h.collected.stdout.readFrom(0).text;
  assert.match(out, /args x,y/);
  assert.match(out, /42/);
});

test('node started by a script runs its preloads, and says when one is missing', async () => {
  const sp = await runtime();
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-ios-'));
  fs.writeFileSync(path.join(dir, 'pre.cjs'), 'globalThis.pre = "required";');
  fs.writeFileSync(path.join(dir, 'pre.mjs'), 'globalThis.pre += ", imported";');
  fs.writeFileSync(path.join(dir, 'main.js'), 'console.log("main sees", globalThis.pre);');
  const h = sp.spawn(spec(['bash', '-c', 'node --import ./pre.mjs -r ./pre.cjs main.js; node -r ./nope.cjs main.js; echo "exit $?"'], dir));
  assert.equal((await h.done).exitCode, 0);
  assert.equal(h.collected.stdout.readFrom(0).text, 'main sees required, imported\nexit 1\n');
  assert.match(h.collected.stderr.readFrom(0).text, /Cannot find module '\.\/nope\.cjs'/);
});

// A node child's thread is gone long before a slow reader of its output is done: the
// output waits on this side. A command is done when it is all in the collector, and a
// stream handed to the caller ends when the caller has read all of it.
test("a node command's output is all there: collected, and piped to a reader slower than the child", async () => {
  const sp = await runtime();
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-ios-'));
  fs.writeFileSync(path.join(dir, 'both.js'), 'for (let i = 0; i < 50; i++) { console.log("x".repeat(19990) + String(i).padStart(9)); console.error("e".repeat(19990) + String(i).padStart(9)); }');
  const large = { maxBytes: 8 << 20 };
  const collected = sp.spawn(spec(['node', 'both.js'], dir, { stdio: { stdin: 'ignore', stdout: large, stderr: large } }));
  assert.equal((await collected.done).exitCode, 0);
  for (const name of ['stdout', 'stderr']) {
    const { text } = collected.collected[name].readFrom(0);
    assert.deepEqual([text.length, text.slice(-10)], [1000000, '       49\n'], name);
  }
  const piped = sp.spawn(spec(['node', 'both.js'], dir, { stdio: { stdin: 'ignore', stdout: 'pipe', stderr: 'pipe' } }));
  const reads = ['stdout', 'stderr'].map((name) => new Promise((resolve) => {
    const read = { bytes: 0, end: '' };
    piped[name].pipe(new Writable({
      write(chunk, _encoding, callback) {
        read.bytes += chunk.length;
        read.end = (read.end + chunk).slice(-10);
        setTimeout(callback, 2);
      },
    })).on('finish', () => resolve(read));
  }));
  assert.equal((await piped.done).exitCode, 0);
  assert.deepEqual(await Promise.all(reads), [{ bytes: 1000000, end: '       49\n' }, { bytes: 1000000, end: '       49\n' }]);
});

test('terminate aborts a running script', async () => {
  const sp = await runtime();
  const h = sp.spawn(spec(['bash', '-c', 'sleep 30'], os.tmpdir()));
  setTimeout(() => h.terminate(), 50);
  const outcome = await h.done;
  assert.equal(outcome.exitCode, null);
});

test('terminal keeps cwd between lines', async () => {
  const sp = await runtime();
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-ios-'));
  fs.mkdirSync(path.join(dir, 'sub'));
  const t = await sp.spawnTerminal({ argv: ['/bin/bash'], cwd: dir, rows: 24, cols: 80, terminalType: 'xterm-256color', graceMs: 100, env: { PATH: '/bin' } });
  let text = '';
  t.output.on('data', (c) => { text += c; });
  await t.write('cd sub\r');
  await new Promise((r) => setTimeout(r, 100));
  await t.write('pwd\r');
  await new Promise((r) => setTimeout(r, 100));
  assert.match(text, /\/sub\r\n/);
  await t.terminate();
});

test('terminal edits its line: arrow keys, history, tab completion', async () => {
  const sp = await runtime();
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-ios-'));
  fs.writeFileSync(path.join(dir, 'notes.txt'), 'note\n');
  const t = await sp.spawnTerminal({ argv: ['/bin/bash'], cwd: dir, rows: 24, cols: 80, terminalType: 'xterm-256color', graceMs: 100, env: { PATH: '/bin' } });
  let text = '';
  t.output.on('data', (c) => { text += c; });
  const ran = () => new Promise((r) => setTimeout(r, 100));
  // Left, then a letter: inserted before the last one.
  await t.write('echo ac\x1b[Db\r');
  await ran();
  assert.equal(text.split('\r\nabc\r\n').length, 2, text);
  // Up brings the line back.
  await t.write('\x1b[A\r');
  await ran();
  assert.equal(text.split('\r\nabc\r\n').length, 3, text);
  await t.write('cat no\t\r');
  await ran();
  assert.match(text, /cat notes\.txt [^]*\r\nnote\r\n/);
  await t.terminate();
});

test('unknown executables are reported, not crashed on', async () => {
  const sp = await runtime();
  await assert.rejects(sp.resolveExecutable('gcc'), /command not found/);
  assert.equal(await sp.resolveExecutable('bash'), '/bin/bash');
});

test('sandbox-ios confinement fences writes to the granted roots', async () => {
  const { default: IosSandboxProvider } = await import('../plugins/sandbox-ios/index.mjs');
  const ctx = new Context();
  ctx.plugin(IosSubprocessRuntime);
  ctx.plugin(IosSandboxProvider);
  await new Promise((r) => setTimeout(r, 20));
  const sp = ctx.get('subprocess');
  const ws = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-ios-ws-')));
  const outside = fs.realpathSync(fs.mkdtempSync(path.join(os.homedir(), '.dsh-ios-out-')));
  try {
    const run = async (mode, script) => {
      const confined = await ctx.get('sandbox').confine(['bash', '-c', script], { mode, workspaceRoot: ws });
      const h = sp.spawn(spec(confined.argv, ws));
      return { outcome: await h.done, err: h.collected.stderr.readFrom(0).text, confined };
    };
    const inside = await run('workspace-write', 'echo ok > inside.txt');
    assert.equal(inside.outcome.exitCode, 0, inside.err);
    assert.equal(fs.readFileSync(path.join(ws, 'inside.txt'), 'utf8'), 'ok\n');
    const escape = await run('workspace-write', `echo no > ${outside}/x.txt`);
    assert.notEqual(escape.outcome.exitCode, 0);
    assert.match(escape.err, new RegExp(escape.confined.denialSignatures[0]));
    assert.equal(fs.existsSync(path.join(outside, 'x.txt')), false);
    const ro = await run('read-only', 'cat inside.txt && pwd && echo no > again.txt');
    assert.notEqual(ro.outcome.exitCode, 0);
    // Reads (and cwd) still work under confinement; only the write is denied.
    const roOut = sp.spawn(spec((await ctx.get('sandbox').confine(['bash', '-c', 'cat inside.txt; pwd'], { mode: 'read-only', workspaceRoot: ws })).argv, ws));
    await roOut.done;
    assert.equal(roOut.collected.stdout.readFrom(0).text, `ok\n${ws}\n`);
    assert.equal(fs.existsSync(path.join(ws, 'again.txt')), false);
  } finally {
    fs.rmSync(outside, { recursive: true, force: true });
  }
});

test('pwd and $PWD are absolute', async () => {
  const sp = await runtime();
  const dir = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-ios-')));
  const h = sp.spawn(spec(['bash', '-c', 'pwd; echo "$PWD"'], dir));
  await h.done;
  assert.equal(h.collected.stdout.readFrom(0).text, `${dir}\n${dir}\n`);
});

test('rg accepts the argv templates of dsh-tool-fs-search', async () => {
  const sp = await runtime();
  const dir = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-ios-rg-')));
  fs.mkdirSync(path.join(dir, 'src'));
  fs.writeFileSync(path.join(dir, 'src/old.ts'), 'alpha\n');
  fs.utimesSync(path.join(dir, 'src/old.ts'), new Date(2020, 0, 1), new Date(2020, 0, 1));
  fs.writeFileSync(path.join(dir, 'src/new.ts'), 'beta MARKER\n');
  const run = async (args) => {
    const h = sp.spawn(spec(['/bin/rg', '--no-config', ...args], dir));
    const outcome = await h.done;
    return { code: outcome.exitCode, out: h.collected.stdout.readFrom(0).text, err: h.collected.stderr.readFrom(0).text };
  };
  const grep = await run(['--json', '--regexp=MARKER', '--', '.']);
  assert.equal(grep.code, 0, grep.err);
  const match = grep.out.split('\n').filter(Boolean).map((l) => JSON.parse(l)).find((r) => r.type === 'match');
  assert.equal(match.data.line_number, 1);
  assert.match(match.data.path.text, /new\.ts$/);
  const glob = await run(['--files', '--glob=**/*.ts', '--sort=modified', '--no-ignore', '--hidden', '--glob=!**/.git', '--', '.']);
  assert.equal(glob.code, 0, glob.err);
  assert.deepEqual(glob.out.trim().split('\n').map((f) => path.basename(f)), ['old.ts', 'new.ts']);
  assert.equal((await run(['--json', '--regexp=nothing-here', '--', '.'])).code, 1);
  // dsh-api-workspace-files (0.2.2-rc.3): the web UI's file search. It reads a failed
  // listing as "no files", so an option rg refused here would only show as an empty result.
  const listing = await run(['--files', '--sort=path', '--null', '--path-separator=/', '--hidden', '--no-ignore', '--glob=!**/.git']);
  assert.equal(listing.code, 0, listing.err);
  assert.deepEqual(listing.out.split('\0').filter(Boolean), ['src/new.ts', 'src/old.ts']);
  // Its excluded paths are plain names (any depth) and root paths; each takes its directory with it.
  for (const file of ['build/a.ts', 'src/build/b.ts', 'src/deep/dist/c.ts', 'vendor/kit/d.ts', 'src/vendor/kit/e.ts', 'src/Thumbs.db']) {
    fs.mkdirSync(path.join(dir, path.dirname(file)), { recursive: true });
    fs.writeFileSync(path.join(dir, file), 'x\n');
  }
  const pruned = await run(['--files', '--sort=path', '--null', '--path-separator=/', '--hidden', '--no-ignore', '--glob=!.git', '--glob=!build', '--glob=!dist', '--glob=!Thumbs.db', '--glob=!/vendor/kit']);
  assert.equal(pruned.code, 0, pruned.err);
  assert.deepEqual(pruned.out.split('\0').filter(Boolean), ['src/new.ts', 'src/old.ts', 'src/vendor/kit/e.ts']);
  // A search path may start with '-'; it is printed as given.
  fs.mkdirSync(path.join(dir, '-dash'));
  fs.writeFileSync(path.join(dir, '-dash/f.ts'), 'MARKER\n');
  const dashed = await run(['--json', '--regexp=MARKER', '--', '-dash']);
  assert.equal(dashed.code, 0, dashed.err);
  assert.equal(dashed.out.split('\n').filter(Boolean).map((l) => JSON.parse(l)).find((r) => r.type === 'match').data.path.text, '-dash/f.ts');
});

test("rg keeps the glob tool's version-control directories out, at any depth", async () => {
  const sp = await runtime();
  const dir = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-ios-rg-')));
  for (const file of ['src/a.ts', '.git/hooks/h.ts', 'src/sub/.git/x.ts', 'src/.svn/y.ts', 'gen/g.ts', 'src/gen/deep/h.ts', 'src/gen.ts']) {
    fs.mkdirSync(path.join(dir, path.dirname(file)), { recursive: true });
    fs.writeFileSync(path.join(dir, file), 'x\n');
  }
  const run = async (args) => {
    const h = sp.spawn(spec(['/bin/rg', '--no-config', ...args], dir));
    const outcome = await h.done;
    return { code: outcome.exitCode, files: h.collected.stdout.readFrom(0).text.split('\n').filter(Boolean).sort(), err: h.collected.stderr.readFrom(0).text };
  };
  // As dsh-tool-fs-search passes them: each name, then everything under it.
  const vcs = ['.git', '.svn', '.hg', '.bzr', '.jj', '.sl'].flatMap((name) => [`--glob=!**/${name}`, `--glob=!**/${name}/**`]);
  const listed = await run(['--files', '--glob=**/*.ts', '--sort=modified', '--no-ignore', '--hidden', ...vcs]);
  assert.equal(listed.code, 0, listed.err);
  assert.deepEqual(listed.files, ['gen/g.ts', 'src/a.ts', 'src/gen.ts', 'src/gen/deep/h.ts']);
  // Everything under a directory, without the directory itself, is still left out.
  const under = await run(['--files', '--glob=**/*.ts', '--no-ignore', '--hidden', ...vcs, '--glob=!**/gen/**']);
  assert.deepEqual(under.files, ['src/a.ts', 'src/gen.ts']);
});

test("rg reads the search tools' globs and patterns as ripgrep does", async () => {
  const sp = await runtime();
  const dir = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-ios-rg-')));
  // `lib` at the top is a file named like a directory the glob tool keeps open.
  for (const [file, text] of [['src/a.ts', 'MARKER\n'], ['src/b.tsx', 'marker\n'], ['src/lib/c.ts', 'Marker\n'], ['src/lib/deep/d.ts', 'MARKER\n'], ['docs/e.md', 'MARKER\n'], ['lib', 'MARKER\n'], ['f.js', 'MARKER\n']]) {
    fs.mkdirSync(path.join(dir, path.dirname(file)), { recursive: true });
    fs.writeFileSync(path.join(dir, file), text);
  }
  const run = async (args) => {
    const h = sp.spawn(spec(['/bin/rg', '--no-config', ...args], dir));
    const outcome = await h.done;
    const out = h.collected.stdout.readFrom(0).text;
    const lines = args.includes('--json')
      ? out.split('\n').filter(Boolean).map((l) => JSON.parse(l)).filter((r) => r.type === 'match').map((r) => r.data.path.text)
      : out.split('\n').filter(Boolean);
    return { code: outcome.exitCode, files: [...new Set(lines)].sort(), err: h.collected.stderr.readFrom(0).text };
  };
  const glob = (input) => run(buildGlobCommand(input));
  const grep = (input) => run(buildGrepCommand(input));
  // A directory in the pattern (the tool then keeps only those directories open).
  assert.deepEqual((await glob({ pattern: 'src/*.ts' })).files, ['src/a.ts']);
  assert.deepEqual((await glob({ pattern: 'src/lib/*.ts' })).files, ['src/lib/c.ts']);
  assert.deepEqual((await glob({ pattern: 'docs/**' })).files, ['docs/e.md']);
  // `**` between directories also matches none.
  assert.deepEqual((await glob({ pattern: 'src/**/*.ts' })).files, ['src/a.ts', 'src/lib/c.ts', 'src/lib/deep/d.ts']);
  // Braces, as the grep tool's own description suggests them.
  assert.deepEqual((await glob({ pattern: '**/*.{ts,tsx}' })).files, ['src/a.ts', 'src/b.tsx', 'src/lib/c.ts', 'src/lib/deep/d.ts']);
  assert.deepEqual((await grep({ pattern: 'MARKER', include: '*.{ts,tsx}' })).files, ['src/a.ts', 'src/lib/deep/d.ts']);
  // Under an absolute path a glob with a directory is still read from the working directory.
  assert.deepEqual((await glob({ pattern: 'src/**/*.ts', path: dir })).files, ['a.ts', 'lib/c.ts', 'lib/deep/d.ts'].map((f) => `${dir}/src/${f}`));
  assert.deepEqual((await grep({ pattern: 'MARKER', include: 'src/**', path: dir })).files, ['a.ts', 'lib/deep/d.ts'].map((f) => `${dir}/src/${f}`));
  assert.equal((await glob({ pattern: 'lib/*.ts', path: `${dir}/src` })).code, 1);
  // The grep tool has no other way to ignore case.
  assert.deepEqual((await grep({ pattern: '(?i)marker', path: 'src' })).files, ['src/a.ts', 'src/b.tsx', 'src/lib/c.ts', 'src/lib/deep/d.ts']);
  // Scripts spell globs their own ways.
  assert.deepEqual((await run(['-l', '-g', 'docs/**', 'MARKER'])).files, ['docs/e.md']);
  assert.deepEqual((await run(['-l', '-g*.js', '--glob', '!lib', 'MARKER'])).files, ['f.js']);
  // A trailing '/' is for directories only.
  assert.equal((await run(['--files', '-g', 'lib/'])).code, 1);
});

test('rg skips a file too large for the shell to read instead of failing the search', async () => {
  const sp = await runtime();
  const dir = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-ios-rg-')));
  fs.mkdirSync(path.join(dir, 'src'));
  fs.writeFileSync(path.join(dir, 'src/a.ts'), 'MARKER\n');
  // Over the 10 MB the interpreter reads: a log or a video in the workspace.
  const big = path.join(dir, 'big.log');
  fs.writeFileSync(big, 'MARKER\n');
  fs.truncateSync(big, 11 * 1024 * 1024);
  const run = async (args) => {
    const h = sp.spawn(spec(['/bin/rg', '--no-config', ...args], dir));
    const outcome = await h.done;
    return { code: outcome.exitCode, out: h.collected.stdout.readFrom(0).text, err: h.collected.stderr.readFrom(0).text };
  };
  // dsh-tool-fs-search fails the whole search on exit 2, which just-bash gives it for such a file.
  const grep = await run(['--json', '--regexp=MARKER']);
  assert.equal(grep.code, 0, grep.err);
  assert.deepEqual(grep.out.split('\n').filter(Boolean).map((l) => JSON.parse(l)).filter((r) => r.type === 'match').map((r) => r.data.path.text), ['src/a.ts']);
  assert.equal(grep.err, 'rg: big.log: skipped, over 10 MB\n');
  assert.equal((await run(['--json', '--regexp=nothing-here'])).code, 1);
  // Named, it is still an error, and says why.
  const named = await run(['MARKER', '--', 'big.log']);
  assert.equal(named.code, 2);
  assert.match(named.err, /big\.log: over 10 MB.*Node or Python/);
});

test('each run starts from the interpreter\'s own state: its PATH, shopt, readonly', async () => {
  const sp = await runtime();
  const dir = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-ios-state-')));
  for (const name of ['venv', 'other']) {
    fs.mkdirSync(path.join(dir, name, 'bin'), { recursive: true });
    fs.writeFileSync(path.join(dir, name, 'bin/tool'), `#!/bin/bash\necho ${name}\n`, { mode: 0o755 });
  }
  const run = async (script, PATH = '/bin') => {
    const h = sp.spawn(spec(['bash', '-c', script], dir, { env: { PATH, HOME: dir } }));
    await h.done;
    return h.collected.stdout.readFrom(0).text + h.collected.stderr.readFrom(0).text;
  };
  // Sequential runs share one worker and one interpreter, as conversations do.
  assert.equal(await run('tool', `/bin:${dir}/venv/bin`), 'venv\n');
  assert.equal(await run('tool', `/bin:${dir}/other/bin`), 'other\n');
  assert.equal(await run('shopt -s nullglob; readonly R=1; echo set'), 'set\n');
  assert.equal(await run('echo [*.none]; R=2; echo "$R"'), '[*.none]\n2\n');
});

test('nested shells and node see the environment the caller passed', async () => {
  const sp = await runtime();
  const h = sp.spawn(spec(['bash', '-c', 'sh -c \'echo "[$IOS_PASSED]"\'; node -e "console.log(process.env.IOS_PASSED)"; X=1; sh -c \'echo "[$X]"\''], os.tmpdir(), { env: { PATH: '/bin', HOME: os.tmpdir(), IOS_PASSED: 'yes' } }));
  assert.equal((await h.done).exitCode, 0, h.collected.stderr.readFrom(0).text);
  assert.equal(h.collected.stdout.readFrom(0).text, '[yes]\nyes\n[]\n');
});

test('rg takes Claude Code Grep argv: --max-columns, ripgrep case rules', async () => {
  const sp = await runtime();
  // -4000- in the path, as a simulator's directories have: a run of digits between dashes is no line number.
  const dir = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-ios-rg-4000-')));
  fs.writeFileSync(path.join(dir, 'a.txt'), `beta needle\nNeedle upper\n${'x'.repeat(40)} needle\n`);
  const run = async (args) => {
    const h = sp.spawn(spec(['/bin/rg', ...args], dir));
    const outcome = await h.done;
    return { code: outcome.exitCode, out: h.collected.stdout.readFrom(0).text, err: h.collected.stderr.readFrom(0).text };
  };
  const grep = await run(['--hidden', '--glob', '!.git', '--max-columns', '30', '-n', 'needle', dir]);
  assert.equal(grep.code, 0, grep.err);
  assert.deepEqual(grep.out.trim().split('\n').map((l) => l.slice(dir.length + 1)), ['a.txt:1:beta needle', 'a.txt:3:[Omitted long line]']);
  assert.equal((await run(['-i', '-c', 'needle', dir])).out.trim(), `${dir}/a.txt:3`);
  assert.equal((await run(['-l', '--max-columns=5', 'needle', dir])).out.trim(), `${dir}/a.txt`);
});

// Texts over 30 characters: plain ones, one that begins like a line and a column (10:20:), one that begins like
// a file and a line (a.txt:3:), one with a date in it, one that as line 2 of `log` reads on like log-2-3.txt.
const LONG = {
  x: `${'x'.repeat(40)} needle`,
  y: `${'y'.repeat(60)} needle`,
  numbers: `10:20: ${'z'.repeat(50)} needle`,
  around: `${'c'.repeat(50)} long context`,
  file: `a.txt:3:${'q'.repeat(40)} needle`,
  before: `${'w'.repeat(50)} before`,
  dated: `${'k'.repeat(40)} on 2026-12-13 kept`,
  like: `3.txt ${'v'.repeat(40)} tail`,
};

/**
 * A tree to search with --max-columns 30, and rg run in it: a directory and files with -digits- in their names,
 * and a file (log) whose name another's (log-2-3.txt) goes on from; beside the directory, a file of patterns.
 * `rg(args, file)` gives the lines printed; with `file`, that file is piped to rg by a shell.
 */
async function longLines() {
  const sp = await runtime();
  const dir = path.join(fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-ios-rg-'))), 'rg-2026-12-13/run-4000-1');
  const files = {
    'a.txt': `beta needle\nNeedle upper\n${LONG.x}\n`,
    '2026-12-13-notes.txt': `short needle\n${LONG.y}\n`,
    'v1-2-3.txt': `at 12:30:45 needle here\n${LONG.numbers}\nctx line\n${LONG.around}\nlast needle\n`,
    'refs.txt': `${LONG.file}\n`,
    log: `${LONG.dated}\n${LONG.like}\nthe last of log\n`,
    'log-2-3.txt': `${LONG.before}\nneedle in log\n`,
  };
  fs.mkdirSync(dir, { recursive: true });
  for (const [name, text] of Object.entries(files)) fs.writeFileSync(path.join(dir, name), text);
  fs.writeFileSync(path.join(dir, '../needles'), 'needle\n');
  const rg = async (args, file) => {
    const argv = file ? ['bash', '-c', `cat ${file} | rg ${args.map((arg) => `'${arg}'`).join(' ')}`] : ['/bin/rg', ...args];
    const h = sp.spawn(spec(argv, dir));
    const outcome = await h.done;
    // 1 is a search that found nothing: what is piped does not hold every pattern.
    assert.ok(outcome.exitCode < 2, `rg ${args.join(' ')}: ${outcome.exitCode} ${h.collected.stderr.readFrom(0).text}`);
    return h.collected.stdout.readFrom(0).text.replace(/\n$/, '').split('\n');
  };
  return { dir, rg };
}

test('rg --max-columns replaces an over-long text and keeps what the search prints before it: the file, whatever its name, and the numbers', async () => {
  const { dir, rg } = await longLines();
  const cut = '[Omitted long line]';
  // Each with what ripgrep 15.1 prints, the wording of its marker apart. With -n or -N and more than one file, or
  // with one file, it and the app's rg print lines of one shape.
  const cases = [
    // A directory, by its absolute path and as the working directory.
    [['--max-columns', '30', '-n', 'needle', dir], [`${dir}/2026-12-13-notes.txt:1:short needle`, `${dir}/2026-12-13-notes.txt:2:${cut}`, `${dir}/a.txt:1:beta needle`, `${dir}/a.txt:3:${cut}`, `${dir}/log-2-3.txt:2:needle in log`, `${dir}/refs.txt:1:${cut}`, `${dir}/v1-2-3.txt:1:at 12:30:45 needle here`, `${dir}/v1-2-3.txt:2:${cut}`, `${dir}/v1-2-3.txt:5:last needle`]],
    [['--max-columns', '30', '-n', 'needle'], ['2026-12-13-notes.txt:1:short needle', `2026-12-13-notes.txt:2:${cut}`, 'a.txt:1:beta needle', `a.txt:3:${cut}`, 'log-2-3.txt:2:needle in log', `refs.txt:1:${cut}`, 'v1-2-3.txt:1:at 12:30:45 needle here', `v1-2-3.txt:2:${cut}`, 'v1-2-3.txt:5:last needle']],
    [['--max-columns=30', '-N', 'needle'], [`2026-12-13-notes.txt:${cut}`, '2026-12-13-notes.txt:short needle', `a.txt:${cut}`, 'a.txt:beta needle', 'log-2-3.txt:needle in log', `refs.txt:${cut}`, `v1-2-3.txt:${cut}`, 'v1-2-3.txt:at 12:30:45 needle here', 'v1-2-3.txt:last needle']],
    // One file: nothing comes before the text, or its line number, or what -H adds.
    [['--max-columns', '30', 'needle', 'v1-2-3.txt'], ['at 12:30:45 needle here', cut, 'last needle']],
    [['-M', '30', '-n', 'needle', 'v1-2-3.txt'], ['1:at 12:30:45 needle here', `2:${cut}`, '5:last needle']],
    [['--max-columns', '30', '-H', 'needle', 'v1-2-3.txt'], ['v1-2-3.txt:at 12:30:45 needle here', `v1-2-3.txt:${cut}`, 'v1-2-3.txt:last needle']],
    [['--max-columns', '30', '-n', '-H', 'needle', 'v1-2-3.txt'], ['v1-2-3.txt:1:at 12:30:45 needle here', `v1-2-3.txt:2:${cut}`, 'v1-2-3.txt:5:last needle']],
    [['--max-columns', '30', 'needle', 'refs.txt'], [cut]],
    [['--max-columns', '30', '-n', 'needle', 'refs.txt'], [`1:${cut}`]],
    [['--max-columns', '30', '-n', '-H', 'needle', 'refs.txt'], [`refs.txt:1:${cut}`]],
    [['--max-columns', '30', '-n', '--column', 'needle', 'a.txt'], ['1:6:beta needle', `3:42:${cut}`]],
    [['--max-columns', '30', '-n', '-i', 'needle', '2026-12-13-notes.txt', 'a.txt'], ['2026-12-13-notes.txt:1:short needle', `2026-12-13-notes.txt:2:${cut}`, 'a.txt:1:beta needle', 'a.txt:2:Needle upper', `a.txt:3:${cut}`]],
    // The lines around a match: a dash after the file and after the number.
    [['--max-columns', '30', '-n', '-C', '1', 'last needle', 'v1-2-3.txt'], [`4-${cut}`, '5:last needle']],
    [['--max-columns', '30', '-n', '-C', '1', 'last needle', dir], [`${dir}/v1-2-3.txt-4-${cut}`, `${dir}/v1-2-3.txt:5:last needle`]],
    [['--max-columns', '30', '-N', '-C', '1', 'last needle'], [`v1-2-3.txt-${cut}`, 'v1-2-3.txt:last needle']],
    [['--max-columns', '30', '-n', '-B', '1', 'needle in', 'log', 'log-2-3.txt'], [`log-2-3.txt-1-${cut}`, 'log-2-3.txt:2:needle in log']],
    [['--max-columns', '30', '-n', '-B', '1', 'needle in'], [`log-2-3.txt-1-${cut}`, 'log-2-3.txt:2:needle in log']],
    [['--max-columns', '30', '-N', '-B', '1', 'needle in'], [`log-2-3.txt-${cut}`, 'log-2-3.txt:needle in log']],
    // ... and the shorter of the two names, where the text has dashes and digits of its own, or reads on like the longer name.
    [['--max-columns', '30', '-n', '-B', '2', 'last of', 'log', 'log-2-3.txt'], [`log-1-${cut}`, `log-2-${cut}`, 'log:3:the last of log']],
    [['--max-columns', '30', '-N', '-B', '2', 'last of'], [`log-${cut}`, `log-${cut}`, 'log:the last of log']],
    [['--max-columns', '30', '-n', '--passthru', 'last needle', 'v1-2-3.txt'], ['1-at 12:30:45 needle here', `2-${cut}`, '3-ctx line', `4-${cut}`, '5:last needle']],
    [['--max-columns', '30', '-n', '-U', 'ctx line\\nc+', 'v1-2-3.txt'], ['3:ctx line', `4:${cut}`]],
    // Under --heading a file's name is a line of its own, and stays whole.
    [['--max-columns', '30', '-n', '--heading', 'needle', `${dir}/a.txt`, `${dir}/v1-2-3.txt`], [`${dir}/a.txt`, '1:beta needle', `3:${cut}`, '', `${dir}/v1-2-3.txt`, '1:at 12:30:45 needle here', `2:${cut}`, '5:last needle']],
    [['--max-columns', '30', '-N', '--heading', 'needle', `${dir}/a.txt`, `${dir}/v1-2-3.txt`], [`${dir}/a.txt`, 'beta needle', cut, '', `${dir}/v1-2-3.txt`, 'at 12:30:45 needle here', cut, 'last needle']],
    // Standard input has no name.
    [['--max-columns', '30', '-N', 'needle'], ['at 12:30:45 needle here', cut, 'last needle'], 'v1-2-3.txt'],
    [['--max-columns', '30', '-n', 'needle'], ['1:at 12:30:45 needle here', `2:${cut}`, '5:last needle'], 'v1-2-3.txt'],
    [['--max-columns', '30', '-n', '-C', '1', 'last needle'], [`4-${cut}`, '5:last needle'], 'v1-2-3.txt'],
    // ... unless it is the patterns that come from there: then the directory is searched.
    [['--max-columns', '30', '-n', '-f', '-', 'a.txt', 'v1-2-3.txt'], ['a.txt:1:beta needle', `a.txt:3:${cut}`, 'v1-2-3.txt:1:at 12:30:45 needle here', `v1-2-3.txt:2:${cut}`, 'v1-2-3.txt:5:last needle'], '../needles'],
    [['--max-columns', '30', '-N', '-f', '-'], [`2026-12-13-notes.txt:${cut}`, '2026-12-13-notes.txt:short needle', `a.txt:${cut}`, 'a.txt:beta needle', 'log-2-3.txt:needle in log', `refs.txt:${cut}`, `v1-2-3.txt:${cut}`, 'v1-2-3.txt:at 12:30:45 needle here', 'v1-2-3.txt:last needle'], '../needles'],
  ];
  for (const [args, lines, piped] of cases) {
    const said = await rg(args, piped);
    assert.deepEqual(said.sort(), lines.sort(), `rg ${args.join(' ')}${piped ? ` < ${piped}` : ''}`);
  }
});

test('rg --max-columns changes nothing but the over-long texts, however the lines of a search begin', async () => {
  const { dir, rg } = await longLines();
  // What the search prints without the limit, each line that ends in one of the long texts cut there: a whole
  // line of a file or, under -o, the part of one that a pattern below matches.
  const texts = [...Object.values(LONG), `${'q'.repeat(40)} needle`, `${'z'.repeat(50)} needle`, `10:20: ${'z'.repeat(50)}`, 'c'.repeat(50)].sort((a, b) => b.length - a.length);
  const expected = (lines) => lines.map((line) => {
    const text = texts.find((text) => line.endsWith(text));
    return text ? `${line.slice(0, -text.length)}[Omitted long line]` : line;
  });
  const searches = [
    // Where it searches, and how the files are named for it.
    ['needle'], ['needle', '.'], ['needle', './'], ['needle', dir], ['needle', '../run-4000-1'], ['needle', '../run-4000-1/'],
    ['needle', 'v1-2-3.txt'], ['needle', `${dir}/v1-2-3.txt`], ['needle', 'a.txt', 'v1-2-3.txt'], ['needle', 'a.txt', '.'],
    ['-e', 'needle', 'a.txt'], ['-e', 'needle', '--', 'a.txt'], ['--', 'needle', 'a.txt'], ['-e', 'needle', '-e', 'Needle', 'a.txt'], ['--regexp', 'needle', 'refs.txt'],
    // What it puts before the text: the file, the line, the column, the offset.
    ['-n', 'needle'], ['-N', 'needle'], ['-I', 'needle'], ['-I', '-N', 'needle'], ['-H', 'needle'], ['--no-filename', '--no-line-number', 'needle'],
    ['-n', 'needle', 'v1-2-3.txt'], ['-H', 'needle', 'v1-2-3.txt'], ['-nH', 'needle', 'v1-2-3.txt'], ['-HN', 'needle', 'refs.txt'], ['--with-filename', '--line-number', 'needle', 'refs.txt'],
    ['-N', 'needle', 'a.txt', 'v1-2-3.txt'], ['-I', 'needle', 'a.txt', 'v1-2-3.txt'],
    ['--column', 'needle'], ['--column', 'needle', 'a.txt'], ['--column', '--no-column', 'needle', 'a.txt'], ['--vimgrep', 'needle'], ['--vimgrep', 'needle', 'refs.txt'],
    ['-b', 'needle'], ['-b', 'needle', 'a.txt'], ['-b', '--column', 'needle'], ['-bN', 'needle'],
    ['-o', 'needle'], ['-o', '-n', 'needle'], ['-o', 'needle', 'a.txt'], ['-o', '[a-z]+ needle'], ['-o', '-n', '[a-z]+ needle', 'a.txt'],
    // The lines around a match, and all lines.
    ['-C', '1', 'last needle', 'v1-2-3.txt'], ['-nC1', 'last needle', 'v1-2-3.txt'], ['-C', '1', 'last needle'], ['-N', '-C', '1', 'last needle'],
    ['-A1', 'short needle'], ['-B', '1', 'needle in'], ['-N', '-B', '1', 'needle in'], ['-B', '1', 'needle in', 'log', 'log-2-3.txt'], ['-NB1', 'needle in', 'log', 'log-2-3.txt'],
    ['-B', '1', 'last of'], ['-N', '-B', '2', 'last of'], ['-B2', 'last of', 'log', 'log-2-3.txt'], ['-NB1', 'last of', dir], ['-H', '-B', '2', 'last of', 'log'],
    ['-A', '1', '-B', '2', 'ctx line'], ['-o', '-C', '1', 'ctx'], ['-o', '-n', '--column', '-C', '1', 'ctx', 'v1-2-3.txt'],
    ['--column', '-C', '1', 'needle', 'v1-2-3.txt'], ['--column', '-C', '1', 'needle'], ['-o', '--column', '-C', '1', '[a-z]+ needle', 'v1-2-3.txt'], ['-o', '--column', '-A', '1', '[a-z]+ needle', dir], ['-b', '-C', '1', 'last needle', 'v1-2-3.txt'], ['-b', '-n', '-C', '1', 'needle'], ['-C', '0', '-b', 'needle'], ['--context-separator', '~'.repeat(40), '-C', '1', 'here|last', 'v1-2-3.txt'], ['-U', '--context-separator', '~'.repeat(40), 'here|last', 'v1-2-3.txt'],
    ['--passthru', 'last needle', 'v1-2-3.txt'], ['--passthru', '-n', 'last needle', 'v1-2-3.txt'], ['--passthru', 'last needle', dir], ['--passthru', '-N', 'last needle', dir],
    // A file's name on a line of its own.
    ['--heading', 'needle', dir], ['--heading', '-N', 'needle', dir], ['--heading', '-C', '1', 'last needle', dir], ['--heading', '-N', '-B', '1', 'needle in', dir], ['--heading', 'needle', 'v1-2-3.txt'],
    // Matches over several lines.
    ['-U', 'needle\\nNeedle'], ['-U', '-n', 'ctx line\\nc+', 'v1-2-3.txt'], ['-U', '--column', 'ctx line\\nc+'], ['-U', '-b', 'ctx line\\nc+'], ['-U', '-C', '1', 'ctx line\\nc+'], ['-U', '-N', '-C', '1', 'ctx line\\nc+', dir], ['-U', '-v', 'needle', 'v1-2-3.txt'],
    // ... which -o prints as they are: nothing comes before their later lines. (Where lines are numbered, one
    // that begins `10:` cannot be told from a first line.)
    ['-U', '-o', 'ctx line\\nc+'], ['-U', '-o', '-n', 'ctx line\\nc+', dir], ['-U', '-o', '--heading', 'ctx line\\nc+', dir], ['-U', '-o', '-C', '1', 'ctx line\\nc+', 'v1-2-3.txt'],
    ['-U', '-o', 'here\\n10:20: z+', dir], ['-U', '-o', 'here\\n10:20: z+', 'v1-2-3.txt'], ['-U', '-o', '--heading', 'here\\n10:20: z+', dir],
    // Options with a value, and the rest of Claude Code's.
    ['-v', 'needle', 'v1-2-3.txt'], ['-vn', 'zzz', 'v1-2-3.txt'], ['--sort', 'path', 'needle', 'a.txt'], ['--sort=none', 'needle', 'a.txt'],
    ['-f', '../needles', 'a.txt'], ['--file=../needles', 'refs.txt', 'a.txt'], ['-g', '*.txt', 'needle'], ['--glob', '!refs.txt', '-n', 'needle'], ['-m', '1', 'needle', 'a.txt'], ['-m2', 'needle'], ['-t', 'txt', 'needle'], ['-L', 'needle', 'a.txt'], ['-i', '-w', 'NEEDLE'],
    ['--hidden', '--glob', '!.git', '-n', 'needle', dir], ['--hidden', '--glob', '!.git', '-n', '-C', '2', 'last needle', dir], ['--hidden', '--glob', '!.git', '-U', '--multiline-dotall', '-n', 'ctx.*context', dir],
    // Searches that print no lines of files: nothing of theirs is a text.
    ['--json', 'needle', 'a.txt'], ['--json', 'needle'], ['-c', 'needle', 'a.txt'], ['-l', 'needle', `${dir}/a.txt`], ['--files-without-match', 'nowhere', `${dir}/a.txt`], ['--files', dir],
  ];
  let replaced = 0;
  for (const args of searches) {
    for (const piped of args.some((arg) => arg.endsWith('.txt') || arg.startsWith('/') || arg.startsWith('.')) ? [undefined] : [undefined, 'v1-2-3.txt']) {
      const whole = await rg(args, piped);
      const said = await rg(['--max-columns', '30', ...args], piped);
      assert.deepEqual(said, expected(whole), `rg ${args.join(' ')}${piped ? ` < ${piped}` : ''}`);
      replaced += said.filter((line, i) => line !== whole[i]).length;
    }
  }
  assert.ok(replaced > 100, `only ${replaced} lines replaced`);
});

// --max-columns by its letter, the ways ripgrep takes it: -M 30, -M30, -M=30, and after other letters of the same
// argument that take no value (-nM30). What is the value of another option is not it: the pattern of -eM30 and of
// -e -M30, the text of -r -M30. Each with what ripgrep 15.1 prints, or with how it ends.
test('rg takes -M with its value in one argument, alone or after other letters, and never out of the value of another option', async () => {
  const { dir, rg } = await longLines();
  const cut = '[Omitted long line]';
  const m = 'm'.repeat(40);
  fs.writeFileSync(path.join(dir, 'm.txt'), `M30 here\nand -M30 here\n${m} M30 long\n`);
  const numbered = ['1:at 12:30:45 needle here', `2:${cut}`, '5:last needle'];
  const whole = ['1:at 12:30:45 needle here', `2:${LONG.numbers}`, '5:last needle'];
  const cases = [
    // Its value in the same argument.
    [['-M30', '-n', 'needle', 'v1-2-3.txt'], numbered],
    [['-M=30', '-n', 'needle', 'v1-2-3.txt'], numbered],
    // After letters that take no value: its value in that argument, or the next.
    [['-nM30', 'needle', 'v1-2-3.txt'], numbered],
    [['-nM=30', 'needle', 'v1-2-3.txt'], numbered],
    [['-nM', '30', 'needle', 'v1-2-3.txt'], numbered],
    [['-niM30', 'needle', '2026-12-13-notes.txt', 'a.txt'], ['2026-12-13-notes.txt:1:short needle', `2026-12-13-notes.txt:2:${cut}`, 'a.txt:1:beta needle', 'a.txt:2:Needle upper', `a.txt:3:${cut}`]],
    [['-NM30', 'needle'], [`2026-12-13-notes.txt:${cut}`, '2026-12-13-notes.txt:short needle', `a.txt:${cut}`, 'a.txt:beta needle', 'log-2-3.txt:needle in log', `refs.txt:${cut}`, `v1-2-3.txt:${cut}`, 'v1-2-3.txt:at 12:30:45 needle here', 'v1-2-3.txt:last needle']],
    [['-nM30', 'needle'], numbered, 'v1-2-3.txt'],
    // Anywhere among the options: after the pattern, after an option and its value, before the --.
    [['needle', '-nM30', 'v1-2-3.txt'], numbered],
    [['-e', 'needle', '-nM30', 'v1-2-3.txt'], numbered],
    [['-C1', '-nM30', 'last needle', 'v1-2-3.txt'], [`4-${cut}`, '5:last needle']],
    [['-nC', '1', '-M30', 'last needle', 'v1-2-3.txt'], [`4-${cut}`, '5:last needle']],
    [['-nM30', '--', 'needle', 'v1-2-3.txt'], numbered],
    // The last one counts, and 0 is no limit.
    [['-M100', '-nM30', 'needle', 'v1-2-3.txt'], numbered],
    [['-nM30', '-M100', 'needle', 'v1-2-3.txt'], whole],
    [['-nM30', '--max-columns', '0', 'needle', 'v1-2-3.txt'], whole],
    [['-nM0', 'needle', 'v1-2-3.txt'], whole],
    // The pattern -e takes, from its own argument or the next, is no -M ...
    [['-eM30', 'm.txt'], ['M30 here', 'and -M30 here', `${m} M30 long`]],
    [['-neM30', 'm.txt'], ['1:M30 here', '2:and -M30 here', `3:${m} M30 long`]],
    [['-e', '-M30', 'm.txt'], ['and -M30 here']],
    [['--regexp', '-M30', '-n', 'm.txt'], ['2:and -M30 here']],
    // ... nor is the text put in a match's place, whichever way the limit is written.
    [['-r', '-M30', 'M30', 'm.txt'], ['-M30 here', 'and --M30 here', `${m} -M30 long`]],
    [['--replace', '--max-columns=5', 'M30', 'm.txt'], ['--max-columns=5 here', 'and ---max-columns=5 here', `${m} --max-columns=5 long`]],
    [['-r', '-M', '-n', 'M30', 'm.txt'], ['1:-M here', '2:and --M here', `3:${m} -M long`]],
    // Both: a limit, and a pattern that reads like one.
    [['-M30', '-neM30', 'm.txt'], ['1:M30 here', '2:and -M30 here', `3:${cut}`]],
    [['-nM30', '-e', '-M30', 'm.txt'], ['2:and -M30 here']],
  ];
  for (const [args, lines, piped] of cases) {
    const said = await rg(args, piped);
    assert.deepEqual(said.sort(), lines.sort(), `rg ${args.join(' ')}${piped ? ` < ${piped}` : ''}`);
  }
  // A value that is no number, or none, and the number another letter takes with M30 after it: the search does not run.
  const ends = async (args) => (await (await runtime()).spawn(spec(['/bin/rg', ...args], dir)).done).exitCode;
  for (const args of [['-M30n', 'needle', 'v1-2-3.txt'], ['-Mabc', 'needle', 'v1-2-3.txt'], ['-M', 'abc', 'needle', 'v1-2-3.txt'], ['-M', '-n', 'needle', 'v1-2-3.txt'], ['--max-columns', 'abc', 'needle', 'v1-2-3.txt'], ['needle', 'v1-2-3.txt', '-nM'], ['-nA1M30', 'needle', 'v1-2-3.txt']]) {
    assert.equal(await ends(args), 2, `rg ${args.join(' ')}`);
  }
});

test('/dev/null works confined and unconfined; **/ globs match at the root', async () => {
  const sp = await runtime();
  const { default: IosSandboxProvider } = await import('../plugins/sandbox-ios/index.mjs');
  const ctx = new Context();
  ctx.plugin(IosSandboxProvider);
  await new Promise((r) => setTimeout(r, 20));
  const dir = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-ios-dev-')));
  fs.writeFileSync(path.join(dir, 'a.txt'), 'x\n');
  fs.mkdirSync(path.join(dir, 'src'));
  fs.writeFileSync(path.join(dir, 'src/b.txt'), 'y\n');
  const script = 'echo hi > /dev/null; ls nope 2>/dev/null; cat /dev/null; echo ok';
  for (const argv of [['bash', '-c', script], (await ctx.get('sandbox').confine(['bash', '-c', script], { mode: 'workspace-write', workspaceRoot: dir })).argv]) {
    const h = sp.spawn(spec(argv, dir));
    await h.done;
    assert.equal(h.collected.stdout.readFrom(0).text, 'ok\n', h.collected.stderr.readFrom(0).text);
  }
  const g = sp.spawn(spec(['/bin/rg', '--no-config', '--files', '--glob=**/*.txt', '--', '.'], dir));
  await g.done;
  assert.deepEqual(g.collected.stdout.readFrom(0).text.trim().split('\n').map((f) => f.replace(/^\.\//, '')).sort(), ['a.txt', 'src/b.txt']);
});

test('a running command leaves direct eval in the engine alone', async () => {
  const sp = await runtime();
  const h = sp.spawn(spec(['bash', '-c', 'sleep 1'], os.tmpdir()));
  await new Promise((r) => setTimeout(r, 200));
  // cordis evaluates plugin `disabled` expressions like this, on this thread.
  const ctx = 42;
  assert.equal(eval('ctx'), 42);
  await h.done;
});

test('a spawn adds to the parent environment: the bash tool passes only its overrides', async () => {
  const sp = await runtime();
  process.env.IOS_TEST_INHERITED = 'yes';
  try {
    const h = sp.spawn(spec(['bash', '-c', 'echo "$IOS_TEST_INHERITED $HOME $TERM"; echo ~'], os.tmpdir(), { env: { TERM: 'dumb' } }));
    assert.equal((await h.done).exitCode, 0);
    assert.equal(h.collected.stdout.readFrom(0).text, `yes ${process.env.HOME} dumb\n${process.env.HOME}\n`);
  } finally {
    delete process.env.IOS_TEST_INHERITED;
  }
});

test('what the app passes the agent reaches its commands; dsh\'s own DSH_ variables do not', async () => {
  const sp = await runtime();
  process.env.FISH_POCKET_URL_SCHEME = 'dsh-test';
  process.env.DSH_IOS_TEST_PRIVATE = 'hidden';
  try {
    const h = sp.spawn(spec(['bash', '-c', 'echo "${FISH_POCKET_URL_SCHEME:-none} ${DSH_IOS_TEST_PRIVATE:-none}"'], os.tmpdir()));
    assert.equal((await h.done).exitCode, 0);
    assert.equal(h.collected.stdout.readFrom(0).text, 'dsh-test none\n');
  } finally {
    delete process.env.FISH_POCKET_URL_SCHEME;
    delete process.env.DSH_IOS_TEST_PRIVATE;
  }
});
