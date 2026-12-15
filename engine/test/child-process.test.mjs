// The child_process emulation, exercised through the public node:child_process
// API the way execa, plugins and the plugin manager use it.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { Writable } from 'node:stream';
import { setTimeout as sleep } from 'node:timers/promises';
import { pathToFileURL } from 'node:url';
import { promisify } from 'node:util';
import { installChildProcess } from '../runtime/child-process.mjs';
import { startNodeWorker, WORKER_FLAGS, WORKER_VALUES } from '../runtime/node-worker.mjs';

installChildProcess();
const cp = await import('node:child_process');
const execFile = promisify(cp.execFile);
const tmp = () => fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-ios-cp-')));

test('ESM named imports see the emulation', async () => {
  const { spawn } = await import('node:child_process');
  assert.equal(spawn, cp.default.spawn);
  assert.equal(spawn.name, 'spawn');
  assert.ok(spawn('true') instanceof cp.ChildProcess);
});

test('node children read piped stdin and see their cwd', async () => {
  const dir = tmp();
  const child = cp.spawn('node', ['-e', 'let s="";process.stdin.on("data",d=>s+=d).on("end",()=>console.log(process.cwd(), s.trim().toUpperCase()))'], { cwd: dir });
  let out = '';
  child.stdout.on('data', (d) => { out += d; });
  child.stdin.end('hello');
  const [code] = await new Promise((r) => child.on('close', (...a) => r(a)));
  assert.equal(code, 0);
  assert.equal(out.trim(), `${dir} HELLO`);
});

test('node finds a script the way the CLI does: extension, directory index', async () => {
  const dir = tmp();
  fs.mkdirSync(path.join(dir, 'scripts'));
  fs.mkdirSync(path.join(dir, 'tool'));
  fs.writeFileSync(path.join(dir, 'scripts', 'postinstall.js'), 'console.log("ran", process.argv[1]);');
  fs.writeFileSync(path.join(dir, 'tool', 'index.js'), 'console.log("index");');
  const named = await execFile('node', ['scripts/postinstall'], { cwd: dir });
  assert.equal(named.stdout.trim(), `ran ${path.join(dir, 'scripts', 'postinstall')}`);
  assert.equal((await execFile('node', ['tool'], { cwd: dir })).stdout.trim(), 'index');
  await assert.rejects(execFile('node', ['scripts/missing'], { cwd: dir }), /Cannot find module/);
});

// worker-main.mjs gets this from Module.runMain, which Node does not document: when
// this fails after a Node upgrade, look at how Node now starts its own entry point.
test('the script node is given is the main module, CommonJS or ES', async () => {
  const dir = tmp();
  fs.mkdirSync(path.join(dir, 'lib'));
  fs.writeFileSync(path.join(dir, 'lib', 'part.js'), 'module.exports = { main: require.main === module, entry: require.main?.filename };');
  fs.writeFileSync(path.join(dir, 'lib', 'part.mjs'), 'export const main = import.meta.main;');
  // What a script asks before it does its work: not the main module, it prints nothing and exits 0.
  fs.writeFileSync(path.join(dir, 'cli.js'), `
    const part = require('./lib/part.js');
    if (require.main === module) console.log(JSON.stringify({ mainModule: process.mainModule === module, part }));
  `);
  fs.writeFileSync(path.join(dir, 'tool.mjs'), `
    import { main } from './lib/part.mjs';
    if (import.meta.main) console.log(JSON.stringify({ part: main }));
  `);
  const asMain = `${JSON.stringify({ mainModule: true, part: { main: false, entry: path.join(dir, 'cli.js') } })}\n`;
  assert.equal((await execFile('node', ['cli.js'], { cwd: dir })).stdout, asMain);
  assert.equal((await execFile('node', ['cli'], { cwd: dir })).stdout, asMain);
  assert.equal((await execFile('node', ['tool.mjs'], { cwd: dir })).stdout, '{"part":false}\n');
  // Code given on the command line is no file's module, as in Node.
  assert.equal((await execFile('node', ['-p', 'typeof require.main'], { cwd: dir })).stdout, 'undefined\n');
});

/** A project with a preload of each kind, and programs that print which of them ran first. */
function preloadProject() {
  const dir = tmp();
  const note = (name) => `(globalThis.ran ??= []).push(${JSON.stringify(name)});`;
  fs.writeFileSync(path.join(dir, 'pre.cjs'), note('pre.cjs'));
  fs.writeFileSync(path.join(dir, 'pre.mjs'), note('pre.mjs'));
  // Like a dual package, it gives require() and import different files.
  const hook = path.join(dir, 'node_modules', 'hook');
  fs.mkdirSync(hook, { recursive: true });
  fs.writeFileSync(path.join(hook, 'package.json'), JSON.stringify({ name: 'hook', exports: { import: './hook.mjs', require: './hook.cjs' } }));
  fs.writeFileSync(path.join(hook, 'hook.cjs'), note('hook, required'));
  fs.writeFileSync(path.join(hook, 'hook.mjs'), note('hook, imported'));
  const show = 'console.log(JSON.stringify(globalThis.ran ?? []));';
  fs.writeFileSync(path.join(dir, 'main.js'), show);
  fs.writeFileSync(path.join(dir, 'main.mjs'), show);
  return dir;
}

/** How a child ended, with what it printed. */
const ending = (args, options) => new Promise((resolve) => {
  cp.execFile('node', args, options, (error, stdout, stderr) => resolve({ code: error ? error.code : 0, stdout, stderr }));
});

// worker-main.mjs runs these itself, once the child's directory is the working directory:
// --require through Module._preloadModules and --import from a module compiled at that
// directory, neither a documented API. When this fails after a Node upgrade, look at how
// Node now runs its own preloads (lib/internal/process/pre_execution.js, run_main.js).
test('node runs its --require and --import preloads before the program', async () => {
  const dir = preloadProject();
  const ran = async (...args) => JSON.parse((await execFile('node', args, { cwd: dir })).stdout);
  assert.deepEqual(await ran('-r', './pre.cjs', 'main.js'), ['pre.cjs']);
  assert.deepEqual(await ran('--require', './pre.cjs', 'main.js'), ['pre.cjs']);
  assert.deepEqual(await ran('--require=./pre.cjs', 'main.mjs'), ['pre.cjs']);
  assert.deepEqual(await ran('--import', './pre.mjs', 'main.js'), ['pre.mjs']);
  assert.deepEqual(await ran('--import=./pre.mjs', 'main.mjs'), ['pre.mjs']);
  assert.deepEqual(await ran('-r', path.join(dir, 'pre.cjs'), '--import', path.join(dir, 'pre.mjs'), 'main.js'), ['pre.cjs', 'pre.mjs']);
  // A package is found from the child's directory, by the entry its kind of load asks for.
  assert.deepEqual(await ran('-r', 'hook', 'main.js'), ['hook, required']);
  assert.deepEqual(await ran('--import', 'hook', 'main.js'), ['hook, imported']);
  // Every --require runs before any --import, each kind in the order given.
  assert.deepEqual(await ran('--import', './pre.mjs', '-r', 'hook', '--import=hook', '-r', './pre.cjs', 'main.js'), ['hook, required', 'pre.cjs', 'pre.mjs', 'hook, imported']);
  // Code on the command line gets them too.
  assert.deepEqual(await ran('-r', './pre.cjs', '--import', './pre.mjs', '-p', 'JSON.stringify(globalThis.ran)'), ['pre.cjs', 'pre.mjs']);
  assert.deepEqual(await ran('--import=hook', '-e', 'console.log(JSON.stringify(globalThis.ran))'), ['hook, imported']);
  // The program is still the main module, with the arguments it was given.
  fs.writeFileSync(path.join(dir, 'cli.js'), 'console.log(require.main === module, process.argv.slice(1).join(" "));');
  assert.equal((await execFile('node', ['-r', './pre.cjs', '--import', './pre.mjs', 'cli.js', '-r', 'x'], { cwd: dir })).stdout, `true ${path.join(dir, 'cli.js')} -r x\n`);
});

test('a preload runs in the child its program gets: the directory, the arguments, the child_process', async () => {
  const dir = preloadProject();
  // A child the emulation starts is a thread of this process, so it has this pid; one Node started would not.
  const seen = "{ cwd: process.cwd(), script: process.argv[1], child: Number(execFileSync('node', ['-p', 'process.pid'])) === process.pid }";
  fs.writeFileSync(path.join(dir, 'seen.cjs'), `const { execFileSync } = require('node:child_process'); globalThis.required = { ...${seen}, preloading: module.isPreloading };`);
  fs.writeFileSync(path.join(dir, 'seen.mjs'), `import { execFileSync } from 'node:child_process'; globalThis.imported = ${seen};`);
  fs.writeFileSync(path.join(dir, 'show.js'), 'console.log(JSON.stringify([globalThis.required, globalThis.imported]));');
  const { stdout } = await execFile('node', ['-r', './seen.cjs', '--import', './seen.mjs', 'show.js'], { cwd: dir });
  const expected = { cwd: dir, script: path.join(dir, 'show.js'), child: true };
  assert.deepEqual(JSON.parse(stdout), [{ ...expected, preloading: true }, expected]);
});

test('a preload that is missing, throws or exits ends the child as it ends Node, and the program does not run', async () => {
  const dir = preloadProject();
  fs.writeFileSync(path.join(dir, 'throws.cjs'), 'throw new Error("not today");');
  fs.writeFileSync(path.join(dir, 'throws.mjs'), 'throw new Error("not today");');
  fs.writeFileSync(path.join(dir, 'exits.cjs'), 'process.exit(7);');
  const failed = async (args, code, message) => {
    const ended = await ending([...args, 'main.js'], { cwd: dir });
    assert.equal(ended.code, code, `${args.join(' ')}: ${ended.stderr}`);
    assert.equal(ended.stdout, '', args.join(' '));
    assert.ok(ended.stderr.includes(message), `${args.join(' ')}: ${ended.stderr}`);
  };
  await failed(['-r', './nope.cjs'], 1, "Error: Cannot find module './nope.cjs'\nRequire stack:\n- internal/preload\n");
  await failed(['--require=nope'], 1, "Error: Cannot find module 'nope'\nRequire stack:\n- internal/preload\n");
  await failed(['--import', './nope.mjs'], 1, `Error [ERR_MODULE_NOT_FOUND]: Cannot find module '${path.join(dir, 'nope.mjs')}' imported from ${dir}/\n`);
  await failed(['--import=nope'], 1, `Error [ERR_MODULE_NOT_FOUND]: Cannot find package 'nope' imported from ${dir}/\n`);
  await failed(['-r', './throws.cjs'], 1, 'Error: not today\n');
  await failed(['--import', './throws.mjs'], 1, 'Error: not today\n');
  await failed(['-r', './exits.cjs'], 7, '');
});

test('node names the option that lacks its value and exits 9, as Node does', async () => {
  const dir = preloadProject();
  const refused = (args) => ending(args, { cwd: dir });
  assert.deepEqual(await refused(['-r']), { code: 9, stdout: '', stderr: 'node: -r requires an argument\n' });
  assert.deepEqual(await refused(['--import=', 'main.js']), { code: 9, stdout: '', stderr: 'node: --import= requires an argument\n' });
  // Another option is not a value.
  assert.deepEqual(await refused(['--require', '--import', './pre.mjs', 'main.js']), { code: 9, stdout: '', stderr: 'node: --require requires an argument\n' });
  assert.deepEqual(await refused(['--env-file']), { code: 9, stdout: '', stderr: 'node: --env-file requires an argument\n' });
});

// A Worker throws on these as it is made, in the thread that starts the child: the child
// has to end with what Node says, and that thread has to go on.
test('node says what is wrong with the options it was given and exits 9, as Node does', async () => {
  const dir = preloadProject();
  const refused = (args) => ending(args, { cwd: dir });
  assert.deepEqual(await refused(['--unhandled-rejections=sometimes', 'main.js']), { code: 9, stdout: '', stderr: 'node: invalid value for --unhandled-rejections\n' });
  assert.deepEqual(await refused(['--tls-min-v1.3', '--tls-max-v1.2', 'main.js']), { code: 9, stdout: '', stderr: 'node: either --tls-min-v1.3 or --tls-max-v1.2 can be used, not both\n' });
  // Node checks them before it loads anything.
  assert.deepEqual(await refused(['--unhandled-rejections', 'sometimes', '-r', './nope.cjs', 'main.js']), { code: 9, stdout: '', stderr: 'node: invalid value for --unhandled-rejections\n' });
});

test('node --env-file gives the program the variables of its files, under the ones it already has', async () => {
  const dir = tmp();
  fs.writeFileSync(path.join(dir, '.env'), 'FIRST=file\nQUOTED="two words"\nGIVEN=file\n');
  fs.writeFileSync(path.join(dir, 'local.env'), 'FIRST=local\n');
  fs.mkdirSync(path.join(dir, 'folder'));
  const env = { ...process.env, GIVEN: 'environment' };
  const show = ['-p', 'JSON.stringify([process.env.FIRST, process.env.QUOTED, process.env.GIVEN])'];
  const shown = async (...flags) => JSON.parse((await execFile('node', [...flags, ...show], { cwd: dir, env })).stdout);
  assert.deepEqual(await shown('--env-file', '.env'), ['file', 'two words', 'environment']);
  assert.deepEqual(await shown('--env-file=.env'), ['file', 'two words', 'environment']);
  assert.deepEqual(await shown(`--env-file=${path.join(dir, '.env')}`), ['file', 'two words', 'environment']);
  // A later file wins over an earlier one.
  assert.deepEqual(await shown('--env-file=.env', '--env-file', 'local.env'), ['local', 'two words', 'environment']);
  assert.deepEqual(await shown('--env-file=local.env', '--env-file=.env'), ['file', 'two words', 'environment']);
  // A preload reads them as the program does.
  fs.writeFileSync(path.join(dir, 'pre.cjs'), 'globalThis.early = process.env.FIRST;');
  assert.equal((await execFile('node', ['-r', './pre.cjs', '--env-file=.env', '-p', 'globalThis.early'], { cwd: dir, env })).stdout, 'file\n');
  // A file that is not there stops Node, unless the option says it may be missing.
  assert.deepEqual(await ending(['--env-file=nope.env', ...show], { cwd: dir, env }), { code: 9, stdout: '', stderr: 'node: nope.env: not found\n' });
  assert.deepEqual(await ending(['--env-file', 'folder', ...show], { cwd: dir, env }), { code: 9, stdout: '', stderr: 'node: folder: invalid format\n' });
  assert.deepEqual(await ending(['--env-file-if-exists', 'nope.env', '--env-file-if-exists=.env', ...show], { cwd: dir, env }), {
    code: 0, stdout: '["file","two words","environment"]\n', stderr: 'nope.env not found. Continuing without it.\n',
  });
});

test('node --conditions picks the entry a package gives that condition, for require and import', async () => {
  const dir = tmp();
  const pkg = path.join(dir, 'node_modules', 'flavor');
  fs.mkdirSync(pkg, { recursive: true });
  fs.writeFileSync(path.join(pkg, 'package.json'), JSON.stringify({ name: 'flavor', exports: { custom: './custom.js', default: './plain.js' } }));
  fs.writeFileSync(path.join(pkg, 'custom.js'), 'module.exports = "custom";');
  fs.writeFileSync(path.join(pkg, 'plain.js'), 'module.exports = "plain";');
  fs.writeFileSync(path.join(dir, 'both.cjs'), 'import("flavor").then((imported) => console.log(require("flavor"), imported.default));');
  const flavor = async (...flags) => (await execFile('node', [...flags, 'both.cjs'], { cwd: dir })).stdout;
  assert.equal(await flavor(), 'plain plain\n');
  assert.equal(await flavor('--conditions', 'custom'), 'custom custom\n');
  assert.equal(await flavor('--conditions=custom'), 'custom custom\n');
  assert.equal(await flavor('-C', 'custom'), 'custom custom\n');
  assert.equal(await flavor('-C', 'other', '-C', 'custom'), 'custom custom\n');
});

test('node --loader registers module hooks for that child alone', async () => {
  const dir = tmp();
  fs.writeFileSync(path.join(dir, 'loader.mjs'), `
    export async function resolve(specifier, context, next) {
      if (specifier === 'made:up') return { url: 'data:text/javascript,export default "from the loader"', shortCircuit: true };
      return next(specifier, context);
    }
  `);
  fs.writeFileSync(path.join(dir, 'main.mjs'), 'import word from "made:up"; console.log(word);');
  fs.writeFileSync(path.join(dir, 'main.cjs'), 'import("made:up").then((made) => console.log(made.default));');
  for (const flags of [['--loader', './loader.mjs'], ['--experimental-loader=./loader.mjs'], ['--loader', path.join(dir, 'loader.mjs')]]) {
    assert.equal((await execFile('node', [...flags, 'main.mjs'], { cwd: dir })).stdout, 'from the loader\n', flags.join(' '));
    assert.equal((await execFile('node', [...flags, 'main.cjs'], { cwd: dir })).stdout, 'from the loader\n', flags.join(' '));
  }
  // The hooks apply to the preloads that follow them, as in Node.
  fs.writeFileSync(path.join(dir, 'pre.mjs'), 'import word from "made:up"; globalThis.word = word;');
  assert.equal((await execFile('node', ['--import', './pre.mjs', '--loader', './loader.mjs', '-p', 'globalThis.word'], { cwd: dir })).stdout, 'from the loader\n');
  // The next child has none of them, and neither has the thread that started both.
  const without = await ending(['main.mjs'], { cwd: dir });
  assert.equal(without.code, 1);
  assert.equal(without.stdout, '');
  await assert.rejects(import('made:up'));
  const missing = await ending(['--loader', './nope.mjs', 'main.mjs'], { cwd: dir });
  assert.equal(missing.code, 1);
  assert.ok(missing.stderr.includes(`Cannot find module '${path.join(dir, 'nope.mjs')}' imported from ${dir}/`), missing.stderr);
});

// A Worker throws on an option it does not take, this Node's or the next one's, so a child
// is started with each option node-worker.mjs hands on. The values are ones the options accept.
test("the options a child's thread takes start its worker, and do there what they do in Node", async () => {
  const dir = tmp();
  const values = {
    '--conditions': 'custom', '-C': 'custom', '--disable-warning': 'DEP0005', '--unhandled-rejections': 'strict',
    '--dns-result-order': 'ipv4first', '--max-http-header-size': '8192', '--network-family-autoselection-attempt-timeout': '500',
  };
  assert.deepEqual(Object.keys(values).sort(), [...WORKER_VALUES].sort());
  const given = [...[...WORKER_FLAGS].map((flag) => [flag]), ...Object.entries(values), ...Object.entries(values).filter(([name]) => name.startsWith('--')).map((pair) => [pair.join('=')])];
  for (const flags of given) {
    const child = startNodeWorker({ code: 'process.exitCode = 42', flags, cwd: dir });
    child.stdout.resume();
    child.stderr.resume();
    assert.equal(await child.exited, 42, flags.join(' '));
  }
  const warning = ['-e', 'process.emitWarning("careful")'];
  assert.match((await ending(warning, { cwd: dir })).stderr, /Warning: careful/);
  assert.equal((await ending(['--no-warnings', ...warning], { cwd: dir })).stderr, '');
  assert.equal((await ending(['--enable-source-maps', '-p', 'process.sourceMapsEnabled'], { cwd: dir })).stdout, 'true\n');
  assert.equal((await ending(['--dns-result-order', 'ipv6first', '-p', 'require("node:dns").getDefaultResultOrder()'], { cwd: dir })).stdout, 'ipv6first\n');
  const rejection = ['-e', 'Promise.reject(new Error("unhandled")); setTimeout(() => console.log("alive"), 20)'];
  assert.equal((await ending(rejection, { cwd: dir })).code, 1);
  assert.deepEqual(await ending(['--unhandled-rejections=none', ...rejection], { cwd: dir }), { code: 0, stdout: 'alive\n', stderr: '' });
});

// Programs start their own node this way. In a child, process.execArgv is what its thread
// started with: the options handed on to its Worker, after the preloads every child has
// (PRELOAD in real-paths.mjs), which are then named a second time.
test('a child starts node with its own process.execArgv', async () => {
  const dir = tmp();
  const pkg = path.join(dir, 'node_modules', 'flavor');
  fs.mkdirSync(pkg, { recursive: true });
  fs.writeFileSync(path.join(pkg, 'package.json'), JSON.stringify({ name: 'flavor', exports: { custom: './custom.js', default: './plain.js' } }));
  fs.writeFileSync(path.join(pkg, 'custom.js'), 'module.exports = "custom";');
  fs.writeFileSync(path.join(pkg, 'plain.js'), 'module.exports = "plain";');
  fs.writeFileSync(path.join(dir, 'runner.js'), `
    const { execFileSync } = require('node:child_process');
    process.stdout.write(execFileSync(process.execPath, [...process.execArgv, '-p', 'require("flavor")']));
  `);
  assert.equal((await execFile('node', ['runner.js'], { cwd: dir })).stdout, 'plain\n');
  assert.equal((await execFile('node', ['-C', 'custom', 'runner.js'], { cwd: dir })).stdout, 'custom\n');
});

/** What `node ...args` prints in `cwd`, once it has ended well and said nothing on stderr. */
async function printed(cwd, ...args) {
  const { code, stdout, stderr } = await ending(args, { cwd });
  assert.deepEqual({ code, stderr }, { code: 0, stderr: '' });
  return stdout;
}

// What each of these expects is what Node 22 and 24 printed for the same arguments.
test('node takes the code of -e and -p as Node does: -pe, -p -e, --eval=, the last -e', async () => {
  const dir = tmp();
  assert.equal(await printed(dir, '-pe', '1 + 1'), '2\n');
  assert.equal(await printed(dir, '-p', '-e', '1 + 1'), '2\n');
  assert.equal(await printed(dir, '--print', '6 * 7'), '42\n');
  assert.equal(await printed(dir, '--eval=console.log("eq form")'), 'eq form\n');
  // What -p prints is the value of the code -e gave, wherever -p is.
  assert.equal(await printed(dir, '-e', 'console.log(1)', '-p'), '1\nundefined\n');
  assert.equal(await printed(dir, '-e', 'console.log("a")', '-e', 'console.log("b")'), 'b\n');
  // Alone, -p prints the value of the program on stdin.
  assert.equal((await promisify(cp.exec)("echo '6 * 7' | node -p", { cwd: dir })).stdout, '42\n');
});

test("after the code of -e come more of node's options, then the arguments of the code", async () => {
  const dir = preloadProject();
  // The code is no file: its arguments come right after the executable.
  assert.equal(await printed(dir, '-e', 'console.log(process.argv.length, typeof process.argv[1])'), '1 undefined\n');
  assert.equal(await printed(dir, '-pe', 'process.argv.slice(1)', 'a', 'b'), "[ 'a', 'b' ]\n");
  assert.equal(await printed(dir, '-e', 'console.log(process.argv.slice(1))', '--', 'x'), "[ 'x' ]\n");
  // Options go on until the first argument that is not one.
  assert.equal(await printed(dir, '-e', 'console.log(process.argv.slice(1))', '--no-warnings', 'x', '--y'), "[ 'x', '--y' ]\n");
  assert.equal(await printed(dir, '-e', 'console.log(globalThis.ran, process.argv.slice(1))', '-r', './pre.cjs', 'x', '-r', './nope.cjs'), "[ 'pre.cjs' ] [ 'x', '-r', './nope.cjs' ]\n");
});

test('node -e without its code exits 9, as Node does', async () => {
  const dir = tmp();
  const refused = (args) => ending(args, { cwd: dir });
  assert.deepEqual(await refused(['-e']), { code: 9, stdout: '', stderr: 'node: -e requires an argument\n' });
  assert.deepEqual(await refused(['--eval']), { code: 9, stdout: '', stderr: 'node: --eval requires an argument\n' });
  assert.deepEqual(await refused(['-pe']), { code: 9, stdout: '', stderr: 'node: --eval requires an argument\n' });
  // Another option is not the code.
  assert.deepEqual(await refused(['-e', '--no-warnings']), { code: 9, stdout: '', stderr: 'node: -e requires an argument\n' });
});

/** A project whose modules say which they are: local.cjs, local.mjs and the package `pkg`. */
function evalProject() {
  const dir = tmp();
  fs.writeFileSync(path.join(dir, 'local.cjs'), 'module.exports = "local.cjs";');
  fs.writeFileSync(path.join(dir, 'local.mjs'), 'export const local = "local.mjs";');
  const pkg = path.join(dir, 'node_modules', 'pkg');
  fs.mkdirSync(pkg, { recursive: true });
  fs.writeFileSync(path.join(pkg, 'package.json'), JSON.stringify({ name: 'pkg', main: 'index.js' }));
  fs.writeFileSync(path.join(pkg, 'index.js'), 'module.exports = "pkg";');
  return dir;
}

// In these too, what is expected is what Node 22 and 24 printed for the same code.
test('the code of -e that has the syntax of an ES module runs as one, in the working directory', async () => {
  const dir = evalProject();
  assert.equal(await printed(dir, '-e', 'import os from "node:os"; console.log(typeof os.platform())'), 'string\n');
  assert.equal(await printed(dir, '-e', 'export const a = 1; console.log("export ok")'), 'export ok\n');
  assert.equal(await printed(dir, '-e', 'console.log(typeof import.meta.url)'), 'string\n');
  assert.equal(await printed(dir, '--input-type=module', '-e', 'console.log(typeof require, typeof import.meta.url)'), 'undefined string\n');
  assert.equal(await printed(dir, '--input-type', 'module', '-e', 'console.log(typeof require)'), 'undefined\n');
  // It is the module [eval1] of that directory, which is where what it imports is found.
  const imports = 'import { local } from "./local.mjs"; import pkg from "pkg"; console.log(local, pkg, import.meta.url, import.meta.dirname)';
  assert.equal(await printed(dir, '-e', imports), `local.mjs pkg ${pathToFileURL(dir)}/[eval1] ${dir}\n`);
});

test('an await at the top level makes the code of -e an ES module, where Node finds that it is one', async () => {
  const dir = evalProject();
  assert.equal(await printed(dir, '-e', 'const x = await Promise.resolve(42); console.log(x)'), '42\n');
  assert.equal(await printed(dir, '-e', 'console.log("before"); await new Promise((r) => setTimeout(r, 20)); console.log("after")'), 'before\nafter\n');
  assert.equal(await printed(dir, '-e', 'const { local } = await import("./local.mjs"); console.log(local, typeof require)'), 'local.mjs undefined\n');
  // In a call, an array, a condition and a loop, and ahead of an import.
  const places = 'console.log(await 1, [await 2].length, true ? await 3 : 0); if (await 4) for await (const x of [5]) console.log(x)';
  assert.equal(await printed(dir, '-e', places), '1 1 3\n5\n');
  assert.equal(await printed(dir, '-e', 'console.log(await 1); import os from "node:os"; console.log(typeof os.platform)'), '1\nfunction\n');
  // Where the code is no module, `await` is a name like any other.
  assert.equal(await printed(dir, '-e', 'const await = 3; console.log(await)'), '3\n');
  // Code no module may contain is none, and the error is the one the script fails with.
  const sloppy = await ending(['-e', 'with (Math) console.log(await 1)'], { cwd: dir });
  assert.equal(sloppy.code, 1);
  assert.match(sloppy.stderr, /^\[eval\]:1\nwith \(Math\) console\.log\(await 1\)\n {24}\^{5}\n[^]*SyntaxError: missing \) after argument list/);
});

test('the code of -e and -p that is no module is a script in the global scope', async () => {
  const dir = evalProject();
  // -p prints the value of the last statement, once the child is about to end.
  assert.equal(await printed(dir, '-p', '"a"; "b"'), 'b\n');
  assert.equal(await printed(dir, '-p', 'const x = 2; x * 3'), '6\n');
  assert.equal(await printed(dir, '-p', 'setTimeout(() => console.log("later"), 20); "value"'), 'later\nvalue\n');
  // What it declares is global, and so are require, module, exports, __filename and __dirname.
  assert.equal(await printed(dir, '-e', 'var a = 1; console.log(globalThis.a, typeof require, __filename, __dirname, this === globalThis)'), '1 function [eval] . true\n');
  const itself = '[typeof module, typeof exports, module.id, module.filename === require("path").join(process.cwd(), "[eval]"), require.main]';
  assert.equal(await printed(dir, '-p', itself), "[ 'object', 'object', '[eval]', true, undefined ]\n");
  assert.equal(await printed(dir, '-e', 'const require = 5; let module = 6; console.log(require, module)'), '5 6\n');
  // Node's own modules are globals too, there until the code makes the name its own, and `crypto` is node:crypto.
  assert.equal(await printed(dir, '-p', '[os.platform() === process.platform, typeof fs.readFileSync, typeof crypto.createHash]'), "[ true, 'function', 'function' ]\n");
  assert.equal(await printed(dir, '-e', 'const os = 1; let fs = 2; path = 3; console.log(os, fs, path)'), '1 2 3\n');
  // What it requires and imports is found from the working directory.
  assert.equal(await printed(dir, '-p', 'require("./local.cjs") + " " + require("pkg")'), 'local.cjs pkg\n');
  assert.equal(await printed(dir, '-e', 'import("./local.mjs").then(({ local }) => console.log(local, typeof require))'), 'local.mjs function\n');
  assert.equal(await printed(dir, '-e', 'import("pkg").then((m) => console.log(m.default))'), 'pkg\n');
  assert.equal(await printed(dir, '--input-type=commonjs', '-e', 'console.log(typeof require)'), 'function\n');
});

test('the code of -e that cannot run ends the child with what stops it', async () => {
  const dir = evalProject();
  const stopped = async (...args) => {
    const { code, stdout, stderr } = await ending(args, { cwd: dir });
    assert.deepEqual({ code, stdout }, { code: 1, stdout: '' });
    return stderr;
  };
  // A syntax error comes with the line it is in.
  assert.match(await stopped('-e', 'const a = ;'), /^\[eval\]:1\nconst a = ;\n {10}\^\n[^]*SyntaxError: Unexpected token ';'/);
  assert.match(await stopped('--input-type=commonjs', '-e', 'import os from "node:os"'), /^\[eval\]:1\nimport os from "node:os"\n\^{6}\n\nSyntaxError: Cannot use import statement outside a module/);
  assert.match(await stopped('--input-type=commonjs', '-e', 'await 1'), /^\[eval\]:1\nawait 1\n\^{5}\n\nSyntaxError: await is only valid in async functions and the top level bodies of modules/);
  // A module has no value for -p to print.
  for (const args of [['-p', 'await 1'], ['-p', 'import os from "node:os"; 1'], ['--input-type=module', '-p', '1']]) {
    assert.match(await stopped(...args), /--print cannot be used with ESM input/);
  }
  assert.match(await stopped('-e', 'throw new Error("boom")'), /Error: boom\n {4}at [^\n]*\[eval\]:1:7/);
  assert.ok((await stopped('-e', 'import "./nowhere.mjs"')).includes(`Cannot find module '${dir}/nowhere.mjs' imported from ${dir}/[eval1]`));
  assert.deepEqual(await ending(['-e', 'process.exitCode = 4; console.log("code 4")'], { cwd: dir }), { code: 4, stdout: 'code 4\n', stderr: '' });
});

/** Files for `node --check` to pass or refuse. Those with a console.log would say so if they were run. */
function checkProject() {
  const dir = tmp();
  const write = (name, text) => {
    fs.mkdirSync(path.dirname(path.join(dir, name)), { recursive: true });
    fs.writeFileSync(path.join(dir, name), text);
  };
  write('ok.js', 'const a = 1;\nconsole.log("ok.js ran");\n');
  write('bad.js', 'const a = ;\nconsole.log("bad.js ran");\n');
  write('shebang.js', '#!/usr/bin/env node\nreturn;\n');
  write('ok.mjs', 'import fs from "node:fs";\nexport const x = await Promise.resolve(1);\nconsole.log("ok.mjs ran");\n');
  write('bad.mjs', 'import fs from "node:fs";\nexport const = 1;\n');
  write('missing-import.mjs', 'import "./nowhere.mjs";\nconsole.log("missing-import.mjs ran");\n');
  // .js files of packages that say what they are, and of none.
  write('mod/package.json', '{"type":"module"}');
  write('mod/ok.js', 'import fs from "node:fs";\nconsole.log("mod/ok.js ran");\n');
  write('mod/bad.js', 'import fs from "node:fs";\nlet = ;\n');
  write('cjs/package.json', '{"type":"commonjs"}');
  write('cjs/esm.js', 'import fs from "node:fs";\n');
  write('esm-syntax.js', 'import fs from "node:fs";\nconsole.log("esm-syntax.js ran");\n');
  write('tla.js', 'const require = 1;\nconsole.log(await 2);\n');
  write('tla-return.js', 'console.log(await 1);\nreturn;\n');
  return dir;
}

// In these as well, what is expected is what Node 22 and 24 did with the same files.
test('node --check compiles the file it is given and runs nothing', async () => {
  const dir = checkProject();
  const passes = [
    ['--check', 'ok.js'], ['-c', 'ok.js'], ['--check', 'ok'], ['--check', '--', 'ok.js'], ['--check', 'shebang.js'],
    // An ES module: by its extension, by its package, by its syntax where neither says.
    ['--check', 'ok.mjs'], ['--check', 'mod/ok.js'], ['--check', 'esm-syntax.js'], ['--check', 'tla.js'],
    // What a module imports is not looked for, and only the first file is checked.
    ['--check', 'missing-import.mjs'], ['--check', 'ok.js', 'bad.js'],
  ];
  for (const args of passes) assert.deepEqual(await ending(args, { cwd: dir }), { code: 0, stdout: '', stderr: '' }, args.join(' '));
  // After the file it is an argument of the program.
  assert.equal(await printed(dir, 'ok.js', '--check'), 'ok.js ran\n');
});

test('node --check shows the syntax error of the file with its line, and exits 1', async () => {
  const dir = checkProject();
  const refused = async (file) => {
    const { code, stdout, stderr } = await ending(['--check', file], { cwd: dir });
    assert.deepEqual({ code, stdout }, { code: 1, stdout: '' }, file);
    return stderr;
  };
  assert.ok((await refused('bad.js')).startsWith(`${dir}/bad.js:1\nconst a = ;\n          ^\n\nSyntaxError: Unexpected token ';'\n`));
  assert.ok((await refused('bad.mjs')).startsWith(`${dir}/bad.mjs:2\nexport const = 1;\n             ^\n\nSyntaxError: Unexpected token '='\n`));
  assert.ok((await refused('mod/bad.js')).startsWith(`${dir}/mod/bad.js:2\nlet = ;\n^^^\n\nSyntaxError: Unexpected strict mode reserved word\n`));
  // Its package says CommonJS.
  assert.ok((await refused('cjs/esm.js')).includes(`${dir}/cjs/esm.js:1\nimport fs from "node:fs";\n^^^^^^\n\nSyntaxError: Cannot use import statement outside a module\n`));
  // The await would make it a module, the return makes it none: the error is the script's.
  assert.ok((await refused('tla-return.js')).startsWith(`${dir}/tla-return.js:1\nconsole.log(await 1);\n            ^^^^^\n\nSyntaxError: missing ) after argument list\n`));
  assert.match(await refused('nope.js'), /Cannot find module/);
});

test('node --check takes no code of -e, and with no file checks the program on stdin', async () => {
  const dir = checkProject();
  const both = { code: 9, stdout: '', stderr: 'node: either --check or --eval can be used, not both\n' };
  assert.deepEqual(await ending(['--check', '-e', 'console.log(1)'], { cwd: dir }), both);
  assert.deepEqual(await ending(['-e', 'console.log(1)', '--check'], { cwd: dir }), both);
  assert.deepEqual(await ending(['--check', '-p', '1'], { cwd: dir }), both);
  const sh = (command) => new Promise((resolve) => {
    cp.exec(command, { cwd: dir }, (error, stdout, stderr) => resolve({ code: error ? error.code : 0, stdout, stderr }));
  });
  assert.deepEqual(await sh("echo 'const a = 1; console.log(a)' | node --check"), { code: 0, stdout: '', stderr: '' });
  const bad = await sh("echo 'const a = ;' | node --check");
  assert.equal(bad.code, 1);
  assert.ok(bad.stderr.startsWith("[stdin]:1\nconst a = ;\n          ^\n\nSyntaxError: Unexpected token ';'\n"), bad.stderr);
  // There it is CommonJS, whatever its syntax, unless --input-type says a module.
  assert.equal((await sh(`echo 'import x from "y"' | node --check`)).code, 1);
  assert.deepEqual(await sh(`echo 'import x from "y"' | node --input-type=module --check`), { code: 0, stdout: '', stderr: '' });
});

/**
 * How a child ended and what it printed. One that prints without end is killed
 * after a megabyte, and of that only the start is kept; one still there after
 * 10 s is killed too.
 */
const start = (text) => (text.length > 1 << 20 ? `${text.slice(0, 40)}… (${text.length} characters)` : text);
function ends(child) {
  return new Promise((resolve) => {
    const printed = { stdout: '', stderr: '' };
    for (const name of ['stdout', 'stderr']) {
      child[name].on('data', (chunk) => {
        printed[name] += chunk;
        if (printed[name].length > 1 << 20) child.kill();
      });
    }
    const timer = setTimeout(() => child.kill(), 10000);
    child.on('close', (code, signal) => {
      clearTimeout(timer);
      resolve({ code: signal ?? code, stdout: start(printed.stdout), stderr: start(printed.stderr) });
    });
  });
}

/** How `node ...args` ends in `cwd`, with nothing on its stdin. */
function ran(cwd, ...args) {
  const child = cp.spawn('node', args, { cwd });
  child.stdin.end();
  return ends(child);
}

/** The ways to give node the program `code`: a CommonJS file, the code of -e, an ES module file. */
function threeWays(dir, code) {
  fs.writeFileSync(path.join(dir, 'program.js'), code);
  fs.writeFileSync(path.join(dir, 'program.mjs'), code);
  return [['program.js'], ['-e', code], ['program.mjs']];
}

// What a child prints is read by the thread that started it, and waiting for that keeps
// the child's own thread alive, where a process has written to its pipe and is done. So
// Node emits 'beforeExit' in the child once more when what its listener printed has been
// read: a listener that prints was called without end. worker-main.mjs does not pass that
// one on. It wraps process.emit, which Node calls by that name for the event, and knows
// the wait for unread output by what process.getActiveResourcesInfo() lists for it. When
// these fail after a Node upgrade, with a child that prints without end, look at how Node
// now emits the event (ProcessEmit in src/api/hooks.cc) and how a worker waits for its
// output to be read (WritableWorkerStdio in lib/internal/worker/io.js).
// What each of these expects is what Node 22 and 24 printed for the same program.
test('a beforeExit listener that prints is called once, as in a process', async () => {
  const dir = tmp();
  const bye = { code: 0, stdout: 'bye\n', stderr: '' };
  const lines = Array.from({ length: 2000 }, (_, i) => `line ${i}\n`).join('');
  const programs = [
    [`process.on('beforeExit', () => console.log('bye'));`, bye],
    [`process.on('beforeExit', () => console.error('bye'));`, { code: 0, stdout: '', stderr: 'bye\n' }],
    [`process.on('beforeExit', () => { process.stdout.write('b'); process.stdout.write('ye\\n'); });`, bye],
    [`process.on('beforeExit', () => console.log('a')); process.on('beforeExit', () => process.stderr.write('b\\n'));`, { code: 0, stdout: 'a\n', stderr: 'b\n' }],
    // It prints after it has returned: in a promise job, in a tick.
    [`process.on('beforeExit', async () => { await null; await null; await Promise.resolve(); console.log('bye'); });`, bye],
    [`process.on('beforeExit', () => process.nextTick(() => process.nextTick(() => console.log('bye'))));`, bye],
    // The program has printed too, and what an 'exit' listener prints follows.
    [`console.log('main'); process.on('beforeExit', () => console.log('bye'));`, { code: 0, stdout: 'main\nbye\n', stderr: '' }],
    [`process.on('beforeExit', () => console.log('before')); process.on('exit', (code) => console.log('exit', code));`, { code: 0, stdout: 'before\nexit 0\n', stderr: '' }],
    // The exit code is the listener's to read, to set, and to end the child with.
    [`process.exitCode = 3; process.on('beforeExit', (code) => console.log('code', code));`, { code: 3, stdout: 'code 3\n', stderr: '' }],
    [`process.on('beforeExit', () => { console.log('bye'); process.exitCode = 4; });`, { code: 4, stdout: 'bye\n', stderr: '' }],
    [`process.on('beforeExit', () => { console.log('bye'); process.exit(5); });`, { code: 5, stdout: 'bye\n', stderr: '' }],
    // More than the parent reads at once.
    [`process.on('beforeExit', () => { for (let i = 0; i < 2000; i++) console.log('line', i); });`, { code: 0, stdout: lines, stderr: '' }],
  ];
  for (const [code, expected] of programs) {
    for (const args of threeWays(dir, code)) assert.deepEqual(await ran(dir, ...args), expected, `node ${args[0]}, of: ${code}`);
  }
  // More than a pipe holds. A process that prints this to a file is called once, and so
  // is a child here. One that prints it to a pipe is not: Node writes what did not fit
  // later, which is work, and calls the listener again when that is done, without end.
  const much = `process.on('beforeExit', () => console.log('x'.repeat(200000)));`;
  assert.deepEqual(await ran(dir, '-e', much), { code: 0, stdout: `${'x'.repeat(200000)}\n`, stderr: '' });
});

test('a beforeExit listener is called again when it gave the child more to do, as in a process', async () => {
  const dir = tmp();
  const printed = (stdout) => ({ code: 0, stdout, stderr: '' });
  const programs = [
    // A timer, an immediate: the listener is called again when they are done, and prints again.
    [`let n = 0; process.on('beforeExit', () => { n++; console.log('bye', n); if (n === 1) setTimeout(() => console.log('timer'), 20); });`, printed('bye 1\ntimer\nbye 2\n')],
    [`let n = 0; process.on('beforeExit', () => { n++; console.log('bye', n); if (n < 3) setImmediate(() => {}); });`, printed('bye 1\nbye 2\nbye 3\n')],
    [`let n = 0; process.on('beforeExit', async () => { if (n++ >= 2) return; await new Promise((resolve) => setTimeout(resolve, 5)); console.log('after', n); });`, printed('after 1\nafter 2\n')],
    [`let n = 0; process.on('beforeExit', () => { if (n++ < 2) setImmediate(() => console.log('tick', n)); });`, printed('tick 1\ntick 2\n')],
    // A timer that does not keep a process alive gives it nothing to do.
    [`let n = 0; process.on('beforeExit', () => { n++; console.log('pass', n); setTimeout(() => console.log('never'), 1000).unref(); });`, printed('pass 1\n')],
    // One that prints nothing is called as often as before.
    [`let n = 0; process.on('beforeExit', () => { n++; }); process.on('exit', () => console.log('calls', n));`, printed('calls 1\n')],
    [`let n = 0; process.on('beforeExit', () => { n++; if (n < 3) setTimeout(() => {}, 5); }); process.on('exit', () => console.log('calls', n));`, printed('calls 3\n')],
  ];
  for (const [code, expected] of programs) {
    for (const args of threeWays(dir, code)) assert.deepEqual(await ran(dir, ...args), expected, `node ${args[0]}, of: ${code}`);
  }
  // What the stand-in gives a child to wait for: a child of its own, a shell, a thread, a file, its stdin.
  fs.writeFileSync(path.join(dir, 'kid.js'), 'console.log("kid");');
  fs.writeFileSync(path.join(dir, 'thread.js'), 'require("node:worker_threads").parentPort.postMessage("thread");');
  const again = (work) => `let n = 0; process.on('beforeExit', () => { n++; console.log('pass', n); if (n === 1) ${work}; });`;
  const waits = [
    [again(`require('node:child_process').execFile('node', ['kid.js'], (error, stdout) => console.log('got', stdout.trim()))`), 'pass 1\ngot kid\npass 2\n'],
    [again(`require('node:child_process').exec('echo hi', (error, stdout) => console.log('got', stdout.trim()))`), 'pass 1\ngot hi\npass 2\n'],
    [again(`new (require('node:worker_threads').Worker)('./thread.js').on('message', (said) => console.log('got', said))`), 'pass 1\ngot thread\npass 2\n'],
    [again(`require('node:fs').readFile('kid.js', () => console.log('read'))`), 'pass 1\nread\npass 2\n'],
    [again(`process.stdin.on('data', () => {}).on('end', () => console.log('end'))`), 'pass 1\nend\npass 2\n'],
  ];
  for (const [code, stdout] of waits) assert.deepEqual(await ran(dir, '-e', code), printed(stdout), code);
});

test('node children resolve bare relative fs paths against their cwd', async () => {
  const dir = tmp();
  fs.mkdirSync(path.join(dir, 'sub'));
  fs.writeFileSync(path.join(dir, 'f.txt'), 'in-cwd');
  fs.writeFileSync(path.join(dir, 'a'), 'renamed');
  fs.writeFileSync(path.join(dir, '.env'), 'FROM_ENV_FILE=yes\n');
  // The script lives elsewhere, so nothing it reads is relative to its own location.
  const script = path.join(tmp(), 'probe.mjs');
  fs.writeFileSync(script, `
    import fs from 'node:fs';
    import { readFileSync, readdirSync } from 'node:fs';
    import { readFile } from 'node:fs/promises';
    const r = {};
    r.readFileSync = fs.readFileSync('f.txt', 'utf8');
    r.namedImport = readFileSync('f.txt', 'utf8');
    r.readdir = readdirSync('.').sort().join(',');
    r.promises = await readFile('f.txt', 'utf8');
    r.stream = await new Promise((ok) => { let s = ''; fs.createReadStream('f.txt').on('data', (d) => { s += d; }).on('end', () => ok(s)); });
    fs.writeFileSync('out.txt', 'written');
    fs.renameSync('a', 'b');
    fs.symlinkSync('f.txt', 'link');
    r.readlink = fs.readlinkSync('link');
    r.viaLink = fs.readFileSync('link', 'utf8');
    r.realpathNative = fs.realpathSync.native('sub/../f.txt');
    r.exists = [fs.existsSync('f.txt'), fs.existsSync('missing')];
    r.glob = fs.globSync('*.txt').sort().join(',');
    process.chdir('sub');
    r.afterChdir = fs.readFileSync('../f.txt', 'utf8');
    process.loadEnvFile('../.env');
    r.envFile = process.env.FROM_ENV_FILE;
    r.pwd = process.env.PWD;
    console.log(JSON.stringify(r));
  `);
  const { stdout } = await execFile('node', [script], { cwd: dir });
  assert.deepEqual(JSON.parse(stdout), {
    readFileSync: 'in-cwd', namedImport: 'in-cwd', readdir: '.env,a,f.txt,sub', promises: 'in-cwd', stream: 'in-cwd',
    readlink: 'f.txt', viaLink: 'in-cwd', realpathNative: path.join(dir, 'f.txt'), exists: [true, false],
    glob: 'f.txt,out.txt', afterChdir: 'in-cwd', envFile: 'yes', pwd: dir,
  });
  assert.equal(fs.readFileSync(path.join(dir, 'out.txt'), 'utf8'), 'written');
  assert.equal(fs.readFileSync(path.join(dir, 'b'), 'utf8'), 'renamed');
  assert.equal(fs.readlinkSync(path.join(dir, 'link')), 'f.txt');
});

test('missing executables fail with ENOENT like Node', async () => {
  await assert.rejects(execFile('definitely-not-a-command', ['x']), { code: 'ENOENT' });
});

test('exec runs shell pipelines and reports exit codes', async () => {
  const dir = tmp();
  fs.writeFileSync(path.join(dir, 'f.txt'), 'b\na\nc\n');
  const { stdout } = await promisify(cp.exec)('sort f.txt | head -2', { cwd: dir });
  assert.equal(stdout, 'a\nb\n');
  await assert.rejects(promisify(cp.exec)('exit 4', { cwd: dir }), { code: 4 });
});

test('fork has an IPC channel', async () => {
  const dir = tmp();
  fs.writeFileSync(path.join(dir, 'echo.mjs'), 'process.on("message", (m) => { process.send({ echo: m }); process.exit(0); });');
  const child = cp.fork(path.join(dir, 'echo.mjs'));
  child.send('ping');
  const reply = await new Promise((r) => child.on('message', r));
  assert.deepEqual(reply, { echo: 'ping' });
});

/**
 * Fork `script` of `dir` and tell what its parent saw of it, in order, and what
 * it printed. `drive` plays the parent: it is given the child, and `seen` to
 * note what it does. A child still there after 5 s is killed, which shows as
 * ['exit', null, 'SIGTERM'].
 */
function forked(dir, script, drive = () => {}, args = [], options = { silent: true }) {
  return new Promise((resolve) => {
    const child = cp.fork(path.join(dir, script), args, options);
    const seen = [];
    let printed = '';
    for (const stream of [child.stdout, child.stderr]) stream?.on('data', (chunk) => { printed += chunk; });
    child.on('message', (message) => seen.push(['message', message]));
    child.on('disconnect', () => seen.push(['disconnect', child.connected]));
    child.on('exit', (code, signal) => seen.push(['exit', code, signal]));
    const timer = setTimeout(() => child.kill(), 5000);
    child.on('close', () => { clearTimeout(timer); resolve({ seen, printed }); });
    drive(child, seen);
  });
}
const ended = [['disconnect', false], ['exit', 0, null]];

// What each of these expects is what Node 22 and 24 did with the same parent and child.
test('a forked child that listens for nothing ends when its work is done', async () => {
  const dir = tmp();
  fs.writeFileSync(path.join(dir, 'plain.js'), 'console.log(process.argv.slice(2).join(), typeof process.send, typeof process.disconnect, process.connected, typeof process.channel);');
  assert.deepEqual(await forked(dir, 'plain.js', undefined, ['a', 'b']), { seen: ended, printed: 'a,b function function true object\n' });
  // What it sent on its way out arrives.
  fs.writeFileSync(path.join(dir, 'sends.js'), 'process.send({ hi: 1 }); process.send({ hi: 2 }, () => console.log("sent"));');
  assert.deepEqual(await forked(dir, 'sends.js'), { seen: [['message', { hi: 1 }], ['message', { hi: 2 }], ...ended], printed: 'sent\n' });
});

test('a forked child stays while it listens on the channel, until the channel closes or it stops listening', async () => {
  const dir = tmp();
  // The child closes the channel.
  fs.writeFileSync(path.join(dir, 'replies.js'), 'process.on("message", (m) => { process.send({ got: m.n * 2 }); process.disconnect(); });');
  assert.deepEqual(await forked(dir, 'replies.js', (child) => child.send({ n: 21 })), { seen: [['message', { got: 42 }], ...ended], printed: '' });
  // Its parent does.
  fs.writeFileSync(path.join(dir, 'listens.js'), 'process.on("message", (m) => process.send(m + 1)); process.on("disconnect", () => console.log("closed", process.connected));');
  assert.deepEqual(await forked(dir, 'listens.js', (child) => { child.on('message', () => child.disconnect()); child.send(1); }), { seen: [['message', 2], ...ended], printed: 'closed false\n' });
  // The parent has said everything, and closes it at once: what it sent still arrives.
  fs.writeFileSync(path.join(dir, 'hears.js'), 'process.on("message", (m) => console.log("got", m));');
  assert.deepEqual(await forked(dir, 'hears.js', (child) => { child.send(1); child.send(2, () => child.disconnect()); }), { seen: ended, printed: 'got 1\ngot 2\n' });
  // Its only listener goes.
  fs.writeFileSync(path.join(dir, 'once.js'), 'process.once("message", (m) => console.log("got", m));');
  assert.deepEqual(await forked(dir, 'once.js', (child) => child.send('x')), { seen: ended, printed: 'got x\n' });
  // The parent kills it.
  assert.deepEqual(await forked(dir, 'listens.js', (child) => { child.on('message', () => child.kill()); child.send(1); }), { seen: [['message', 2], ['disconnect', false], ['exit', null, 'SIGTERM']], printed: '' });
});

test('process.channel holds a forked child, or lets it go, whatever is listening', async () => {
  const dir = tmp();
  fs.writeFileSync(path.join(dir, 'held.js'), 'process.channel.ref(); process.send("ready");');
  const waited = (child, seen) => child.on('message', () => setTimeout(() => { seen.push('the parent closes the channel'); child.disconnect(); }, 100));
  assert.deepEqual((await forked(dir, 'held.js', waited)).seen, [['message', 'ready'], 'the parent closes the channel', ...ended]);
  fs.writeFileSync(path.join(dir, 'let-go.js'), 'process.on("message", () => {}); process.channel.unref();');
  assert.deepEqual((await forked(dir, 'let-go.js')).seen, ended);
});

test('a forked child and its parent are told when they use a channel that is closed', async () => {
  const dir = tmp();
  fs.writeFileSync(path.join(dir, 'after.js'), `
    process.on('message', () => {
      process.disconnect();
      console.log(process.connected, process.channel);
      console.log(process.send('late', (error) => console.log('send:', error.code)));
      try { process.disconnect(); } catch (error) { console.log('disconnect:', error.code); }
    });
  `);
  const told = [];
  const { seen, printed } = await forked(dir, 'after.js', (child) => {
    child.on('disconnect', () => {
      told.push(child.send('too late', (error) => told.push(error.code)));
      try { child.disconnect(); } catch (error) { told.push(error.code); }
    });
    child.send('go');
  });
  assert.deepEqual(seen, ended);
  assert.equal(printed, 'false null\nfalse\ndisconnect: ERR_IPC_DISCONNECTED\nsend: ERR_IPC_CHANNEL_CLOSED\n');
  assert.deepEqual(told, [false, 'ERR_IPC_DISCONNECTED', 'ERR_IPC_CHANNEL_CLOSED']);
});

test("a child that waits for its stdin, or on fork's channel, gets its beforeExit when that is over, once", async () => {
  const dir = tmp();
  // Its stdin ends a while after it has nothing else to do.
  const reads = cp.spawn('node', ['-e', `let read = ''; process.stdin.on('data', (chunk) => { read += chunk; }).on('end', () => console.log('end', read.trim().split('\\n').join(' '))); process.on('beforeExit', () => console.log('bye'));`], { cwd: dir });
  reads.stdin.write('one\n');
  setTimeout(() => reads.stdin.end('two\n'), 200);
  assert.deepEqual(await ends(reads), { code: 0, stdout: 'end one two\nbye\n', stderr: '' });
  // Its parent closes the channel it listens on, a while after its reply.
  const told = ({ seen, printed }) => ({ seen, printed: start(printed) });
  fs.writeFileSync(path.join(dir, 'listens.js'), `process.on('message', (m) => process.send(m + 1)); process.on('beforeExit', () => console.log('bye'));`);
  const waited = (child, seen) => { child.on('message', () => setTimeout(() => { seen.push('the parent closes the channel'); child.disconnect(); }, 200)); child.send(1); };
  assert.deepEqual(told(await forked(dir, 'listens.js', waited)), { seen: [['message', 2], 'the parent closes the channel', ...ended], printed: 'bye\n' });
  // It closes the channel itself.
  fs.writeFileSync(path.join(dir, 'replies.js'), `process.on('message', (m) => { process.send(m * 2); process.disconnect(); }); process.on('disconnect', () => console.log('closed')); process.on('beforeExit', () => console.log('bye'));`);
  assert.deepEqual(told(await forked(dir, 'replies.js', (child) => child.send(21))), { seen: [['message', 42], ...ended], printed: 'closed\nbye\n' });
});

// The options of the child's own `node`: fork passes on the execArgv it is given.
// What each of these expects is what Node 22 and 24 did with the same call. There a
// child's 'exit' can come before the 'disconnect' of its channel, so that is left out.
const said = ({ seen }) => seen.filter(([what]) => what !== 'disconnect');

test('fork starts the child with the execArgv it is given, ahead of the script and its arguments', async () => {
  const dir = tmp();
  fs.writeFileSync(path.join(dir, 'pre.cjs'), 'globalThis.early = ["cjs"];');
  fs.writeFileSync(path.join(dir, 'pre.mjs'), 'globalThis.early.push("mjs");');
  fs.writeFileSync(path.join(dir, 'shows.js'), 'process.send({ early: globalThis.early ?? null, args: process.argv.slice(2) });');
  const shown = async (execArgv, args) => said(await forked(dir, 'shows.js', undefined, args, { silent: true, cwd: dir, execArgv }));
  // Its preloads run before it. What follows the script is the script's.
  assert.deepEqual(await shown(['-r', './pre.cjs', '--import', './pre.mjs'], ['a', '-r']), [['message', { early: ['cjs', 'mjs'], args: ['a', '-r'] }], ['exit', 0, null]]);
  assert.deepEqual(await shown([], []), [['message', { early: null, args: [] }], ['exit', 0, null]]);
});

/** What reaches our own stdout and stderr while `run` runs, of the lines `ours` matches; those are kept out of the test's output. */
async function reachesOurs(ours, run) {
  const seen = { stdout: '', stderr: '' };
  const originals = { stdout: process.stdout.write, stderr: process.stderr.write };
  for (const name of ['stdout', 'stderr']) {
    process[name].write = function (chunk, ...rest) {
      const text = Buffer.from(chunk).toString();
      if (!ours.test(text)) return originals[name].call(this, chunk, ...rest);
      seen[name] += text;
      return true;
    };
  }
  try { await run(); } finally { for (const name of ['stdout', 'stderr']) process[name].write = originals[name]; }
  return seen;
}

test('a child forked as DS Bot forks its scripts, a heap cap in execArgv and no stdio but the channel, talks with its parent', async () => {
  const dir = tmp();
  fs.writeFileSync(path.join(dir, 'script.js'), 'console.log("script out"); console.error("script err"); process.on("message", (m) => { process.send({ type: "done", answer: String(m.n * 2) }); process.disconnect(); });');
  const options = { execArgv: ['--max-old-space-size=128'], env: { ...process.env }, stdio: ['ignore', 'ignore', 'ignore', 'ipc'], serialization: 'json', windowsHide: true };
  const talks = async (given) => assert.deepEqual(said(await forked(dir, 'script.js', (child) => child.send({ type: 'run', n: 21 }), [], given)), [['message', { type: 'done', answer: '42' }], ['exit', 0, null]]);
  // What the script prints is dropped: it is not ours to print. Forked with no stdio, it would print where we do.
  assert.deepEqual(await reachesOurs(/^script /, () => talks(options)), { stdout: '', stderr: '' });
  assert.deepEqual(await reachesOurs(/^script /, () => talks({ execArgv: options.execArgv })), { stdout: 'script out\n', stderr: 'script err\n' });
});

// fork() and the stdio it is given. A parent forks a child that reads its stdin to the end, then writes
// a line to its stdout and a line to its stderr, and the parent tells what it has of the child: for each
// entry of the child's stdio a stream or null, what it read from those streams, what the child read, how
// the child ended, and what is in the files it opened for the child. What else the parent prints is what
// the child wrote to the streams it inherited. A "$name" in the options stands for what JSON cannot carry:
// the parent's own stream of that name, or a file of that name opened for the child.
const FORK_CHILD = `
  let read = '';
  process.stdin.on('data', (chunk) => { read += chunk; }).on('end', () => {
    process.stdout.write('child out\\n');
    process.stderr.write('child err\\n');
    process.send({ read });
  });
`;
const FORK_PARENT = `
  const fs = require('node:fs');
  const path = require('node:path');
  const { fork } = require('node:child_process');
  const options = JSON.parse(process.argv[2]);
  const files = [];
  const named = (entry) => {
    if (entry === '$stdout' || entry === '$stderr') return process[entry.slice(1)];
    if (typeof entry !== 'string' || !entry.startsWith('$')) return entry;
    files.push(entry.slice(1));
    return fs.openSync(entry.slice(1), 'a');
  };
  if (Array.isArray(options.stdio)) options.stdio = options.stdio.map(named);
  const tell = (told) => process.stdout.write('told ' + JSON.stringify(told) + '\\n');
  let child;
  try { child = fork(path.join(__dirname, 'child.js'), [], options); } catch (error) { tell({ threw: [error.name, error.code, error.message] }); }
  if (child) {
    const told = { streams: [child.stdin, child.stdout, child.stderr, ...child.stdio.slice(3)].map((stream) => (stream ? 'stream' : stream)), stdout: '', stderr: '' };
    child.stdout?.on('data', (chunk) => { told.stdout += chunk; });
    child.stderr?.on('data', (chunk) => { told.stderr += chunk; });
    child.on('message', (message) => { told.read = message.read; });
    child.on('exit', (code, signal) => { told.exit = signal ?? code; });
    const timer = setTimeout(() => child.kill(), 5000);
    child.on('close', () => { clearTimeout(timer); tell({ ...told, files: files.map((file) => fs.readFileSync(file, 'utf8')) }); });
    child.stdin?.end('typed\\n');
  }
`;
/** What the parent of `dir` told of the child it forked with `options`, and in `ours` what else came out of the parent's stdout and stderr. */
function forks(dir, options) {
  return new Promise((resolve) => {
    const parent = cp.spawn(process.execPath, [path.join(dir, 'parent.js'), JSON.stringify(options)], { cwd: fs.mkdtempSync(path.join(dir, 'run-')), stdio: ['ignore', 'pipe', 'pipe'] });
    const printed = { stdout: '', stderr: '' };
    for (const name of ['stdout', 'stderr']) parent[name].on('data', (chunk) => { printed[name] += chunk; });
    parent.on('close', () => {
      const told = /^told (.*)\n/m.exec(printed.stdout);
      resolve({ ...(told ? JSON.parse(told[1]) : {}), ours: [printed.stdout.replace(/^told .*\n/m, ''), printed.stderr] });
    });
  });
}
// What each of these expects is what Node 22 and 24 told of the same fork.
const piped = { streams: ['stream', 'stream', 'stream', null], stdout: 'child out\n', stderr: 'child err\n', read: 'typed\n', exit: 0, files: [], ours: ['', ''] };
const inherited = { streams: [null, null, null, null], stdout: '', stderr: '', read: '', exit: 0, files: [], ours: ['child out\n', 'child err\n'] };
const dropped = { ...inherited, ours: ['', ''] };
const crossed = { ...inherited, ours: ['child err\n', 'child out\n'] };
const noChannel = { threw: ['Error', 'ERR_CHILD_PROCESS_IPC_REQUIRED', "Forked processes must have an IPC channel, missing value 'ipc' in options.stdio"], ours: ['', ''] };
const FORK_STDIO = [
  // One word, for all three.
  [{ stdio: 'pipe' }, piped],
  [{ stdio: 'overlapped' }, piped],
  [{ stdio: 'ignore' }, dropped],
  [{ stdio: 'inherit' }, inherited],
  // Given a stdio, `silent` says nothing.
  [{ stdio: 'inherit', silent: true }, inherited],
  [{ stdio: 'ignore', silent: true }, dropped],
  [{ stdio: 'pipe', silent: false }, piped],
  // An array: its first three are the streams, and 'ipc' asks for the channel.
  [{ stdio: ['pipe', 'pipe', 'pipe', 'ipc'] }, piped],
  [{ stdio: [null, null, null, 'ipc'] }, piped],
  [{ stdio: ['ignore', 'ignore', 'ignore', 'ipc'] }, dropped],
  [{ stdio: ['inherit', 'inherit', 'inherit', 'ipc'] }, inherited],
  [{ stdio: [0, 1, 2, 'ipc'] }, inherited],
  [{ stdio: ['ignore', 'pipe', 'inherit', 'ipc'] }, { ...dropped, streams: [null, 'stream', null, null], stdout: 'child out\n', ours: ['', 'child err\n'] }],
  [{ stdio: ['pipe', 'inherit', 'pipe', 'ipc'] }, { ...piped, streams: ['stream', null, 'stream', null], stdout: '', ours: ['child out\n', ''] }],
  // The parent's own, each given the other's place.
  [{ stdio: ['ignore', 2, 1, 'ipc'] }, crossed],
  [{ stdio: ['ignore', '$stderr', '$stdout', 'ipc'] }, crossed],
  // Files the parent opened.
  [{ stdio: ['ignore', '$out.txt', '$err.txt', 'ipc'] }, { ...dropped, files: ['child out\n', 'child err\n'] }],
  // Neither a word nor an array: piped when `silent`, else the parent's own.
  [{}, inherited],
  [{ silent: false }, inherited],
  [{ silent: true }, piped],
  [{ stdio: null, silent: true }, piped],
  [{ stdio: 5 }, inherited],
  // An array that asks for no channel, and a word that is none of the four.
  [{ stdio: ['pipe', 'pipe', 'pipe'] }, noChannel],
  [{ stdio: ['ignore', 'ignore', 'ignore'], silent: true }, noChannel],
  [{ stdio: [] }, noChannel],
  [{ stdio: 'bogus' }, { threw: ['TypeError', 'ERR_INVALID_ARG_VALUE', "The argument 'stdio' is invalid. Received 'bogus'"], ours: ['', ''] }],
  [{ stdio: '' }, { threw: ['TypeError', 'ERR_INVALID_ARG_VALUE', "The argument 'stdio' is invalid. Received ''"], ours: ['', ''] }],
];

test('fork gives its child the stdin, stdout and stderr that the stdio it is given names', async () => {
  const dir = tmp();
  fs.writeFileSync(path.join(dir, 'parent.js'), FORK_PARENT);
  fs.writeFileSync(path.join(dir, 'child.js'), FORK_CHILD);
  const told = [];
  // A few at a time: each is two children.
  for (let i = 0; i < FORK_STDIO.length; i += 6) told.push(...await Promise.all(FORK_STDIO.slice(i, i + 6).map(([options]) => forks(dir, options))));
  assert.deepEqual(Object.fromEntries(FORK_STDIO.map(([options], i) => [JSON.stringify(options), told[i]])), Object.fromEntries(FORK_STDIO.map(([options, expected]) => [JSON.stringify(options), expected])));
});

// The arguments, the options and the callback of each function, left out or given as undefined or null. A
// caller makes every such call of one function, and tells of each what the child said it was given (its
// arguments, its working directory, a variable of its environment), which of the child's streams the caller
// has, and what kind of output it was handed: by the callback, by the promise or on return. A call is named
// by what follows the file in it: A the arguments ['one', 'two'], O the options (the directory 'there', MARK
// in the environment, and one of the function's own: a stdio without stdin, or an encoding that is not its
// default), C the callback, U undefined, N null. 'promised' is execFile through util.promisify.
const ARRANGED_CHILD = `#!/usr/bin/env node
  const said = { args: process.argv.slice(2), cwd: require('node:path').basename(process.cwd()), mark: process.env.MARK ?? null };
  if (process.send) process.send(said); else process.stdout.write(JSON.stringify(said));
`;
const ARRANGED_CALLER = `
  const cp = require('node:child_process');
  const path = require('node:path');
  const util = require('node:util');
  const [fn, ...shapes] = process.argv.slice(2);
  const show = path.join(__dirname, 'show.js');
  const own = { spawn: { stdio: ['ignore', 'pipe', 'pipe'] }, fork: { stdio: ['ignore', 'pipe', 'pipe', 'ipc'] }, spawnSync: { encoding: 'utf8' }, execFileSync: { encoding: 'utf8' }, execSync: { encoding: 'utf8' } }[fn] ?? { encoding: 'buffer' };
  const options = { cwd: path.join(__dirname, 'there'), env: { ...process.env, MARK: 'set' }, ...own };
  // exec and execSync take a command line: the arguments are in it.
  const first = fn === 'exec' || fn === 'execSync' ? JSON.stringify(show) + ' one two' : show;
  const call = (shape) => new Promise((resolve) => {
    const told = {};
    const tell = () => resolve([shape, told]);
    const handed = (output) => Object.assign(told, JSON.parse(String(output)), { handed: Buffer.isBuffer(output) ? 'buffer' : typeof output });
    const given = [...shape].map((letter) => ({ A: ['one', 'two'], O: options, C: (error, stdout) => handed(stdout), U: undefined, N: null })[letter]);
    // A call that never tells its caller how it went is told of as it stands.
    setTimeout(tell, 4000).unref();
    if (fn.endsWith('Sync')) {
      const result = cp[fn](first, ...given);
      handed(fn === 'spawnSync' ? result.stdout : result);
      return tell();
    }
    if (fn === 'promised') return util.promisify(cp.execFile)(first, ...given).then(({ stdout }) => { handed(stdout); tell(); });
    const child = cp[fn](first, ...given);
    told.streams = [child.stdin, child.stdout, child.stderr].map((stream) => (stream ? 'stream' : stream));
    let out = '';
    child.stdout?.on('data', (chunk) => { out += chunk; });
    child.on('message', (message) => Object.assign(told, message));
    child.on('close', () => { if (out && !told.handed) Object.assign(told, JSON.parse(out)); setImmediate(tell); });
  });
  Promise.all(shapes.map(call)).then((all) => { process.stdout.write('told ' + JSON.stringify(all) + '\\n'); process.exit(0); });
`;
/** What the caller of `dir` tells of the calls of `fn` that `shapes` name. */
function arranged(dir, fn, shapes) {
  return new Promise((resolve) => {
    const caller = cp.spawn(process.execPath, [path.join(dir, 'caller.js'), fn, ...shapes], { cwd: path.join(dir, 'here'), stdio: ['ignore', 'pipe', 'inherit'] });
    let printed = '';
    caller.stdout.on('data', (chunk) => { printed += chunk; });
    caller.on('close', () => resolve(Object.fromEntries(JSON.parse(/^told (.*)$/m.exec(printed)?.[1] ?? '[]'))));
  });
}
// The calls Node 22 and 24 take without complaint, leaving aside two of one thing (an options after an options).
const ARRANGED = {
  spawn: ['', 'A', 'O', 'AO', 'U', 'N', 'UO', 'NO', 'AU', 'UU', 'NU', 'OU'],
  fork: ['', 'A', 'O', 'AO', 'U', 'N', 'UO', 'NO', 'AU', 'AN', 'UU', 'UN', 'NU', 'NN', 'OU'],
  execFile: ['', 'C', 'A', 'AC', 'O', 'OC', 'AO', 'AOC', 'U', 'N', 'UC', 'NC', 'UO', 'NO', 'UOC', 'NOC', 'UUC', 'UNC', 'NUC', 'NNC', 'AUC', 'ANC', 'AU', 'UU'],
  promised: ['', 'A', 'O', 'AO', 'U', 'N', 'UO', 'NO', 'UU', 'NN', 'AU', 'AN'],
  exec: ['', 'C', 'O', 'OC', 'U', 'N', 'UC', 'NC'],
  spawnSync: ['', 'A', 'O', 'AO', 'U', 'N', 'UO', 'NO', 'AU', 'UU', 'OU'],
  execFileSync: ['', 'A', 'O', 'AO', 'U', 'N', 'UO', 'NO', 'AU', 'AN', 'UU', 'NN', 'OU'],
  execSync: ['', 'O', 'U', 'N'],
};
/** What Node 22 and 24 tell of every one of them: what a call is given counts, wherever undefined and null stand in it. */
function arrangedAs(fn, shape) {
  const [args, options, callback] = [...'AOC'].map((letter) => shape.includes(letter));
  const told = { args: args || fn === 'exec' || fn === 'execSync' ? ['one', 'two'] : [], cwd: options ? 'there' : 'here', mark: options ? 'set' : null };
  // The child's stdin, stdout and stderr: spawn pipes them and fork gives the caller's own, unless the options say; execFile and exec pipe them.
  if (fn === 'spawn') told.streams = options ? [null, 'stream', 'stream'] : ['stream', 'stream', 'stream'];
  if (fn === 'fork') told.streams = options ? [null, 'stream', 'stream'] : [null, null, null];
  if (fn === 'execFile' || fn === 'exec') told.streams = ['stream', 'stream', 'stream'];
  // The output is handed over in the encoding the options name: text unless they say, and bytes from the synchronous ones.
  if (callback || fn === 'promised') told.handed = options ? 'buffer' : 'string';
  if (fn.endsWith('Sync')) told.handed = options ? 'string' : 'buffer';
  return told;
}

test('arguments and options that are left out, undefined or null leave what else a call is given where Node reads it', async () => {
  const dir = tmp();
  for (const name of ['here', 'there']) fs.mkdirSync(path.join(dir, name));
  fs.writeFileSync(path.join(dir, 'show.js'), ARRANGED_CHILD, { mode: 0o755 });
  fs.writeFileSync(path.join(dir, 'caller.js'), ARRANGED_CALLER);
  const told = await Promise.all(Object.entries(ARRANGED).map(([fn, shapes]) => arranged(dir, fn, shapes)));
  const named = (fn, shape) => `${fn}(${['file', ...shape].join(', ')})`;
  assert.deepEqual(
    Object.fromEntries(Object.entries(ARRANGED).flatMap(([fn, shapes], i) => shapes.map((shape) => [named(fn, shape), told[i][shape]]))),
    Object.fromEntries(Object.entries(ARRANGED).flatMap(([fn, shapes]) => shapes.map((shape) => [named(fn, shape), arrangedAs(fn, shape)]))),
  );
});

// spawn() and the channel an 'ipc' among its stdio asks for. A parent spawns a command and tells what it has of a
// channel, the child's streams, what it heard from the child and how the child ended. To the script it says 'hello',
// and 'bye' once that is answered; the script answers what it hears and closes the channel on 'bye'. The script says
// on its stdout what it has of a channel, and on its stderr that the channel has closed. A child that prints 'later'
// is noted among what was heard, where that came. In a command, $node is Node's own path and $echo the script; in
// what is told, VERSION is Node's version.
const IPC_CHILD = `#!/usr/bin/env node
  process.stdout.write('child ' + typeof process.send + ' ' + process.connected + '\\n');
  process.on('message', (message) => {
    process.send({ echo: message });
    if (message === 'bye') process.disconnect();
  });
  process.on('disconnect', () => process.stderr.write('child disconnected\\n'));
`;
const IPC_PARENT = `
  const cp = require('node:child_process');
  const path = require('node:path');
  const [command, options] = JSON.parse(process.argv[2]);
  const [file, ...args] = command.map((word) => word.replace('$node', process.execPath).replace('$echo', path.join(__dirname, 'echo.js')));
  const child = options.shell ? cp.spawn(file, options) : cp.spawn(file, args, options);
  const told = { has: { send: typeof child.send, disconnect: typeof child.disconnect, connected: child.connected }, streams: child.stdio.map((stream) => (stream ? 'stream' : stream)), seen: [], out: '', err: '' };
  child.stdout?.on('data', (chunk) => { told.out += chunk; if (String(chunk).includes('later')) told.seen.push(['later']); });
  child.stderr?.on('data', (chunk) => { told.err += chunk; });
  child.on('message', (message) => { told.seen.push(['message', message]); if (message.echo === 'hello') child.send('bye'); });
  child.on('disconnect', () => told.seen.push(['disconnect', child.connected]));
  child.on('error', (error) => told.seen.push(['error', error.code]));
  child.on('exit', (code, signal) => told.seen.push(['exit', signal ?? code]));
  const timer = setTimeout(() => child.kill(), 5000);
  child.on('close', () => { clearTimeout(timer); process.stdout.write('told ' + JSON.stringify(told).replace(process.version, 'VERSION') + '\\n'); });
  if (child.send && process.argv[2].includes('$echo')) child.send('hello');
  child.stdin?.end();
`;
/** What the parent of `dir` told of the `command` it spawned with `options`, and in `ours` what else came out of the parent's stdout and stderr. */
function spawned(dir, command, options) {
  return new Promise((resolve) => {
    const parent = cp.spawn(process.execPath, [path.join(dir, 'parent.js'), JSON.stringify([command, options])], { cwd: dir, stdio: ['ignore', 'pipe', 'pipe'] });
    const printed = { stdout: '', stderr: '' };
    for (const name of ['stdout', 'stderr']) parent[name].on('data', (chunk) => { printed[name] += chunk; });
    parent.on('close', () => {
      const told = /^told (.*)\n/m.exec(printed.stdout);
      resolve({ ...(told ? JSON.parse(told[1]) : {}), ours: [printed.stdout.replace(/^told .*\n/m, ''), printed.stderr] });
    });
  });
}
function ipcProject() {
  const dir = tmp();
  fs.writeFileSync(path.join(dir, 'parent.js'), IPC_PARENT);
  fs.writeFileSync(path.join(dir, 'echo.js'), IPC_CHILD, { mode: 0o755 });
  return dir;
}
// What each of these expects is what Node 22 and 24 told of the same spawn.
const andChannel = ['pipe', 'pipe', 'pipe', 'ipc'];
const talking = { has: { send: 'function', disconnect: 'function', connected: true }, streams: ['stream', 'stream', 'stream', null], seen: [['message', { echo: 'hello' }], ['message', { echo: 'bye' }], ['disconnect', false], ['exit', 0]], out: 'child function true\n', err: 'child disconnected\n', ours: ['', ''] };
const alone = { has: { send: 'undefined', disconnect: 'undefined', connected: false }, streams: ['stream', 'stream', 'stream'], seen: [['exit', 0]], out: 'child undefined undefined\n', err: '', ours: ['', ''] };
const SPAWN_IPC = [
  // Node under its own path: the channel beside the three streams, whatever they are, in the place of the first, or further on.
  [['$node', '$echo'], { stdio: andChannel }, talking],
  [['$node', '$echo'], { stdio: ['ignore', 'ignore', 'ignore', 'ipc'] }, { ...talking, streams: [null, null, null, null], out: '', err: '' }],
  [['$node', '$echo'], { stdio: ['ignore', 'inherit', 'inherit', 'ipc'] }, { ...talking, streams: [null, null, null, null], out: '', err: '', ours: ['child function true\n', 'child disconnected\n'] }],
  [['$node', '$echo'], { stdio: ['ipc', 'pipe', 'pipe'] }, { ...talking, streams: [null, 'stream', 'stream'] }],
  [['$node', '$echo'], { stdio: ['pipe', 'pipe', 'pipe', 'ignore', 'ipc'] }, { ...talking, streams: ['stream', 'stream', 'stream', null, null] }],
  // Node by its name, a script whose first line names it, a command line for a shell.
  [['node', '$echo'], { stdio: andChannel }, talking],
  [['$echo'], { stdio: andChannel }, talking],
  [['node $echo'], { stdio: andChannel, shell: true }, talking],
  // Code on the command line, and a child that is done before it has a use for the channel.
  [['$node', '-e', 'process.send({ from: "the code" })'], { stdio: andChannel }, { ...talking, seen: [['message', { from: 'the code' }], ['disconnect', false], ['exit', 0]], out: '', err: '' }],
  [['$node', '--version'], { stdio: andChannel }, { ...talking, seen: [['disconnect', false], ['exit', 0]], out: 'VERSION\n', err: '' }],
  // A child that closes the channel and goes on: the parent hears of it then, not when the child ends.
  [['$node', '-e', 'process.disconnect(); setTimeout(() => console.log("later"), 300)'], { stdio: andChannel }, { ...talking, seen: [['disconnect', false], ['later'], ['exit', 0]], out: 'later\n', err: '' }],
  // No 'ipc' asks for none.
  [['$node', '$echo'], { stdio: 'pipe' }, alone],
  [['$node', '$echo'], { stdio: ['pipe', 'pipe', 'pipe'] }, alone],
  [['$node', '$echo'], {}, alone],
];

test("spawn gives a child that is Node the channel an 'ipc' among its stdio asks for, as fork does", async () => {
  const dir = ipcProject();
  const told = [];
  // A few at a time: each is two children.
  for (let i = 0; i < SPAWN_IPC.length; i += 6) told.push(...await Promise.all(SPAWN_IPC.slice(i, i + 6).map(([command, options]) => spawned(dir, command, options))));
  const named = ([command, options]) => `${command.join(' ')} ${JSON.stringify(options)}`;
  assert.deepEqual(Object.fromEntries(SPAWN_IPC.map((row, i) => [named(row), told[i]])), Object.fromEntries(SPAWN_IPC.map((row) => [named(row), row[2]])));
});

test("a command that is not Node has no channel, whatever its stdio asks for", async () => {
  const dir = ipcProject();
  // In Node the parent has its end of one to these too, which nothing answers. Here what the shell serves, and what is not found, has none.
  const none = { has: { send: 'undefined', disconnect: 'undefined', connected: false }, streams: ['stream', 'stream', 'stream', null], ours: ['', ''] };
  assert.deepEqual(await spawned(dir, ['sh', '-c', 'echo hi; echo oops >&2'], { stdio: andChannel }), { ...none, seen: [['exit', 0]], out: 'hi\n', err: 'oops\n' });
  assert.deepEqual(await spawned(dir, ['/nonexistent/program'], { stdio: andChannel }), { ...none, seen: [['error', 'ENOENT']], out: '', err: '' });
});

// execFile() and exec() and the options they are given. Node's hand spawn none of a stdio: the child's stdin, stdout
// and stderr are pipes whatever it says, what the child writes is what the callback is handed, and an 'ipc' in it
// gets no channel. A caller makes its call once with each of the options it is given and tells, each time, what it
// has of the child's streams and of a channel, whether the call failed, what it was handed and how the child ended.
// To the child's stdin it writes 'typed'. The script says on its stdout what it has of a channel and what it read,
// and 'err' on its stderr; the line for the shell repeats what it read and says 'err' too. $file in a stdio is a file
// the caller opened, and what the file holds afterwards is told. After each call the caller prints a line on its own
// stdout and stderr, so that what a child wrote there is seen with its call. A `signal` among the options stands for
// one that aborts when the child, then a script that goes on for two seconds, has printed its first line.
const HANDED_CHILD = `
  let typed = '';
  process.stdin.on('data', (chunk) => { typed += chunk; }).on('end', () => {
    process.stdout.write('out ' + typeof process.send + ' ' + typed + '\\n');
    process.stderr.write('err\\n');
  });
`;
const HANDED_LASTING = `
  process.stdout.write('started\\n');
  setTimeout(() => process.stdout.write('finished\\n'), 2000);
`;
const HANDED_CALLER = `
  const cp = require('node:child_process');
  const fs = require('node:fs');
  const path = require('node:path');
  const util = require('node:util');
  const [way, each] = JSON.parse(process.argv[2]);
  const log = path.join(__dirname, way.replace(/\\W/g, '-') + '.txt');
  const call = (given) => new Promise((resolve) => {
    const options = { ...given };
    const fd = String(given.stdio).includes('$file') ? fs.openSync(log, 'w') : undefined;
    if (fd !== undefined) options.stdio = given.stdio.map((entry) => (entry === '$file' ? fd : entry));
    const abort = new AbortController();
    if (given.signal) options.signal = abort.signal;
    const script = path.join(__dirname, given.signal ? 'lasting.js' : 'show.js');
    let handed;
    let ended;
    let timer;
    const tell = () => {
      if (!handed || !ended) return;
      clearTimeout(timer);
      const file = fd === undefined ? {} : (fs.closeSync(fd), { file: fs.readFileSync(log, 'utf8') });
      resolve({ streams, has, ...handed, ended, ...file });
    };
    const done = (error, stdout, stderr) => { handed = { failed: Boolean(error), stdout, stderr }; tell(); };
    const promised = (fn, ...args) => {
      const promise = util.promisify(fn)(...args);
      promise.then(({ stdout, stderr }) => done(null, stdout, stderr), (error) => done(error, error.stdout, error.stderr));
      return promise.child;
    };
    const child = {
      'execFile': () => cp.execFile(process.execPath, [script], options, done),
      'execFile, promisified': () => promised(cp.execFile, process.execPath, [script], options),
      'exec': () => cp.exec('node ' + JSON.stringify(script), options, done),
      'exec of a line for the shell': () => cp.exec('cat; echo err >&2', options, done),
      'exec of a line for the shell, promisified': () => promised(cp.exec, 'cat; echo err >&2', options),
    }[way]();
    const streams = child.stdio.map((stream) => (stream ? 'stream' : stream));
    const has = { send: typeof child.send, connected: child.connected };
    timer = setTimeout(() => { handed ??= { failed: 'never handed' }; ended ??= 'never ended'; tell(); }, 5000);
    child.on('close', (code, signal) => { ended = [code, signal]; tell(); });
    if (given.signal) child.stdout?.once('data', () => abort.abort());
    else child.stdin?.end('typed');
  });
  (async () => {
    for (const given of each) {
      const told = await call(given);
      process.stderr.write('\\n--\\n');
      process.stdout.write('\\n-- ' + JSON.stringify(told) + '\\n');
    }
  })();
`;
/** What the caller of `dir` told of the call it made in `way` with each of the options in `each`, and in `ours` what else came out of its own stdout and stderr with that call. */
function handed(dir, way, each) {
  return new Promise((resolve) => {
    const caller = cp.spawn(process.execPath, [path.join(dir, 'caller.js'), JSON.stringify([way, each])], { cwd: dir, stdio: ['ignore', 'pipe', 'pipe'] });
    const printed = { stdout: '', stderr: '' };
    for (const name of ['stdout', 'stderr']) caller[name].on('data', (chunk) => { printed[name] += chunk; });
    caller.on('close', () => {
      const out = printed.stdout.split(/\n-- (.*)\n/);
      const err = printed.stderr.split('\n--\n');
      resolve(each.map((given, i) => ({ ...JSON.parse(out[2 * i + 1] ?? '{}'), ours: [out[2 * i], err[i]] })));
    });
  });
}
function handedProject() {
  const dir = tmp();
  fs.writeFileSync(path.join(dir, 'caller.js'), HANDED_CALLER);
  fs.writeFileSync(path.join(dir, 'show.js'), HANDED_CHILD);
  fs.writeFileSync(path.join(dir, 'lasting.js'), HANDED_LASTING);
  return dir;
}
// What these expect is what Node 22 and 24 told of the same calls: with any stdio, what they tell with none.
const threePipes = { streams: ['stream', 'stream', 'stream'], has: { send: 'undefined', connected: false }, failed: false, stderr: 'err\n', ended: [0, null], ours: ['', ''] };
const HANDED_WAYS = {
  execFile: { ...threePipes, stdout: 'out undefined typed\n' },
  'execFile, promisified': { ...threePipes, stdout: 'out undefined typed\n' },
  exec: { ...threePipes, stdout: 'out undefined typed\n' },
  'exec of a line for the shell': { ...threePipes, stdout: 'typed' },
  'exec of a line for the shell, promisified': { ...threePipes, stdout: 'typed' },
};
const UNREAD_STDIO = [
  // The words spawn knows, and one it does not.
  'inherit', 'ignore', 'pipe', 'no such word',
  // Each of the three by itself: none, the caller's own by its name and by its number, a file the caller opened.
  ['ignore', 'inherit', 'inherit'], ['ignore', 'pipe', 'pipe'], ['pipe', 'ignore', 'ignore'], [0, 1, 2], ['pipe', '$file', '$file'],
  // An 'ipc', which gets a spawn its channel.
  ['pipe', 'pipe', 'pipe', 'ipc'], ['ipc', 'pipe', 'pipe'],
];

test("execFile and exec hand spawn nothing of the stdio they are given: the child's three are pipes, the callback is handed its output, an 'ipc' gets no channel", async () => {
  const dir = handedProject();
  const each = [{}, ...UNREAD_STDIO.map((stdio) => ({ stdio }))];
  const ways = Object.keys(HANDED_WAYS);
  const told = await Promise.all(ways.map((way) => handed(dir, way, each)));
  const table = (cell) => Object.fromEntries(ways.map((way, i) => [way, Object.fromEntries(each.map((given, j) => [JSON.stringify(given), cell(way, i, j)]))]));
  assert.deepEqual(table((way, i, j) => told[i][j]), table((way, i, j) => ({ ...HANDED_WAYS[way], ...(String(each[j].stdio).includes('$file') ? { file: '' } : {}) })));
});

test('execFile and exec hand spawn the signal they are given: when it aborts, the child is stopped', async () => {
  const dir = handedProject();
  // What the callback is handed then, an AbortError, is asked with what stops a child, below.
  const stopped = { ...threePipes, failed: true, stdout: 'started\n', stderr: '', ended: [null, 'SIGTERM'] };
  for (const way of ['execFile', 'execFile, promisified', 'exec']) assert.deepEqual(await handed(dir, way, [{ signal: 'aborts at the first output' }]), [stopped], way);
});

// What stops a child before its time: the `timeout` of a spawn, and a `signal` that aborts. Node's spawn stops the
// child with `killSignal`, SIGTERM when it is given none, once the timeout has passed, unless the child has ended by
// then; and when the signal aborts: at once while the child runs, and a tick after the child has started when the
// signal had aborted before the call. A child that the signal stopped tells an 'error' of it first, an AbortError
// whose cause is what the signal was aborted with. One that had ended tells none: nothing listens to the signal by
// then. fork() is a spawn, with both. execFile() and exec() hand spawn their signal and not their killSignal, so the
// child is stopped with SIGTERM, and their callback is handed that AbortError, once, with what the child had written.
// A caller makes one call and tells what it saw of the child: its events in order, what came out of its stdout,
// whether it counts as killed, how many listen to the signal in the end, and, of an execFile or exec, what the
// callback was handed, whether the child's stdout and stderr were destroyed by then, and how many times it came.
// `silent.js` says nothing for three seconds, `lasting.js` that it has started, `quick.js` is done at once; the
// shell sleeps three seconds.
// A program that is not there has no pid, and Node's kill() of it in the tick of the call signals the caller's own
// process group. So each caller is started in a group of its own, and takes no notice of a SIGTERM.
const STOPPED_SCRIPTS = {
  'silent.js': `setTimeout(() => process.stdout.write('finished\\n'), 3000);`,
  'lasting.js': `process.stdout.write('started\\n'); setTimeout(() => process.stdout.write('finished\\n'), 3000);`,
  'quick.js': `process.stdout.write('done\\n');`,
  'caller.js': `
    const cp = require('node:child_process');
    const events = require('node:events');
    const path = require('node:path');
    const util = require('node:util');
    const [way, script, given, act] = JSON.parse(process.argv[2]);
    const file = path.join(__dirname, script + '.js');
    const controller = new AbortController();
    const abort = () => controller.abort(...(/with a reason/.test(given.signal) ? [new Error('enough')] : []));
    if (/^aborted before the call/.test(given.signal)) abort();
    const options = { ...given, ...(given.signal ? { signal: controller.signal } : {}) };
    const told = { seen: [], out: '' };
    process.on('SIGTERM', () => {});
    // An error as it is told. Of an AbortError: what it has of its own, and whether its cause is the signal's reason.
    const brief = (error) => error && {
      name: error.name, code: error.code, message: error.message,
      ...(error.name === 'AbortError' ? { keys: Object.keys(error).sort(), cause: error.cause === controller.signal.reason ? 'the reason of the signal: ' + error.cause.message : String(error.cause) } : {}),
    };
    let handed;
    let calls = 0;
    const done = (error, stdout, stderr) => { calls += 1; handed ??= { error: brief(error), stdout, stderr, destroyed: [child.stdout.destroyed, child.stderr.destroyed] }; };
    const promised = (fn, ...args) => {
      const promise = util.promisify(fn)(...args);
      promise.then(({ stdout, stderr }) => done(null, stdout, stderr), (error) => done(error, error.stdout, error.stderr));
      return promise.child;
    };
    const armed = () => process.getActiveResourcesInfo().filter((name) => name === 'Timeout').length;
    const tell = () => {
      clearTimeout(patience);
      if (way.startsWith('exec')) Object.assign(told, { handed, calls });
      if (given.signal) told.listening = events.getEventListeners(controller.signal, 'abort').length;
      told.killed = child.killed;
      process.stdout.write('\\ntold ' + JSON.stringify(told) + '\\n');
    };
    const patience = setTimeout(() => { told.seen.push(['gave up waiting']); tell(); process.exit(0); }, 8000);
    const before = armed();
    const child = {
      'spawn': () => cp.spawn(process.execPath, [file], options),
      'spawn of node by its name': () => cp.spawn('node', [file], options),
      'spawn of sh': () => cp.spawn('sh', ['-c', 'sleep 3'], options),
      'spawn of a line for the shell': () => cp.spawn('sleep 3', { ...options, shell: true }),
      'spawn of what is not there': () => cp.spawn('/nonexistent/program', [], options),
      'fork': () => cp.fork(file, [], { ...options, silent: true }),
      'execFile': () => cp.execFile(process.execPath, [file], options, done),
      'execFile, promisified': () => promised(cp.execFile, process.execPath, [file], options),
      'exec': () => cp.exec('node ' + JSON.stringify(file), options, done),
      'exec, promisified': () => promised(cp.exec, 'node ' + JSON.stringify(file), options),
      'exec of a line for the shell': () => cp.exec('sleep 3', options, done),
      'execFile of what is not there': () => cp.execFile('/nonexistent/program', [], options, done),
    }[way]();
    const during = armed();
    child.stdout?.on('data', (chunk) => {
      told.out += chunk;
      if (/^aborts at the first output/.test(given.signal)) abort();
    });
    child.on('spawn', () => told.seen.push(['spawn']));
    if (act !== 'with no listener of its own for an error') child.on('error', (error) => told.seen.push(['error', brief(error)]));
    child.on('exit', (code, signal) => told.seen.push(['exit', code, signal]));
    child.on('close', (code, signal) => {
      told.seen.push(['close', code, signal]);
      // The timers set by the call, and those of them left now.
      if (act === 'telling what is armed') told.armed = [during - before, armed() - before];
      if (given.signal === 'aborts when the child has ended') { told.listeningAtTheEnd = events.getEventListeners(controller.signal, 'abort').length; abort(); }
      // A turn of the loop for what may come of that, and for a callback that comes after 'close'.
      setTimeout(tell, 50);
    });
    if (/^aborted in the tick of the call/.test(given.signal)) abort();
    if (act === 'killed in the tick of the call') told.kill = child.kill();
    if (act === 'killed twice in the tick of the call') told.kill = [child.kill('SIGKILL'), child.kill('SIGTERM')];
  `,
};
const stoppedName = ([way, script, given, act]) => `${way}: ${script} ${JSON.stringify(given)}${act ? `, ${act}` : ''}`;
/**
 * What a caller told of each of the calls of `cases`, each `[[way, script, options, act], expected]`, and what was
 * expected of it, both by the call's name. Six callers at a time. `printed` is what else a caller wrote, `ended` how
 * one ended that told nothing.
 */
async function stoppedCalls(cases) {
  const dir = tmp();
  for (const [name, text] of Object.entries(STOPPED_SCRIPTS)) fs.writeFileSync(path.join(dir, name), text);
  const one = (call) => new Promise((resolve) => {
    const caller = cp.spawn(process.execPath, [path.join(dir, 'caller.js'), JSON.stringify(call)], { cwd: dir, stdio: ['ignore', 'pipe', 'pipe'], detached: true });
    const printed = { stdout: '', stderr: '' };
    for (const name of ['stdout', 'stderr']) caller[name].on('data', (chunk) => { printed[name] += chunk; });
    caller.on('close', (code, signal) => {
      const told = /^told (.*)$/m.exec(printed.stdout);
      const rest = [printed.stdout.replace(/\n?^told .*\n/m, ''), printed.stderr];
      resolve({ ...(told ? JSON.parse(told[1]) : { ended: signal ?? code }), ...(rest.join('') ? { printed: rest } : {}) });
    });
  });
  const told = {};
  for (let i = 0; i < cases.length; i += 6) {
    const calls = cases.slice(i, i + 6).map(([call]) => call);
    (await Promise.all(calls.map(one))).forEach((result, j) => { told[stoppedName(calls[j])] = result; });
  }
  return [told, Object.fromEntries(cases.map(([call, expected]) => [stoppedName(call), expected]))];
}
// What these expect is what Node 22 and 24 told of the same calls.
const ABORTED = { name: 'AbortError', code: 'ABORT_ERR', message: 'The operation was aborted', keys: ['code', 'name'], cause: 'the reason of the signal: This operation was aborted' };
const NOT_THERE = { name: 'Error', code: 'ENOENT', message: 'spawn /nonexistent/program ENOENT' };
const endedItself = [['spawn'], ['exit', 0, null], ['close', 0, null]];
const stoppedBy = (signal) => [['exit', null, signal], ['close', null, signal]];
/** The events of a child that its signal stopped with `signal`, once it had started. */
const abortedBy = (signal, error = ABORTED) => [['spawn'], ['error', error], ...stoppedBy(signal)];

test('spawn stops a child whose timeout has passed, with its killSignal, and so does fork', async () => {
  const cases = [];
  for (const way of ['spawn', 'spawn of node by its name', 'spawn of sh', 'spawn of a line for the shell', 'fork']) {
    cases.push([[way, 'silent', { timeout: 300 }], { seen: [['spawn'], ...stoppedBy('SIGTERM')], out: '', killed: true }]);
    cases.push([[way, 'silent', { timeout: 300, killSignal: 'SIGKILL' }], { seen: [['spawn'], ...stoppedBy('SIGKILL')], out: '', killed: true }]);
  }
  cases.push(
    // A child that ends first: its timeout is called off, and nothing of it stays armed.
    [['spawn', 'quick', { timeout: 20000 }, 'telling what is armed'], { seen: endedItself, out: 'done\n', armed: [1, 0], killed: false }],
    // A timeout of 0 is none.
    [['spawn', 'silent', { timeout: 0 }], { seen: endedItself, out: 'finished\n', killed: false }],
    // A killSignal of null is none given.
    [['spawn', 'silent', { timeout: 300, killSignal: null }], { seen: [['spawn'], ...stoppedBy('SIGTERM')], out: '', killed: true }],
    // A program that is not there has not started, and nothing is stopped.
    [['spawn of what is not there', 'silent', { timeout: 300 }], { seen: [['error', NOT_THERE], ['close', -2, null]], out: '', killed: false }],
  );
  assert.deepEqual(...(await stoppedCalls(cases)));
});

test('spawn stops a child whose signal aborts, with its killSignal, and tells of it with an AbortError, and so does fork', async () => {
  const cases = [];
  for (const way of ['spawn', 'spawn of sh', 'spawn of a line for the shell', 'fork']) {
    cases.push([[way, 'silent', { signal: 'aborted before the call' }], { seen: abortedBy('SIGTERM'), out: '', listening: 0, killed: true }]);
    // The error is told as the signal aborts, which here is before the child has started.
    cases.push([[way, 'silent', { signal: 'aborted in the tick of the call' }], { seen: [['error', ABORTED], ['spawn'], ...stoppedBy('SIGTERM')], out: '', listening: 0, killed: true }]);
  }
  for (const way of ['spawn', 'fork']) {
    cases.push([[way, 'lasting', { signal: 'aborts at the first output' }], { seen: abortedBy('SIGTERM'), out: 'started\n', listening: 0, killed: true }]);
    cases.push([[way, 'lasting', { signal: 'aborts at the first output', killSignal: 'SIGKILL' }], { seen: abortedBy('SIGKILL'), out: 'started\n', listening: 0, killed: true }]);
  }
  const enough = { ...ABORTED, cause: 'the reason of the signal: enough' };
  cases.push(
    [['fork', 'silent', { signal: 'aborted before the call', killSignal: 'SIGKILL' }], { seen: abortedBy('SIGKILL'), out: '', listening: 0, killed: true }],
    // The cause of the AbortError is what the signal was aborted with.
    [['spawn', 'lasting', { signal: 'aborts at the first output, with a reason' }], { seen: abortedBy('SIGTERM', enough), out: 'started\n', listening: 0, killed: true }],
    [['spawn', 'silent', { signal: 'aborted before the call, with a reason' }], { seen: abortedBy('SIGTERM', enough), out: '', listening: 0, killed: true }],
    // A child that has ended is not stopped: no error is told of it, and nothing listens to the signal by then.
    [['spawn', 'quick', { signal: 'aborts when the child has ended' }], { seen: endedItself, out: 'done\n', listeningAtTheEnd: 0, listening: 0, killed: false }],
    // Nor is a program that is not there, a tick after the call. In the tick of the call it is not known yet that it
    // is not there: the kill goes out, and the error of the signal comes before the error of the program.
    [['spawn of what is not there', 'silent', { signal: 'aborted before the call' }], { seen: [['error', NOT_THERE], ['close', -2, null]], out: '', listening: 0, killed: false }],
    [['spawn of what is not there', 'silent', { signal: 'aborted in the tick of the call' }], { seen: [['error', ABORTED], ['error', NOT_THERE], ['close', -2, null]], out: '', listening: 0, killed: true }],
    // Of a signal and a timeout, the first to come stops the child.
    [['spawn', 'silent', { signal: 'aborted before the call', timeout: 300 }], { seen: abortedBy('SIGTERM'), out: '', listening: 0, killed: true }],
    [['spawn', 'lasting', { signal: 'aborts at the first output', timeout: 20000 }, 'telling what is armed'], { seen: abortedBy('SIGTERM'), out: 'started\n', armed: [1, 0], listening: 0, killed: true }],
  );
  assert.deepEqual(...(await stoppedCalls(cases)));
});

test('the callback of execFile and exec is handed the AbortError of a child their signal stopped, once, with what the child had written', async () => {
  const cases = [];
  for (const way of ['execFile', 'execFile, promisified', 'exec', 'exec, promisified']) {
    // The error has the command as any error of theirs has, and what was written when they are promises. It is the
    // one the child tells, so a listener that comes after theirs sees it with these.
    const error = { ...ABORTED, keys: way.endsWith('promisified') ? ['cmd', 'code', 'name', 'stderr', 'stdout'] : ['cmd', 'code', 'name'] };
    const stopped = (out) => ({ seen: abortedBy('SIGTERM', error), out, handed: { error, stdout: out, stderr: '', destroyed: [true, true] }, calls: 1, listening: 0, killed: true });
    cases.push([[way, 'silent', { signal: 'aborted before the call' }], stopped('')]);
    cases.push([[way, 'lasting', { signal: 'aborts at the first output' }], stopped('started\n')]);
    // Their killSignal is for their own timeout and maxBuffer: spawn is not handed it.
    cases.push([[way, 'lasting', { signal: 'aborts at the first output', killSignal: 'SIGKILL' }], stopped('started\n')]);
  }
  const error = { ...ABORTED, keys: ['cmd', 'code', 'name'] };
  cases.push(
    [['exec of a line for the shell', 'silent', { signal: 'aborted before the call' }], { seen: abortedBy('SIGTERM', error), out: '', handed: { error, stdout: '', stderr: '', destroyed: [true, true] }, calls: 1, listening: 0, killed: true }],
    [['exec of a line for the shell', 'silent', { signal: 'aborted in the tick of the call' }], { seen: [['error', error], ['spawn'], ...stoppedBy('SIGTERM')], out: '', handed: { error, stdout: '', stderr: '', destroyed: [true, true] }, calls: 1, listening: 0, killed: true }],
    // Two errors, of the signal and then of a program that is not there: the callback is handed the first, and the
    // second is taken too, with no listener but theirs.
    [['execFile of what is not there', 'silent', { signal: 'aborted in the tick of the call' }, 'with no listener of its own for an error'], { seen: [['close', -2, null]], out: '', handed: { error, stdout: '', stderr: '', destroyed: [true, true] }, calls: 1, listening: 0, killed: true }],
    // A child that has ended: the callback has had its output, and no error comes of the signal.
    [['execFile', 'quick', { signal: 'aborts when the child has ended' }], { seen: endedItself, out: 'done\n', listeningAtTheEnd: 0, handed: { error: null, stdout: 'done\n', stderr: '', destroyed: [true, true] }, calls: 1, listening: 0, killed: false }],
  );
  assert.deepEqual(...(await stoppedCalls(cases)));
});

test('a child killed in the tick of the call is stopped before it has done anything', async () => {
  const cases = [];
  for (const way of ['spawn', 'spawn of sh', 'spawn of a line for the shell', 'fork']) {
    cases.push([[way, 'silent', {}, 'killed in the tick of the call'], { seen: [['spawn'], ...stoppedBy('SIGTERM')], out: '', kill: true, killed: true }]);
  }
  // The first signal is the one it ends with.
  cases.push([['spawn', 'silent', {}, 'killed twice in the tick of the call'], { seen: [['spawn'], ...stoppedBy('SIGKILL')], out: '', kill: [true, true], killed: true }]);
  // A program that is not there is not known to be so yet: the kill counts, and then it has not started.
  cases.push([['spawn of what is not there', 'silent', {}, 'killed in the tick of the call'], { seen: [['error', NOT_THERE], ['close', -2, null]], out: '', kill: true, killed: true }]);
  assert.deepEqual(...(await stoppedCalls(cases)));
});

test('pnpm runs as a worker and installs a package', { timeout: 120000 }, async () => {
  const dir = tmp();
  fs.writeFileSync(path.join(dir, 'package.json'), '{"name":"t","private":true}');
  const { stdout } = await execFile('pnpm', ['--version'], { cwd: dir });
  assert.match(stdout, /^11\./);
  await execFile('pnpm', ['add', 'is-number@7.0.0', '--ignore-scripts', `--store-dir=${path.join(dir, '.store')}`], { cwd: dir, env: { ...process.env, CI: '1' } });
  assert.equal(JSON.parse(fs.readFileSync(path.join(dir, 'node_modules/is-number/package.json'), 'utf8')).version, '7.0.0');
});

test('workers default to untracked fds, explicit options win', async () => {
  const { installWorkerDefaults } = await import('../runtime/worker-defaults.mjs');
  installWorkerDefaults();
  const { Worker } = await import('node:worker_threads');
  const w = new Worker('process.exit(0)', { eval: true });
  assert.ok(w instanceof (await import('node:worker_threads')).default.Worker);
  assert.equal(await new Promise((r) => w.on('exit', r)), 0);
});

test('a worker keeps its own repeated options next to the preload', async () => {
  const { installWorkerDefaults } = await import('../runtime/worker-defaults.mjs');
  installWorkerDefaults();
  const { Worker } = await import('node:worker_threads');
  const dir = tmp();
  for (const name of ['a', 'b']) fs.writeFileSync(path.join(dir, `${name}.cjs`), `globalThis.${name} = 1;`);
  const w = new Worker('require("node:worker_threads").parentPort.postMessage([globalThis.a, globalThis.b])', {
    eval: true,
    execArgv: ['--require', path.join(dir, 'a.cjs'), '--require', path.join(dir, 'b.cjs')],
  });
  assert.deepEqual(await new Promise((resolve, reject) => { w.once('message', resolve); w.once('error', reject); }), [1, 1]);
});

test('spawnSync runs shell, node and pnpm synchronously', () => {
  const dir = tmp();
  fs.writeFileSync(path.join(dir, 'f.txt'), 'b\na\n');
  const sorted = cp.spawnSync('/bin/sh', ['-c', 'sort f.txt'], { cwd: dir, encoding: 'utf8' });
  assert.equal(sorted.status, 0);
  assert.equal(sorted.stdout, 'a\nb\n');
  const piped = cp.spawnSync('node', ['-e', 'process.stdin.on("data", d => process.stdout.write(String(d).toUpperCase()))'], { input: 'hey', cwd: dir });
  assert.ok(Buffer.isBuffer(piped.stdout));
  assert.equal(piped.stdout.toString(), 'HEY');
  // What Next.js runs before fetching its WASM compiler.
  const registry = cp.spawnSync('/bin/sh', ['-c', 'pnpm config get registry'], { cwd: dir, encoding: 'utf8' });
  assert.equal(registry.status, 0, registry.stderr);
  assert.match(registry.stdout.trim(), /^https?:\/\//);
});

test('output to a file descriptor is in the file once the child exits', async () => {
  const dir = tmp();
  // Claude Code's Bash tool: stdio ['pipe', fd, fd], then reads the file on exit.
  for (const [file, args] of [['/bin/bash', ['-c', 'echo out; echo err >&2']], ['node', ['-e', 'console.log("out"); console.error("err")']]]) {
    const target = path.join(dir, `${path.basename(file)}.log`);
    const fd = fs.openSync(target, 'w');
    const child = cp.spawn(file, args, { cwd: dir, stdio: ['pipe', fd, fd] });
    // Like a real parent, give up our copy at once: the child holds its own.
    fs.closeSync(fd);
    assert.equal(child.stdout, null);
    const [code] = await new Promise((r) => child.on('exit', (...a) => r(a)));
    assert.equal(code, 0);
    assert.deepEqual(fs.readFileSync(target, 'utf8').split('\n').filter(Boolean).sort(), ['err', 'out'], file);
  }
});

test('a descriptor that cannot be written loses the output, not the child', async () => {
  const dir = tmp();
  const target = path.join(dir, 'read-only.txt');
  fs.writeFileSync(target, '');
  // Opened for reading: every write to it fails.
  const fd = fs.openSync(target, 'r');
  const uncaught = [];
  const record = (error) => uncaught.push(error);
  process.on('uncaughtException', record);
  try {
    const child = cp.spawn('node', ['-e', 'for (let i = 0; i < 50; i++) console.log("line", i)'], { cwd: dir, stdio: ['ignore', fd, fd] });
    const [code] = await new Promise((r) => child.on('exit', (...a) => r(a)));
    assert.equal(code, 0);
    await new Promise((r) => setTimeout(r, 50));
    assert.deepEqual(uncaught, []);
  } finally {
    process.off('uncaughtException', record);
    fs.closeSync(fd);
  }
});

/**
 * Run `body` the way the app does on an iPhone: the sandbox refuses to open
 * /dev/fd/N, and `dup` (when given) stands for native/root's dup().
 */
async function onDevice(dup, body) {
  const { openSync } = fs;
  const linked = process._linkedBinding;
  fs.openSync = function (file, ...rest) {
    if (String(file).startsWith('/dev/fd/')) throw Object.assign(new Error(`EPERM: operation not permitted, open '${file}'`), { code: 'EPERM' });
    return openSync.call(this, file, ...rest);
  };
  process._linkedBinding = (name) => (name === 'dsh_root' && dup ? { dup } : linked.call(process, name));
  const uncaught = [];
  const record = (error) => uncaught.push(error);
  process.on('uncaughtException', record);
  try {
    return { ...(await body()), uncaught };
  } finally {
    process.off('uncaughtException', record);
    fs.openSync = openSync;
    process._linkedBinding = linked;
  }
}

/**
 * billion-context starting its proxy: open a log, spawn with it as stdout and
 * stderr, close it at once. Whatever the engine opens next gets the freed number;
 * here a file standing for one. Returns what each file holds afterwards.
 */
async function spawnAndCloseLog(dir) {
  const log = path.join(dir, 'proxy.log');
  const other = path.join(dir, 'other.jsonl');
  const fd = fs.openSync(log, 'a');
  let child;
  try {
    child = cp.spawn('node', ['-e', 'setTimeout(() => console.log("proxy up"), 100)'], { cwd: dir, stdio: ['ignore', fd, fd], detached: true });
  } finally {
    fs.closeSync(fd);
  }
  const reused = fs.openSync(other, 'a');
  fs.writeSync(reused, 'mine\n');
  const [code] = await new Promise((r) => child.on('exit', (...a) => r(a)));
  await new Promise((r) => setTimeout(r, 50));
  fs.closeSync(reused);
  return { code, log: fs.readFileSync(log, 'utf8'), other: fs.readFileSync(other, 'utf8') };
}

test('on a device, a descriptor the caller closes at once is held with dup() and the output reaches its file', async () => {
  const { openSync } = fs;
  const copied = [];
  const dup = (fd) => { copied.push(fd); return openSync(`/dev/fd/${fd}`, fs.constants.O_WRONLY); };
  const result = await onDevice(dup, () => spawnAndCloseLog(tmp()));
  assert.equal(copied.length, 1);
  assert.equal(result.code, 0);
  assert.equal(result.log, 'proxy up\n');
  assert.equal(result.other, 'mine\n');
  assert.deepEqual(result.uncaught, []);
});

test('a descriptor that cannot be copied loses the output, never writes it where its number goes next', async () => {
  const result = await onDevice(undefined, () => spawnAndCloseLog(tmp()));
  assert.equal(result.code, 0);
  assert.equal(result.log, '');
  assert.equal(result.other, 'mine\n');
  assert.deepEqual(result.uncaught, []);
});

test('our own stdout and stderr given as descriptors go through our streams', async () => {
  const dir = tmp();
  const seen = { stdout: '', stderr: '' };
  const originals = { stdout: process.stdout.write, stderr: process.stderr.write };
  // Only the children's lines are kept: the test runner reports the previous test
  // on stdout meanwhile, and swallowing that would drop it from the results.
  for (const name of ['stdout', 'stderr']) {
    process[name].write = function (chunk, ...rest) {
      const text = Buffer.from(chunk).toString();
      if (!/to-out|to-err|sync-out/.test(text)) return originals[name].call(this, chunk, ...rest);
      seen[name] += text;
      return true;
    };
  }
  try {
    const child = cp.spawn('node', ['-e', 'console.log("to-out"); console.error("to-err")'], { cwd: dir, stdio: ['ignore', process.stderr, 1] });
    await new Promise((r) => child.on('close', r));
    const sync = cp.spawnSync('node', ['-e', 'console.log("sync-out")'], { cwd: dir, stdio: ['ignore', 2, 'pipe'] });
    assert.equal(sync.status, 0);
  } finally {
    for (const name of ['stdout', 'stderr']) process[name].write = originals[name];
  }
  assert.match(seen.stderr, /to-out/);
  assert.match(seen.stdout, /to-err/);
  assert.match(seen.stderr, /sync-out/);
});

// In a child process.stdout and process.stderr hold no descriptor: they are its thread's. Given to a
// child of its own, they are still where that one writes, as Node 22 and 24 have it.
test("a child's own stdout and stderr, given to a child of its own as the streams they are, are where that one writes", async () => {
  const dir = tmp();
  fs.writeFileSync(path.join(dir, 'outer.js'), `require('node:child_process').spawn(process.execPath, ['-e', 'console.log("to out"); console.error("to err")'], { stdio: ['ignore', process.stderr, process.stdout] });`);
  assert.deepEqual(await ends(cp.spawn('node', ['outer.js'], { cwd: dir })), { code: 0, stdout: 'to err\n', stderr: 'to out\n' });
});

test('shell options may follow -c, as bash parses them', async () => {
  const dir = tmp();
  // Claude Code's Bash tool: <shell> -c -l <command>.
  for (const args of [['-c', '-l', 'echo ok'], ['-lc', 'echo ok'], ['-l', '-c', 'echo ok'], ['-c', '--', 'echo ok'], ['-o', 'pipefail', '-c', 'echo ok']]) {
    const { stdout } = await execFile('/bin/bash', args, { cwd: dir });
    assert.equal(stdout, 'ok\n', args.join(' '));
  }
  fs.writeFileSync(path.join(dir, 's.sh'), 'echo from-file\n');
  assert.equal((await execFile('bash', ['-e', 's.sh'], { cwd: dir })).stdout, 'from-file\n');
});

test('spawnSync reports missing commands and timeouts without throwing', () => {
  const missing = cp.spawnSync('no-such-command', []);
  assert.equal(missing.error.code, 'ENOENT');
  assert.equal(missing.status, null);
  const slow = cp.spawnSync('sleep', ['5'], { timeout: 200 });
  assert.equal(slow.error.code, 'ETIMEDOUT');
});

test('spawnSync writes to the descriptors it is given, and one it cannot write loses only the output', () => {
  const dir = tmp();
  const target = path.join(dir, 'sync.log');
  const fd = fs.openSync(target, 'w');
  try {
    assert.equal(cp.spawnSync('/bin/bash', ['-c', 'echo out; echo err >&2'], { stdio: ['ignore', fd, fd] }).status, 0);
  } finally {
    fs.closeSync(fd);
  }
  assert.deepEqual(fs.readFileSync(target, 'utf8').split('\n').filter(Boolean).sort(), ['err', 'out']);
  const readOnly = fs.openSync(target, 'r');
  try {
    assert.equal(cp.spawnSync('node', ['-e', 'console.log("lost")'], { stdio: ['ignore', readOnly, readOnly] }).status, 0);
  } finally {
    fs.closeSync(readOnly);
  }
});

test('execSync / execFileSync return stdout and throw on failure like Node', () => {
  const dir = tmp();
  assert.equal(cp.execSync('echo hi | tr a-z A-Z', { cwd: dir }).toString(), 'HI\n');
  assert.equal(cp.execFileSync('node', ['-p', '6*7'], { encoding: 'utf8' }), '42\n');
  assert.throws(() => cp.execSync('echo boom >&2; exit 3', { cwd: dir, stdio: 'pipe' }), (error) => error.status === 3 && /boom/.test(error.stderr.toString()));
  assert.throws(() => cp.execFileSync('no-such-command'), { code: 'ENOENT' });
});

test('an exited child\'s stdin is destroyed, so execa-style waits on every stream settle', async () => {
  const { finished } = await import('node:stream/promises');
  // Left open, stdin kept execa (pnpm resolving a git dependency) waiting forever.
  const child = cp.spawn('false');
  const settled = finished(child.stdin).then(() => 'finished', (error) => error.code);
  const [code] = await new Promise((r) => child.on('close', (...a) => r(a)));
  assert.equal(code, 1);
  assert.equal(child.stdin.destroyed, true);
  assert.equal(await settled, 'ERR_STREAM_PREMATURE_CLOSE');
});

/** A directory with programs that print 2 MB, a line of 20 000 characters at a time, each ending in its number. */
function printers() {
  const dir = tmp();
  const line = (to, count) => `for (let i = 0; i < ${count}; i++) console.${to}("x".repeat(19990) + String(i).padStart(9));`;
  fs.writeFileSync(path.join(dir, 'lines.js'), line('log', 100));
  fs.writeFileSync(path.join(dir, 'errors.js'), line('error', 100));
  fs.writeFileSync(path.join(dir, 'both.js'), 'for (let i = 0; i < 50; i++) { console.log("x".repeat(19990) + String(i).padStart(9)); console.error("e".repeat(19990) + String(i).padStart(9)); }');
  return dir;
}

/** A reader that takes `ms` for each chunk, and what it has read: how much, and the end of it. */
function slowly(ms = 2) {
  const reader = new Writable({
    write(chunk, _encoding, callback) {
      reader.read.bytes += chunk.length;
      reader.read.end = (reader.read.end + chunk).slice(-10);
      setTimeout(callback, ms);
    },
  });
  reader.read = { bytes: 0, end: '' };
  reader.done = new Promise((resolve) => reader.on('finish', resolve));
  return reader;
}

/** How a child ended: its 'close'. One still there after 20 s is killed. */
function closes(child) {
  return new Promise((resolve) => {
    const timer = setTimeout(() => child.kill(), 20000);
    child.on('close', (code, signal) => { clearTimeout(timer); resolve(signal ?? code); });
  });
}

// What a child writes waits for whoever reads it, and the child is gone long before a
// slow reader is done: its thread exits as soon as the thread that started it has taken
// the output over, megabytes of it at once. The streams a caller gets end when all of
// that has gone through them, as the pipes of a process do.
// What each of these expects is what Node 22 and 24 gave for the same program.
test('a reader slower than the child gets all the child wrote, as from a process', async () => {
  const dir = printers();
  const all = { bytes: 2000000, end: '       99\n' };
  const half = { bytes: 1000000, end: '       49\n' };
  const start = (script) => cp.spawn('node', [script], { cwd: dir, stdio: ['ignore', 'pipe', 'pipe'] });
  {
    const child = start('lines.js');
    const file = fs.createWriteStream(path.join(dir, 'out.txt'));
    child.stdout.pipe(file);
    child.stderr.resume();
    assert.equal(await closes(child), 0);
    await new Promise((resolve) => file.end(resolve));
    assert.equal(fs.statSync(path.join(dir, 'out.txt')).size, all.bytes, 'piped to a file');
  }
  for (const [script, name, other] of [['lines.js', 'stdout', 'stderr'], ['errors.js', 'stderr', 'stdout']]) {
    const child = start(script);
    const reader = slowly();
    child[name].pipe(reader);
    child[other].resume();
    assert.equal(await closes(child), 0);
    await reader.done;
    assert.deepEqual(reader.read, all, `${name} piped to a slow reader`);
  }
  {
    const child = start('both.js');
    const out = slowly();
    const err = slowly();
    child.stdout.pipe(out);
    child.stderr.pipe(err);
    assert.equal(await closes(child), 0);
    await Promise.all([out.done, err.done]);
    assert.deepEqual([out.read, err.read], [half, half], 'both piped to slow readers');
  }
  {
    const child = start('lines.js');
    child.stderr.resume();
    const closed = closes(child);
    const read = { bytes: 0, end: '' };
    for await (const chunk of child.stdout) {
      read.bytes += chunk.length;
      read.end = (read.end + chunk).slice(-10);
      await sleep(2);
    }
    assert.deepEqual({ code: await closed, read }, { code: 0, read: all }, 'read with for await');
  }
  {
    const child = cp.spawn('node', ['-e', 'console.log("x".repeat(100000)); console.log("bye");'], { cwd: dir, stdio: ['ignore', 'pipe', 'pipe'] });
    const read = { bytes: 0, end: '' };
    child.stdout.on('data', (chunk) => { read.bytes += chunk.length; read.end = (read.end + chunk).slice(-4); });
    child.stdout.pause();
    setTimeout(() => child.stdout.resume(), 300);
    assert.equal(await closes(child), 0);
    await sleep(400);
    assert.deepEqual(read, { bytes: 100005, end: 'bye\n' }, 'paused, then read');
  }
});

test("what a grandchild writes to its parent's stdout reaches a slow reader of that, to the end", async () => {
  const dir = printers();
  for (const then of ['console.error("the grandchild closed", code)', 'process.exit(code)']) {
    fs.writeFileSync(path.join(dir, 'outer.js'), `require("child_process").spawn("node", ["lines.js"], { stdio: "inherit" }).on("close", (code) => { ${then}; });`);
    const child = cp.spawn('node', ['outer.js'], { cwd: dir, stdio: ['ignore', 'pipe', 'pipe'] });
    const reader = slowly();
    child.stdout.pipe(reader);
    child.stderr.resume();
    assert.equal(await closes(child), 0);
    await reader.done;
    assert.deepEqual(reader.read, { bytes: 2000000, end: '       99\n' }, then);
  }
});

// A process that dies of an error with output still queued for its pipe loses the rest
// of it, so there is nothing of Node's to expect here: the stand-in queues nothing in
// the child, all the child wrote arrives, and what ended it comes after that.
test('the error that ends a child comes after all the child wrote to stderr, for a slow reader too', async () => {
  const dir = printers();
  fs.writeFileSync(path.join(dir, 'throws.js'), `${fs.readFileSync(path.join(dir, 'errors.js'), 'utf8')} throw new Error("the end");`);
  const child = cp.spawn('node', ['throws.js'], { cwd: dir, stdio: ['ignore', 'pipe', 'pipe'] });
  let text = '';
  child.stderr.on('data', (chunk) => { text += chunk; });
  child.stderr.pipe(slowly(1));
  child.stdout.resume();
  assert.equal(await closes(child), 1);
  assert.equal(text.slice(0, 2000000).replace(/x{19990} +\d+\n/g, '').length, 0);
  assert.match(text.slice(2000000), /^[^]*Error: the end\n/);
});

test("a child's 'exit' does not wait for its output to be read, and its 'close' waits for the streams to end", async () => {
  const dir = tmp();
  const small = ['-e', 'console.log("o".repeat(30000)); console.error("e".repeat(30000))'];
  {
    // Nobody reads: as Node does a tick after 'exit', the output is pulled through, so that 'close' comes.
    const child = cp.spawn('node', small, { cwd: dir });
    const seen = [];
    child.on('exit', () => seen.push('exit'));
    child.stdout.on('end', () => seen.push('stdout ended'));
    child.stderr.on('end', () => seen.push('stderr ended'));
    child.on('close', () => seen.push('close'));
    assert.equal(await closes(child), 0);
    assert.deepEqual([seen[0], seen.slice(1, 3).sort(), seen[3]], ['exit', ['stderr ended', 'stdout ended'], 'close']);
  }
  {
    // A reader that only starts at 'exit' has that one tick to, and gets all of it.
    const child = cp.spawn('node', small, { cwd: dir });
    const read = { stdout: 0, stderr: 0 };
    child.on('exit', () => {
      for (const name of ['stdout', 'stderr']) child[name].on('data', (chunk) => { read[name] += chunk.length; });
    });
    assert.equal(await closes(child), 0);
    assert.deepEqual(read, { stdout: 30001, stderr: 30001 });
  }
  {
    // A reader that keeps up has all of it when 'exit' comes, the error the child died of included.
    const child = cp.spawn('node', ['-e', 'for (let i = 0; i < 50; i++) console.error("line", i); throw new Error("the end")'], { cwd: dir });
    let text = '';
    let atExit;
    child.stderr.on('data', (chunk) => { text += chunk; });
    child.stdout.resume();
    child.on('exit', () => { atExit = text; });
    assert.equal(await closes(child), 1);
    assert.match(atExit, /^(line \d+\n){50}[^]*Error: the end\n/);
    assert.equal(text, atExit);
  }
  {
    // With a slow reader, 'close' comes when the stream has given it everything.
    const child = cp.spawn('node', [path.join(printers(), 'lines.js')], { cwd: dir, stdio: ['ignore', 'pipe', 'inherit'] });
    const reader = slowly();
    let passed = 0;
    child.stdout.on('data', (chunk) => { passed += chunk.length; });
    child.stdout.pipe(reader);
    assert.equal(await closes(child), 0);
    assert.deepEqual({ ended: child.stdout.readableEnded, passed }, { ended: true, passed: 2000000 });
    await reader.done;
    assert.deepEqual(reader.read, { bytes: 2000000, end: '       99\n' });
  }
});

// In a shell script, a node child's output is what the next command gets, or the file
// it is redirected to: the shell reads it as fast as it comes, so all of it is there
// when the child's thread has gone.
test('a node child in a shell script has written all its output when the script goes on', async () => {
  const dir = printers();
  for (const [script, count] of [
    ['node lines.js | wc -c', 2000000],
    ['node errors.js 2>&1 | wc -c', 2000000],
    ['node both.js > out.txt 2> err.txt; cat out.txt err.txt | wc -c', 2000000],
    ['node -e "console.log(1); console.error(2); process.exit(3)" > last.txt 2>&1; wc -c < last.txt', 4],
  ]) {
    const { stdout } = await promisify(cp.exec)(script, { cwd: dir });
    assert.equal(Number(stdout), count, script);
  }
});

// exec, execFile and the synchronous three hold what they collect of a child's output
// to maxBuffer, 1 MB unless the caller says otherwise: a tool written for Node counts
// on a child that prints without end being stopped. What each of these expects is what
// Node 22 and 24 gave for the same call.
const NODE = process.execPath;
const MB = 1024 * 1024;
/** A program that prints `count` lines of 1000 characters, to stdout (`log`) or stderr (`error`). */
const printing = (to, count, text = 'x') => `for (let i = 0; i < ${count}; i++) console.${to}(${JSON.stringify(text)}.repeat(999));`;
/** What execFile or exec gives its callback, and the child as it is then. */
const called = (run, ...args) => new Promise((resolve) => {
  const child = run(...args, (error, stdout, stderr) => resolve({ error, stdout, stderr, child }));
});
/** The synchronous ones keep the read that passed the limit, and a pipe is read 64 KB at a time. */
const pastBy = (length, limit) => length > limit && length <= limit + 65536;

test('execFile and exec stop a child whose stdout or stderr passes maxBuffer, as Node does', async () => {
  const flood = printing('log', 3000);
  const out = await called(cp.execFile, NODE, ['-e', flood]);
  assert.equal(out.error.name, 'RangeError');
  assert.equal(out.error.message, 'stdout maxBuffer length exceeded');
  assert.deepEqual({ ...out.error }, { code: 'ERR_CHILD_PROCESS_STDIO_MAXBUFFER', cmd: `${NODE} -e ${flood}` });
  assert.deepEqual([out.stdout.length, out.stderr], [MB, '']);
  assert.deepEqual([out.child.killed, out.child.exitCode, out.child.signalCode], [true, null, 'SIGTERM']);
  // Each stream has the limit to itself.
  const err = await called(cp.execFile, NODE, ['-e', printing('error', 3000)]);
  assert.equal(err.error.message, 'stderr maxBuffer length exceeded');
  assert.deepEqual([err.stdout, err.stderr.length], ['', MB]);
  const both = await called(cp.execFile, NODE, ['-e', `${printing('log', 150)} ${printing('error', 150)}`], { maxBuffer: 200000 });
  assert.deepEqual([both.error, both.stdout.length, both.stderr.length], [null, 150000, 150000]);
  // The limit itself is not past it, one byte more is.
  const full = await called(cp.execFile, NODE, ['-e', `process.stdout.write("x".repeat(${MB}))`]);
  assert.deepEqual([full.error, full.stdout.length], [null, MB]);
  const over = await called(cp.execFile, NODE, ['-e', `process.stdout.write("x".repeat(${MB + 1}))`]);
  assert.deepEqual([over.error?.code, over.stdout.length], ['ERR_CHILD_PROCESS_STDIO_MAXBUFFER', MB]);
  // The caller's own limit, in bytes of a buffer, and the signal it asks for.
  const bytes = await called(cp.execFile, NODE, ['-e', flood], { maxBuffer: 200000, encoding: 'buffer', killSignal: 'SIGKILL' });
  assert.deepEqual([bytes.error?.code, Buffer.isBuffer(bytes.stdout), bytes.stdout.length, bytes.child.signalCode], ['ERR_CHILD_PROCESS_STDIO_MAXBUFFER', true, 200000, 'SIGKILL']);
  // No limit: Infinity, or a maxBuffer that is there and undefined.
  for (const maxBuffer of [Infinity, undefined]) {
    const all = await called(cp.execFile, NODE, ['-e', flood], { maxBuffer });
    assert.deepEqual([all.error, all.stdout.length], [null, 3000000], String(maxBuffer));
  }
  // A limit of nothing lets no output through, and a child without output passes.
  const none = await called(cp.execFile, NODE, ['-e', 'console.log("a")'], { maxBuffer: 0 });
  assert.deepEqual([none.error?.code, none.stdout], ['ERR_CHILD_PROCESS_STDIO_MAXBUFFER', '']);
  assert.equal((await called(cp.execFile, NODE, ['-e', '1'], { maxBuffer: 0 })).error, null);
  // Text is counted in bytes and cut in characters: none is broken, and more bytes than the limit can come back.
  const wide = await called(cp.execFile, NODE, ['-e', printing('log', 300, '中')], { maxBuffer: 200000 });
  assert.equal(wide.error?.code, 'ERR_CHILD_PROCESS_STDIO_MAXBUFFER');
  assert.match(wide.stdout, /^[中\n]+$/);
  assert.ok(Buffer.byteLength(wide.stdout) >= 200000 && wide.stdout.length < 300000, `${wide.stdout.length} characters`);
  // The promise has what was read on its error, which the callback is given beside it.
  await assert.rejects(execFile(NODE, ['-e', flood], { maxBuffer: 200000 }), (error) => {
    assert.deepEqual(Object.keys(error).sort(), ['cmd', 'code', 'stderr', 'stdout']);
    assert.deepEqual([error.code, error.stdout.length, error.stderr], ['ERR_CHILD_PROCESS_STDIO_MAXBUFFER', 200000, '']);
    return true;
  });
  const failed = await called(cp.execFile, NODE, ['-e', 'console.log("out"); console.error("err"); process.exit(3)']);
  assert.deepEqual(Object.keys(failed.error), ['code', 'killed', 'signal', 'cmd']);
  assert.deepEqual([failed.error.code, failed.stdout, failed.stderr], [3, 'out\n', 'err\n']);
  // exec: the same, of the command a shell runs.
  const command = `"${NODE}" -e '${printing('error', 3000)}'`;
  const shell = await called(cp.exec, command, { maxBuffer: 200000 });
  assert.equal(shell.error.message, 'stderr maxBuffer length exceeded');
  assert.deepEqual({ ...shell.error }, { code: 'ERR_CHILD_PROCESS_STDIO_MAXBUFFER', cmd: command });
  assert.deepEqual([shell.stdout, shell.stderr.length, shell.child.signalCode], ['', 200000, 'SIGTERM']);
});

test('a maxBuffer that is no size is refused before anything runs, as Node refuses it', () => {
  for (const [value, shown] of [[-1, '-1'], ['10', "'10'"], [NaN, 'NaN']]) {
    const refused = { name: 'RangeError', code: 'ERR_OUT_OF_RANGE', message: `The value of "options.maxBuffer" is out of range. It must be a positive number. Received ${shown}` };
    assert.throws(() => cp.execFile(NODE, ['-e', '1'], { maxBuffer: value }, () => {}), refused);
    assert.throws(() => cp.exec('true', { maxBuffer: value }, () => {}), refused);
    assert.throws(() => cp.spawnSync(NODE, ['-e', '1'], { maxBuffer: value }), refused);
    assert.throws(() => cp.execFileSync(NODE, ['-e', '1'], { maxBuffer: value }), refused);
    assert.throws(() => cp.execSync('true', { maxBuffer: value }), refused);
  }
  assert.equal(cp.spawnSync(NODE, ['-e', '1'], { maxBuffer: 1.5 }).status, 0);
});

test('spawnSync ends a child whose piped output passes maxBuffer with ENOBUFS, as Node does', () => {
  const flood = printing('log', 3000);
  const out = cp.spawnSync(NODE, ['-e', flood]);
  assert.equal(out.error.message, `spawnSync ${NODE} ENOBUFS`);
  assert.deepEqual({ ...out.error }, { errno: -os.constants.errno.ENOBUFS, code: 'ENOBUFS', syscall: `spawnSync ${NODE}`, path: NODE, spawnargs: ['-e', flood] });
  assert.deepEqual([out.status, out.signal], [null, 'SIGTERM']);
  assert.ok(pastBy(out.stdout.length, MB), `${out.stdout.length} bytes`);
  // One write of the child's is read in pieces too: what comes back is not all of it.
  const once = cp.spawnSync(NODE, ['-e', 'process.stdout.write("x".repeat(3000000))']);
  assert.equal(once.error?.code, 'ENOBUFS');
  assert.ok(pastBy(once.stdout.length, MB), `${once.stdout.length} bytes`);
  const own = cp.spawnSync(NODE, ['-e', flood], { maxBuffer: 200000, killSignal: 'SIGKILL', encoding: 'utf8' });
  assert.deepEqual([own.error?.code, own.signal, typeof own.stdout], ['ENOBUFS', 'SIGKILL', 'string']);
  assert.ok(pastBy(own.stdout.length, 200000), `${own.stdout.length} characters`);
  // One limit for stdout and stderr together: ten bytes are within ten, the eleventh is past it.
  const ten = 'process.stdout.write("aaaaa"); process.stderr.write("bbbbb");';
  const within = cp.spawnSync(NODE, ['-e', ten], { maxBuffer: 10, encoding: 'utf8' });
  assert.deepEqual([within.error, within.status, within.stdout, within.stderr], [undefined, 0, 'aaaaa', 'bbbbb']);
  const eleventh = cp.spawnSync(NODE, ['-e', `${ten} setTimeout(() => process.stdout.write("c"), 300); setTimeout(() => {}, 5000);`], { maxBuffer: 10, encoding: 'utf8' });
  assert.deepEqual([eleventh.error?.code, eleventh.status, eleventh.signal, eleventh.stdout, eleventh.stderr], ['ENOBUFS', null, 'SIGTERM', 'aaaaac', 'bbbbb']);
  const halves = cp.spawnSync(NODE, ['-e', `${printing('log', 600)} ${printing('error', 600)}`]);
  assert.equal(halves.error?.code, 'ENOBUFS');
  assert.ok(pastBy(halves.stdout.length + halves.stderr.length, MB), `${halves.stdout.length} and ${halves.stderr.length} bytes`);
  // What the caller does not read is not counted: thrown away, or sent to a descriptor.
  const dropped = cp.spawnSync(NODE, ['-e', printing('error', 3000)], { stdio: ['pipe', 'pipe', 'ignore'] });
  assert.deepEqual([dropped.error, dropped.status], [undefined, 0]);
  const log = path.join(tmp(), 'err.log');
  const fd = fs.openSync(log, 'w');
  try {
    const sent = cp.spawnSync(NODE, ['-e', printing('error', 3000)], { stdio: ['pipe', 'pipe', fd] });
    assert.deepEqual([sent.error, sent.status], [undefined, 0]);
  } finally {
    fs.closeSync(fd);
  }
  assert.equal(fs.statSync(log).size, 3000000);
  // No limit: Infinity, and here 0 as well.
  for (const maxBuffer of [Infinity, 0]) {
    const all = cp.spawnSync(NODE, ['-e', flood], { maxBuffer });
    assert.deepEqual([all.error, all.status, all.stdout.length], [undefined, 0, 3000000], String(maxBuffer));
  }
  // Through a shell the error names the shell, as it does when the time is up.
  const command = `"${NODE}" -e '${flood}'`;
  const shell = cp.spawnSync(command, { shell: true });
  assert.equal(shell.error.message, 'spawnSync /bin/sh ENOBUFS');
  assert.deepEqual({ ...shell.error }, { errno: -os.constants.errno.ENOBUFS, code: 'ENOBUFS', syscall: 'spawnSync /bin/sh', path: '/bin/sh', spawnargs: ['-c', command] });
  assert.equal(cp.spawnSync(command, { shell: '/bin/bash' }).error.message, 'spawnSync /bin/bash ENOBUFS');
  const slow = cp.spawnSync('sleep 5', { shell: true, timeout: 200 });
  assert.equal(slow.error.message, 'spawnSync /bin/sh ETIMEDOUT');
  assert.deepEqual({ ...slow.error }, { errno: -os.constants.errno.ETIMEDOUT, code: 'ETIMEDOUT', syscall: 'spawnSync /bin/sh', path: '/bin/sh', spawnargs: ['-c', 'sleep 5'] });
});

test('execFileSync and execSync throw that error with what was read, and count stderr unless the caller sends it elsewhere', () => {
  const thrown = (run) => { try { run(); } catch (error) { return error; } return undefined; };
  const out = thrown(() => cp.execFileSync(NODE, ['-e', printing('log', 3000)]));
  assert.equal(out.message, `spawnSync ${NODE} ENOBUFS`);
  assert.deepEqual(Object.keys(out).sort(), ['code', 'errno', 'error', 'output', 'path', 'pid', 'signal', 'spawnargs', 'status', 'stderr', 'stdout', 'syscall']);
  assert.equal(out.error, out);
  assert.deepEqual([out.code, out.status, out.signal], ['ENOBUFS', null, 'SIGTERM']);
  assert.ok(pastBy(out.stdout.length, MB), `${out.stdout.length} bytes`);
  // Given no stdio, they read stderr as they read stdout, and show it on our stderr afterwards.
  const shown = [];
  const { write } = process.stderr;
  process.stderr.write = (chunk) => { shown.push(Buffer.from(chunk)); return true; };
  let err;
  try {
    err = thrown(() => cp.execFileSync(NODE, ['-e', printing('error', 3000)], { maxBuffer: 200000 }));
  } finally {
    process.stderr.write = write;
  }
  assert.equal(err?.code, 'ENOBUFS');
  assert.ok(pastBy(err.stderr.length, 200000), `${err.stderr.length} bytes`);
  assert.equal(Buffer.concat(shown).length, err.stderr.length);
  assert.equal(cp.execFileSync(NODE, ['-e', printing('error', 3000)], { stdio: ['pipe', 'pipe', 'ignore'] }).length, 0);
  // execSync: the same, of the command a shell runs.
  const command = `"${NODE}" -e '${printing('log', 3000)}'`;
  assert.equal(thrown(() => cp.execSync(command, { stdio: 'pipe' }))?.message, 'spawnSync /bin/sh ENOBUFS');
  assert.equal(cp.execSync(command, { maxBuffer: Infinity, stdio: 'pipe' }).length, 3000000);
});
