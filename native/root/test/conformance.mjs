// What the engine needs from the filesystem view, checked on the real NodeMobile
// (scripts/test-root-sim.sh). Run it when Node or pnpm changes: it covers what a
// libc hook cannot show on its own, like SQLite, libc++ and module loading.
import assert from 'node:assert/strict';
import childProcess from 'node:child_process';
import fs from 'node:fs';
import { createRequire } from 'node:module';
import net from 'node:net';
import os from 'node:os';
import path from 'node:path';
import { DatabaseSync } from 'node:sqlite';
import { Writable } from 'node:stream';
import { Worker } from 'node:worker_threads';
import { installChildProcess } from './runtime/child-process.mjs';
import { startNodeWorker, WORKER_FLAGS, WORKER_VALUES } from './runtime/node-worker.mjs';
import { installWorkerDefaults } from './runtime/worker-defaults.mjs';

const H = '/home/dsh';
const real = /\/(Containers\/Data\/Application|containers\/Bundle\/Application|Library\/Developer\/CoreSimulator)\//;
const here = import.meta.dirname;
let failed = 0;
async function check(name, body) {
  try {
    await body();
    console.log(`ok    ${name}`);
  } catch (error) {
    failed++;
    console.log(`FAIL  ${name}\n      ${String(error?.message ?? error).split('\n').slice(0, 4).join('\n      ')}`);
  }
}
const scan = (directory) => {
  const found = { hits: [], links: 0 };
  const walk = (d) => {
    for (const entry of fs.readdirSync(d, { withFileTypes: true })) {
      const file = path.join(d, entry.name);
      if (entry.isSymbolicLink()) { if (fs.readlinkSync(file).startsWith('/')) found.links++; continue; }
      if (entry.isDirectory()) { walk(file); continue; }
      if (fs.statSync(file).size < 1 << 22 && real.test(fs.readFileSync(file, 'latin1'))) found.hits.push(file);
    }
  };
  walk(directory);
  return found;
};

installWorkerDefaults();
installChildProcess();
// The second run (scripts/test-root-sim.sh) keeps pnpm's state, not this.
fs.rmSync(`${H}/t`, { recursive: true, force: true });
fs.mkdirSync(`${H}/t`, { recursive: true });
process.chdir(`${H}/t`);

await check('identity', () => {
  assert.equal(os.homedir(), H);
  assert.equal(os.tmpdir(), '/tmp');
  assert.equal(process.cwd(), `${H}/t`);
  assert.match(import.meta.url, /^file:\/\/\/opt\/dsh\//);
  assert.match(process.execPath, /^\/opt\/dsh\//);
});
await check('the two variables the view answers', () => {
  // This thread's is the process's, which stays real; only what these two answer differs.
  assert.equal(process.env.HOME, H);
  assert.equal(process.env.TMPDIR, '/tmp');
});
await check('paths the kernel produces', () => {
  fs.mkdirSync(`${H}/t/a/b`, { recursive: true });
  fs.writeFileSync(`${H}/t/a/b/f`, 'x');
  assert.equal(fs.realpathSync(`${H}/t/a/b/f`), `${H}/t/a/b/f`);
  assert.equal(fs.realpathSync.native(`${H}/t/a/b/f`), `${H}/t/a/b/f`);
  assert.match(fs.mkdtempSync('/tmp/x-'), /^\/tmp\/x-/);
  assert.throws(() => fs.readFileSync(`${H}/nope`), (e) => e.path === `${H}/nope` && !real.test(e.message));
  assert.equal(new Error('x').stack.split('\n')[1].includes('file:///opt/dsh/'), true);
});
await check('links', () => {
  fs.symlinkSync('b/f', `${H}/t/a/rel`);
  fs.symlinkSync(`${H}/t/a/b/f`, `${H}/t/a/abs`);
  assert.equal(fs.readlinkSync(`${H}/t/a/abs`), 'b/f');
  assert.equal(fs.readFileSync(`${H}/t/a/abs`, 'utf8'), 'x');
  assert.equal(fs.realpathSync(`${H}/t/a/rel`), `${H}/t/a/b/f`);
  assert.throws(() => fs.symlinkSync('/opt/dsh/x', `${H}/t/a/bundled`), { code: 'EPERM' });
});
await check('the root and the system', () => {
  assert.ok(['home', 'opt', 'tmp', 'etc'].every((name) => fs.readdirSync('/').includes(name)));
  fs.mkdirSync('/abc/d', { recursive: true });
  fs.writeFileSync('/abc/d/f', 'x');
  fs.writeFileSync('/tmp/t', 'x');
  fs.mkdirSync('/usr/local', { recursive: true });
  assert.equal(fs.readFileSync('/abc/d/f', 'utf8'), 'x');
  assert.ok(fs.readFileSync('/etc/hosts', 'utf8').includes('localhost'));
  assert.equal(fs.realpathSync('/etc/hosts').endsWith('/etc/hosts'), true);
  assert.ok(fs.existsSync('/usr/share/zoneinfo') && fs.existsSync('/dev/null'));
  fs.writeFileSync('/dev/null', 'x');
});
await check('libc++ entry points', async () => {
  fs.mkdirSync(`${H}/t/r/s`, { recursive: true });
  fs.writeFileSync(`${H}/t/r/s/f`, 'x');
  fs.cpSync(`${H}/t/r`, `${H}/t/r2`, { recursive: true });
  assert.equal(fs.readFileSync(`${H}/t/r2/s/f`, 'utf8'), 'x');
  fs.rmSync(`${H}/t/r`, { recursive: true });
  assert.equal(fs.existsSync(`${H}/t/r`), false);
  fs.writeFileSync(`${H}/t/f`, 'x');
  fs.rmSync(`${H}/t/f`);
  assert.equal(fs.existsSync(`${H}/t/f`), false);
  fs.rmdirSync(`${H}/t/r2`, { recursive: true });
  assert.equal(fs.existsSync(`${H}/t/r2`), false);
  const temporary = fs.mkdtempDisposableSync('/tmp/d-');
  temporary.remove();
  assert.equal(fs.existsSync(temporary.path), false);
  fs.mkdirSync(`${H}/t/p/s`, { recursive: true });
  await fs.promises.rm(`${H}/t/p`, { recursive: true });
  assert.equal(fs.existsSync(`${H}/t/p`), false);
});
await check('links a copy made, and a tree that moved', () => {
  // cpSync points each link it copies at the original's target, by an absolute path.
  if (!fs.existsSync(`${H}/copied`)) {
    fs.mkdirSync(`${H}/copy/d`, { recursive: true });
    fs.writeFileSync(`${H}/copy/d/f`, 'x');
    fs.symlinkSync('d/f', `${H}/copy/l`);
    fs.cpSync(`${H}/copy`, `${H}/copied`, { recursive: true });
  }
  assert.equal(fs.readlinkSync(`${H}/copied/l`), '../copy/d/f');
  assert.equal(fs.readFileSync(`${H}/copied/l`, 'utf8'), 'x');
});
await check('SQLite', () => {
  for (const mode of ['DELETE', 'WAL']) {
    const file = `${H}/t/${mode}.db`;
    const db = new DatabaseSync(file);
    db.exec(`PRAGMA journal_mode=${mode}`);
    db.exec('create table t(a)');
    db.exec('insert into t values(1)');
    db.exec('insert into t values(2)');
    assert.equal(db.prepare('select count(*) c from t').get().c, 2);
    db.close();
    assert.equal(fs.existsSync(`${file}-journal`), false);
    const again = new DatabaseSync(file, { readOnly: true });
    assert.equal(again.prepare('select count(*) c from t').get().c, 2);
    again.close();
  }
});
await check('modules', async () => {
  fs.writeFileSync(`${H}/t/m.mjs`, 'export const u = import.meta.url;');
  assert.equal((await import(`${H}/t/m.mjs`)).u, `file://${H}/t/m.mjs`);
  fs.mkdirSync(`${H}/t/node_modules/p`, { recursive: true });
  fs.writeFileSync(`${H}/t/node_modules/p/index.js`, 'exports.f = __filename;');
  assert.equal(createRequire(`${H}/t/x.js`)('p').f, `${H}/t/node_modules/p/index.js`);
  assert.equal((await import(`${H}/t/node_modules/p/index.js`)).default.f, `${H}/t/node_modules/p/index.js`);
});
await check('every thread gets the libc++ entry points', async () => {
  const body = `import fs from 'node:fs'; import { parentPort } from 'node:worker_threads'; fs.mkdirSync('${H}/t/w/s', { recursive: true }); fs.rmSync('${H}/t/w', { recursive: true }); parentPort.postMessage(fs.existsSync('${H}/t/w'));`;
  fs.writeFileSync(`${H}/t/w.mjs`, body);
  for (const options of [{}, { execArgv: [] }, { env: { A: '1' } }]) {
    const worker = new Worker(`${H}/t/w.mjs`, options);
    assert.equal(await new Promise((resolve, reject) => { worker.once('message', resolve); worker.once('error', reject); }), false, JSON.stringify(options));
  }
});
await check('an emulated child', async () => {
  const run = (command, cwd = `${H}/t`) => new Promise((resolve) => childProcess.exec(command, { cwd }, (error, stdout, stderr) => resolve({ code: error?.code ?? 0, out: stdout + stderr })));
  assert.equal((await run('pwd')).out.trim(), `${H}/t`);
  assert.equal((await run('echo ~')).out.trim(), H);
  const node = await run(`node -e "const fs=require('fs'); fs.writeFileSync('c','x'); fs.rmSync('c'); console.log(fs.existsSync('c'), require('os').homedir())"`);
  assert.equal(node.out.trim(), `false ${H}`);
  assert.ok((await run('ls /')).out.includes('home'));
  assert.ok((await run('cat /etc/hosts')).out.includes('localhost'));
  // The file `node` is given is the program, which a script asks before it does its work.
  // worker-main.mjs gets that from Module.runMain, which Node does not document.
  fs.writeFileSync(`${H}/t/main.js`, 'console.log(require.main === module, require.main?.filename);');
  fs.writeFileSync(`${H}/t/main.mjs`, 'console.log(import.meta.main, import.meta.url);');
  assert.equal((await run('node main.js')).out.trim(), `true ${H}/t/main.js`);
  assert.equal((await run('node main.mjs')).out.trim(), `true file://${H}/t/main.mjs`);
  // A forked child ends when its work is done, and one that listens on the channel
  // ends when its parent closes it. One still there after 10 s is killed.
  fs.writeFileSync(`${H}/t/forked.js`, 'if (process.argv[2]) process.on("message", (m) => process.send(m + 1));');
  const ending = (child) => new Promise((resolve) => {
    const timer = setTimeout(() => child.kill(), 10000);
    child.on('exit', (code, signal) => { clearTimeout(timer); resolve(signal ?? code); });
  });
  assert.equal(await ending(childProcess.fork(`${H}/t/forked.js`)), 0);
  const listening = childProcess.fork(`${H}/t/forked.js`, ['listen']);
  listening.on('message', (reply) => { assert.equal(reply, 2); listening.disconnect(); });
  listening.send(1);
  assert.equal(await ending(listening), 0);
  // fork() starts the child with the execArgv it is given: a preload named there runs
  // before the script.
  fs.writeFileSync(`${H}/t/early.cjs`, 'globalThis.early = "preloaded";');
  fs.writeFileSync(`${H}/t/shows.js`, 'process.send(globalThis.early ?? "no preload");');
  const optioned = childProcess.fork(`${H}/t/shows.js`, [], { cwd: `${H}/t`, execArgv: ['-r', './early.cjs', '--max-old-space-size=128'] });
  const shown = [];
  optioned.on('message', (message) => shown.push(message));
  assert.equal(await ending(optioned), 0);
  assert.deepEqual(shown, ['preloaded']);
  // A 'beforeExit' listener that prints is called once, and again when it gave the child
  // more to do. What it printed keeps the child's thread until it is read, and Node then
  // emits the event once more: worker-main.mjs keeps that one from the listeners, in a
  // process.emit Node calls by that name, by what process.getActiveResourcesInfo() lists.
  // A child that prints without end is stopped after 10 s.
  const leaving = (command) => new Promise((resolve) => {
    childProcess.exec(command, { cwd: `${H}/t`, timeout: 10000 }, (error, stdout) => resolve(error ? `${error.signal ?? error.code}: ${stdout.slice(0, 40)}` : stdout));
  });
  fs.writeFileSync(`${H}/t/leaving.mjs`, "let n = 0; process.on('beforeExit', () => { console.log('bye', ++n); if (n === 1) setTimeout(() => console.log('timer'), 20); });");
  assert.equal(await leaving(`node -e "process.on('beforeExit', () => console.log('bye'))"`), 'bye\n');
  assert.equal(await leaving('node leaving.mjs'), 'bye 1\ntimer\nbye 2\n');
  // What a child wrote reaches a reader slower than the child, to the end. The child's
  // thread is gone long before: this thread took its output over, and the stream the
  // reader has ends when all of that has gone through it. One that has not ended after
  // 10 s is given up on.
  fs.writeFileSync(`${H}/t/lines.js`, 'for (let i = 0; i < 100; i++) console.log("x".repeat(19990) + String(i).padStart(9));');
  const printer = childProcess.spawn('node', ['lines.js'], { cwd: `${H}/t`, stdio: ['ignore', 'pipe', 'inherit'] });
  const read = { bytes: 0, end: '' };
  const reader = new Writable({
    write(chunk, _encoding, callback) {
      read.bytes += chunk.length;
      read.end = (read.end + chunk).slice(-10);
      setTimeout(callback, 2);
    },
  });
  printer.stdout.pipe(reader);
  await new Promise((resolve) => {
    const timer = setTimeout(resolve, 10000);
    reader.on('finish', () => { clearTimeout(timer); resolve(); });
  });
  assert.deepEqual(read, { bytes: 2000000, end: '       99\n' });
  // A child that grows past its --max-old-space-size ends alone, and says why. The cap
  // is not V8's: as the limit of the child's thread it ended the whole process when the
  // table of a Map doubled past it. The thread that started the child watches its heap
  // (node-worker.mjs). One still there after 10 s is killed.
  const grown = await new Promise((resolve) => {
    childProcess.exec(`node --max-old-space-size=64 -e "const m = new Map(); for (let i = 0; ; i++) m.set('key' + i, { i })"`, { cwd: `${H}/t`, timeout: 10000 }, (error, stdout, stderr) => resolve({ code: error?.signal ?? error?.code ?? 0, stderr }));
  });
  assert.equal(grown.code, 1);
  assert.match(grown.stderr, /ERR_WORKER_OUT_OF_MEMORY/);
  // exec, execFile and the synchronous ones stop a child whose output passes maxBuffer,
  // 1 MB when the caller names none, as Node does: the child's thread is ended while it
  // prints, and the caller has what was read. One still there after 10 s is killed.
  const flood = "for (let i = 0; i < 3000; i++) console.log('x'.repeat(999))";
  const cut = await new Promise((resolve) => {
    childProcess.execFile('node', ['-e', flood], { cwd: `${H}/t`, timeout: 10000 }, (error, stdout) => resolve({ code: error?.code, length: stdout.length }));
  });
  assert.deepEqual(cut, { code: 'ERR_CHILD_PROCESS_STDIO_MAXBUFFER', length: 1048576 });
  const cutSync = childProcess.spawnSync('node', ['-e', flood], { cwd: `${H}/t`, timeout: 10000 });
  assert.deepEqual([cutSync.error?.code, cutSync.status, cutSync.signal], ['ENOBUFS', null, 'SIGTERM']);
  assert.ok(cutSync.stdout.length > 1048576 && cutSync.stdout.length <= 1048576 + 65536, `${cutSync.stdout.length} bytes`);
  // The code of -e is a script in the global scope, or an ES module when it has the
  // syntax of one. worker-main.mjs runs the first from a module compiled as the file
  // `<cwd>/[eval]`, which Node does not document, and hands Node the source of the
  // second through module.registerHooks. Both find what the code imports from its directory.
  fs.writeFileSync(`${H}/t/local.mjs`, 'export const local = "local.mjs";');
  assert.equal((await run('node -p "var a = 1; [globalThis.a, typeof require, typeof os.homedir, __filename].join()"')).out.trim(), '1,function,function,[eval]');
  assert.equal((await run(`node -e "import('./local.mjs').then(({ local }) => console.log(local))"`)).out.trim(), 'local.mjs');
  assert.equal((await run(`node -e "import { local } from './local.mjs'; console.log(local, await 1, import.meta.url)"`)).out.trim(), `local.mjs 1 file://${H}/t/[eval1]`);
  const syntax = await run('node -e "const a = ;"');
  assert.equal(syntax.code, 1);
  assert.ok(syntax.out.startsWith('[eval]:1\nconst a = ;\n'), syntax.out);
  // --check compiles a file and runs nothing. An ES module is parsed by vm.SourceTextModule,
  // which the child's Worker has under --experimental-vm-modules, and the line of its syntax
  // error is the one vm adds to an error that leaves a script it runs.
  fs.writeFileSync(`${H}/t/checked.mjs`, 'import fs from "node:fs";\nconsole.log("checked.mjs ran");\n');
  fs.writeFileSync(`${H}/t/refused.mjs`, 'import fs from "node:fs";\nexport const = 1;\n');
  assert.deepEqual(await run('node --check main.js'), { code: 0, out: '' });
  assert.deepEqual(await run('node --check checked.mjs'), { code: 0, out: '' });
  const refused = await run('node --check refused.mjs');
  assert.equal(refused.code, 1);
  assert.ok(refused.out.startsWith(`${H}/t/refused.mjs:2\nexport const = 1;\n             ^\n\nSyntaxError: Unexpected token '='\n`), refused.out);
  // Its preloads run before it, found from its directory, which is not this thread's.
  // worker-main.mjs gets --require from Module._preloadModules and --import from a
  // module compiled as the file `<cwd>/`, and Node documents neither.
  const dir = `${H}/t/preloads`;
  const note = (name) => `(globalThis.ran ??= []).push(${JSON.stringify(name)});`;
  fs.mkdirSync(`${dir}/node_modules/pkg`, { recursive: true });
  fs.writeFileSync(`${dir}/node_modules/pkg/package.json`, JSON.stringify({ name: 'pkg', exports: { custom: './custom.cjs', import: './imported.mjs', require: './required.cjs' } }));
  fs.writeFileSync(`${dir}/node_modules/pkg/custom.cjs`, note('pkg, custom'));
  fs.writeFileSync(`${dir}/node_modules/pkg/imported.mjs`, note('pkg, imported'));
  fs.writeFileSync(`${dir}/node_modules/pkg/required.cjs`, note('pkg, required'));
  fs.writeFileSync(`${dir}/pre.cjs`, note('pre.cjs'));
  fs.writeFileSync(`${dir}/pre.mjs`, note('pre.mjs'));
  fs.writeFileSync(`${dir}/ran.js`, 'console.log(globalThis.ran.join("; "), require.main === module);');
  assert.equal((await run('node --import ./pre.mjs --import=pkg -r ./pre.cjs --require pkg ran.js', dir)).out.trim(), 'pre.cjs; pkg, required; pre.mjs; pkg, imported true');
  assert.equal((await run('node -C custom -r pkg -p "globalThis.ran.join()"', dir)).out.trim(), 'pkg, custom');
  const missing = await run('node -r ./nope.cjs ran.js', dir);
  assert.equal(missing.code, 1);
  assert.ok(missing.out.startsWith("Error: Cannot find module './nope.cjs'\nRequire stack:\n- internal/preload\n"), missing.out);
  assert.ok((await run('node --import ./nope.mjs ran.js', dir)).out.includes(`Cannot find module '${dir}/nope.mjs' imported from ${dir}/\n`));
  assert.deepEqual(await run('node --import', dir), { code: 9, out: 'node: --import requires an argument\n' });
  // Its --env-file is read from that directory too, under the variables it already has.
  fs.writeFileSync(`${dir}/.env`, 'FROM_FILE="in the file, "\nHOME=elsewhere\n');
  assert.equal((await run('node --env-file=.env -p "process.env.FROM_FILE + process.env.HOME"', dir)).out.trim(), `in the file, ${H}`);
  assert.deepEqual(await run('node --env-file nope.env -p 1', dir), { code: 9, out: 'node: nope.env: not found\n' });
  // --loader is module.register(), which starts Node's hooks thread for this child.
  fs.writeFileSync(`${dir}/loader.mjs`, `export async function resolve(specifier, context, next) {
    return specifier === 'made:up' ? { url: 'data:text/javascript,export default "from the loader"', shortCircuit: true } : next(specifier, context);
  }`);
  fs.writeFileSync(`${dir}/uses.mjs`, 'import word from "made:up"; console.log(word);');
  assert.equal((await run('node --loader ./loader.mjs uses.mjs', dir)).out.trim(), 'from the loader');
  // A program may start node with its own process.execArgv, as test runners do for their
  // workers. In a child that names the preloads every child's thread starts with, a second
  // time: they are loaded already, and the paths fs.rmSync is given are made real only once.
  fs.writeFileSync(`${dir}/again.js`, `
    const code = "const fs = require('fs'); fs.mkdirSync('d/e', { recursive: true }); fs.rmSync('d', { recursive: true }); require('pkg'); console.log(fs.existsSync('d'), globalThis.ran.join())";
    process.stdout.write(require('node:child_process').execFileSync(process.execPath, [...process.execArgv, '-e', code]));
  `);
  assert.equal((await run('node -C custom again.js', dir)).out.trim(), 'false pkg, custom');
  // An option Node refuses ends the child as it ends Node, not the thread that starts it.
  assert.deepEqual(await run('node --unhandled-rejections=sometimes ran.js', dir), { code: 9, out: 'node: invalid value for --unhandled-rejections\n' });
  // A Worker throws on an option it does not take: this Node's takes each one node-worker.mjs hands on.
  const values = {
    '--conditions': 'custom', '-C': 'custom', '--disable-warning': 'DEP0005', '--unhandled-rejections': 'strict',
    '--dns-result-order': 'ipv4first', '--max-http-header-size': '8192', '--network-family-autoselection-attempt-timeout': '500',
  };
  assert.deepEqual(Object.keys(values).sort(), [...WORKER_VALUES].sort());
  for (const flags of [...[...WORKER_FLAGS].map((flag) => [flag]), ...Object.entries(values)]) {
    const child = startNodeWorker({ code: 'process.exitCode = 42', flags, cwd: dir });
    child.stdout.resume();
    child.stderr.resume();
    assert.equal(await child.exited, 42, flags.join(' '));
  }
});
await check('a Unix socket under a long real path', async () => {
  const file = '/tmp/conformance.sock';
  const server = net.createServer((socket) => socket.end('hi'));
  await new Promise((resolve, reject) => { server.once('error', reject); server.listen(file, resolve); });
  assert.ok(fs.existsSync(file));
  const reply = await new Promise((resolve, reject) => {
    const client = net.connect(file);
    let text = '';
    client.on('data', (chunk) => { text += chunk; });
    client.on('end', () => resolve(text));
    client.on('error', reject);
  });
  assert.equal(reply, 'hi');
  await new Promise((resolve) => server.close(resolve));
});
await check('pnpm, and a tree that moved', async () => {
  const profile = `${H}/.dsh/profiles/p`;
  const pnpm = (...args) => new Promise((resolve) => {
    const child = childProcess.spawn('pnpm', [...args, '--reporter=append-only'], { cwd: profile, env: { ...process.env, CI: '1', pnpm_config_confirm_modules_purge: 'false' } });
    let out = '';
    child.stdout?.on('data', (chunk) => { out += chunk; });
    child.stderr?.on('data', (chunk) => { out += chunk; });
    child.on('close', (code) => resolve({ code, out }));
  });
  const second = fs.existsSync(`${profile}/package.json`);
  if (!second) {
    fs.mkdirSync(profile, { recursive: true });
    fs.mkdirSync(`${H}/Documents/plugin`, { recursive: true });
    fs.writeFileSync(`${profile}/package.json`, '{"name":"profile","private":true,"version":"0.0.0"}');
    fs.writeFileSync(`${H}/Documents/plugin/package.json`, '{"name":"plugin","version":"1.0.0","type":"module","main":"index.mjs"}');
    fs.writeFileSync(`${H}/Documents/plugin/index.mjs`, 'export const where = import.meta.url;');
    for (const name of ['hello', 'bye']) {
      fs.mkdirSync(`${H}/pack/${name}/package`, { recursive: true });
      fs.writeFileSync(`${H}/pack/${name}/package/package.json`, `{"name":"${name}","version":"1.0.0","main":"index.js"}`);
      fs.writeFileSync(`${H}/pack/${name}/package/index.js`, `module.exports = '${name}';`);
      assert.equal((await new Promise((resolve) => childProcess.exec(`tar -czf ${H}/${name}.tgz -C ${H}/pack/${name} package`, (error) => resolve(error?.code ?? 0)))), 0);
    }
  }
  const steps = second ? [['add', `file:${H}/bye.tgz`], ['update', 'plugin']] : [['add', `file:${H}/hello.tgz`], ['add', `link:${H}/Documents/plugin`]];
  for (const step of steps) {
    const result = await pnpm(...step);
    assert.equal(result.code, 0, `${step.join(' ')}: ${result.out.slice(-400)}`);
  }
  assert.equal(createRequire(`${profile}/x.js`)('hello'), 'hello');
  assert.equal((await import(`${profile}/node_modules/plugin/index.mjs`)).where, `file://${H}/Documents/plugin/index.mjs`);
  assert.match(fs.readFileSync(`${profile}/node_modules/.modules.yaml`, 'utf8'), /"storeDir": "\/home\/dsh\//);
  if (second) assert.equal(createRequire(`${profile}/x.js`)('bye'), 'bye');
});
await check('nothing on disk names a real path', () => {
  assert.deepEqual(scan(H), { hits: [], links: 0 });
});
console.log(failed ? `${failed} failed` : 'all passed');
process.exit(failed ? 1 : 0);
