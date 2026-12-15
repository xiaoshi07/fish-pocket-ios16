// Python for the in-process execution world: CPython embedded in the app
// (native/python), each process a subinterpreter on a thread of its own with
// pipes for its standard streams. This module decides which commands are
// Python, starts them, and gives the engine their streams. On a development
// machine there is no binding and Python is simply not a command.
//
// What runs as Python: `python`, `python3`, `python3.X` (from PATH when a venv
// is active, else the app's), `pip`/`pip3` (a venv's script, else `python -m
// pip`), files whose `#!` line names Python (`#!/usr/bin/env python3`, a venv's
// bin/python), and the console-script launchers boot.py has pip write. boot.py
// mirrors these rules for subprocess.
//
// Inside a shell script just-bash runs any file it finds as bash. So the
// app's python3 (which venvs link to as bin/python) is an sh script handing
// its arguments to the python3 command along with its own path, and pip's
// console scripts are sh launchers (boot.py).
import fs from 'node:fs';
import path from 'node:path';
import tls from 'node:tls';
import { fileURLToPath } from 'node:url';
import { simpleWords } from '../direct.mjs';
import { collect, startNativeProcess } from '../native-process.mjs';

const VERSION = '3.15';
const PYTHON_NAMES = new Set(['python', 'python3', `python${VERSION}`]);
const PIP_NAMES = new Set(['pip', 'pip3', `pip${VERSION}`]);
const SHELLS = new Set(['sh', 'bash', 'dash', 'zsh']);
/** The app bundle as the engine sees it: this file is in <bundle>/nodejs-project/runtime/python. */
const BUNDLE = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../../..');
const HOME = process.env.HOME || '/home/dsh';
/** sys.prefix outside a venv: pip installs here (bin/, lib/python3.X/site-packages). */
export const PREFIX = `${HOME}/.local`;
/** The app's python3: a placeholder file, so venvs can link to it and PATH lookups find it. */
export const EXECUTABLE = `${PREFIX}/bin/python3`;
const CAFILE = `${HOME}/.cache/fish-pocket/python/cacert.pem`;
/** What the placeholder executable says: run as a script, it is `python3` as itself. */
const STUB = [
  '#!/bin/sh',
  '# Fish Pocket runs Python inside the app. This file gives it a path (venvs link to',
  "# it); run as a script, it hands its arguments to the app's python3 as itself.",
  'DSH_PYTHON_EXECUTABLE="$0" /bin/python3 "$@"',
  '',
].join('\n');
/** The marker line of a console-script launcher (boot.py). */
const ENTRY_MARK = '# dsh-python-entry: ';

let cached;

function binding() {
  if (cached !== undefined) return cached;
  cached = null;
  try {
    cached = process._linkedBinding('dsh_python');
  } catch {
    return cached;
  }
  try {
    prepare();
    cached.configure({
      boot: fileURLToPath(new URL('./boot.py', import.meta.url)),
      stdlib: `${BUNDLE}/python/lib/python${VERSION}`,
      executable: EXECUTABLE,
      prefix: PREFIX,
      cafile: CAFILE,
    });
  } catch (error) {
    process.stderr.write(`python: ${error?.message ?? error}\n`);
    cached = null;
  }
  return cached;
}

/** The placeholder executables and the certificate bundle (Node's roots, which ssl then trusts). */
function prepare() {
  const bin = path.dirname(EXECUTABLE);
  fs.mkdirSync(bin, { recursive: true });
  let stub;
  try { stub = fs.readFileSync(EXECUTABLE, 'utf8'); } catch {}
  if (stub !== STUB) fs.writeFileSync(EXECUTABLE, STUB, { mode: 0o755 });
  for (const name of ['python', `python${VERSION}`]) {
    try { fs.symlinkSync('python3', path.join(bin, name)); } catch {}
  }
  const pem = `${tls.rootCertificates.join('\n')}\n`;
  let current;
  try { current = fs.readFileSync(CAFILE, 'utf8'); } catch {}
  if (current !== pem) {
    fs.mkdirSync(path.dirname(CAFILE), { recursive: true });
    fs.writeFileSync(CAFILE, pem);
  }
}

export function pythonAvailable() {
  return binding() !== null;
}

/** Names the shell gets as commands. */
export const PYTHON_COMMANDS = [...PYTHON_NAMES, ...PIP_NAMES];

function isFile(file) {
  try { return fs.statSync(file).isFile(); } catch { return false; }
}

function lookup(program, cwd, env) {
  if (program.includes('/')) return path.resolve(cwd, program);
  for (const dir of (env.PATH ?? '').split(':')) {
    if (!dir) continue;
    const candidate = path.resolve(cwd, dir, program);
    if (isFile(candidate)) return candidate;
  }
  return undefined;
}

function firstLines(file) {
  try {
    const fd = fs.openSync(file, 'r');
    try {
      const buffer = Buffer.alloc(4096);
      return buffer.subarray(0, fs.readSync(fd, buffer, 0, buffer.length, 0)).toString('utf8').split('\n');
    } finally { fs.closeSync(fd); }
  } catch { return ['']; }
}

/** The Python executable a program name stands for: its file on PATH (a venv's), else the app's. */
function interpreter(program, cwd, env) {
  const found = lookup(program, cwd, env);
  return found && isFile(found) ? found : EXECUTABLE;
}

/**
 * Plan argv (or a simple `sh -c` line) as one Python process, if it is one.
 * @returns {{ executable: string, argv: string[], env: object } | undefined}
 */
export function planPython(argv, { cwd, env }) {
  if (!pythonAvailable()) return undefined;
  let words = argv;
  const assignments = {};
  if (SHELLS.has(path.basename(argv[0] ?? ''))) {
    const c = argv.indexOf('-c');
    if (c < 0 || argv[c + 1] === undefined) return undefined;
    words = simpleWords(argv[c + 1]);
    if (words === undefined) return undefined;
  }
  while (words.length > 0 && /^[A-Za-z_][A-Za-z0-9_]*=/.test(words[0])) {
    const [key, ...value] = words[0].split('=');
    assignments[key] = value.join('=');
    words = words.slice(1);
  }
  if (words.length === 0) return undefined;
  const runEnv = { ...env, ...assignments };
  const [program, ...args] = words;
  const base = path.basename(program);
  if (PYTHON_NAMES.has(base)) return { executable: interpreter(program, cwd, runEnv), argv: [program, ...args], env: runEnv };
  const file = lookup(program, cwd, runEnv);
  if (!file || !isFile(file)) {
    if (PIP_NAMES.has(base) && !program.includes('/')) return { executable: EXECUTABLE, argv: [program, '-m', 'pip', ...args], env: runEnv };
    return undefined;
  }
  const [line, second = ''] = firstLines(file);
  if (!line.startsWith('#!')) return undefined;
  if (line.trim() === '#!/bin/sh' && second.startsWith(ENTRY_MARK)) {
    let launcher;
    try { launcher = JSON.parse(second.slice(ENTRY_MARK.length)); } catch { return undefined; }
    const executable = isFile(launcher.python) ? launcher.python : EXECUTABLE;
    return { executable, argv: [program, '-c', launcher.code, file, ...args], env: runEnv };
  }
  let shebang = line.slice(2).trim().split(/\s+/);
  let executable;
  if (path.basename(shebang[0] ?? '') === 'env') {
    shebang = shebang.slice(1).filter((word) => word !== '-S');
    if (!PYTHON_NAMES.has(path.basename(shebang[0] ?? ''))) return undefined;
    executable = interpreter(shebang[0], cwd, runEnv);
  } else {
    if (!PYTHON_NAMES.has(path.basename(shebang[0] ?? ''))) return undefined;
    executable = isFile(shebang[0]) ? shebang[0] : EXECUTABLE;
  }
  return { executable, argv: [program, ...shebang.slice(1), file, ...args], env: runEnv };
}

/**
 * Top-level modules that load only in the app's shared Python interpreter, or
 * import ones that do (native/python/python.c, "the shared interpreter"). A
 * program that imports one runs there, one at a time with the others that do;
 * the rest run each in a subinterpreter of their own, side by side. Mirrors
 * SHARED_MODULES in boot.py, which decides the same for Python's children.
 */
export const SHARED_MODULES = new Set(['numpy', 'pandas', 'lxml', 'PIL', 'docx', 'pptx']);
const IMPORT = /(?:^|;)[ \t]*(?:from[ \t]+([A-Za-z_][\w.]*)[ \t]+import\b|import[ \t]+([^\n#;]+))/gm;
const SCAN_BYTES = 512 * 1024;
const SCAN_FILES = 20;

function readSource(file) {
  try {
    const fd = fs.openSync(file, 'r');
    try {
      const buffer = Buffer.alloc(Math.min(SCAN_BYTES, fs.fstatSync(fd).size));
      return buffer.subarray(0, fs.readSync(fd, buffer, 0, buffer.length, 0)).toString('utf8');
    } finally { fs.closeSync(fd); }
  } catch { return undefined; }
}

/** Whether source imports a shared module, itself or through a module of its own directory. */
function importsShared(source, directory, seen) {
  for (const match of source.matchAll(IMPORT)) {
    const names = match[1] ? [match[1]] : match[2].split(',').map((n) => n.trim().split(/\s+/)[0]).filter(Boolean);
    for (const name of names) {
      const top = name.split('.')[0];
      if (SHARED_MODULES.has(top)) return true;
      if (seen.has(top) || seen.size >= SCAN_FILES || directory === undefined) continue;
      seen.add(top);
      for (const candidate of [path.join(directory, `${top}.py`), path.join(directory, top, '__init__.py')]) {
        if (fileImportsShared(candidate, seen)) return true;
      }
    }
  }
  return false;
}

function fileImportsShared(file, seen) {
  const source = readSource(file);
  return source !== undefined && importsShared(source, path.dirname(path.resolve(file)), seen);
}

/**
 * Whether python's arguments (after the program name) start a program for the
 * shared interpreter: the script, -c code or -m module imports a shared module,
 * or DSH_PYTHON_SHARED=1 says so (for one that imports them only indirectly).
 */
export function wantsShared(args, cwd, env) {
  if (env?.DSH_PYTHON_SHARED === '1') return true;
  let i = 0;
  scan: while (i < args.length) {
    const arg = args[i];
    if (arg === '--') { i += 1; break; }
    if (!arg.startsWith('-') || arg === '-') break;
    for (let j = 1; j < arg.length; j += 1) {
      if (!'cmWX'.includes(arg[j])) continue;
      const value = arg.slice(j + 1) || (args[i + 1] ?? '');
      if (arg[j] === 'c') return importsShared(value, cwd, new Set());
      if (arg[j] === 'm') return SHARED_MODULES.has(value.split('.')[0]) || importsShared(`import ${value}`, cwd, new Set());
      if (!arg.slice(j + 1)) i += 1;
      i += 1;
      continue scan;
    }
    i += 1;
  }
  if (i < args.length && args[i] !== '-') return fileImportsShared(path.join(cwd, args[i]), new Set());
  return false;
}

/** Start a planned Python process: streams and an exit promise (native-process.mjs). */
export function startPython({ executable, argv, cwd, env }) {
  const python = binding();
  if (!python) throw new Error('python is not available');
  const where = path.resolve('/', cwd ?? '/');
  return startNativeProcess(python, {
    argv: argv.map(String),
    executable,
    cwd: where,
    env: Object.entries(env ?? {}).filter(([, value]) => typeof value === 'string').map(([key, value]) => `${key}=${value}`),
    shared: wantsShared(argv.slice(1).map(String), where, env ?? {}),
  });
}

/**
 * Python as just-bash commands. Inside a shell script the interpreter takes a
 * command's output when it exits, so this collects it (native-process.mjs); a
 * top-level `python3 …` goes through planPython instead and streams.
 */
export function pythonCommands(defineCommand, decode) {
  return PYTHON_COMMANDS.map((name) => defineCommand(name, async (args, ctx) => {
    const cwd = path.resolve('/', ctx.cwd);
    const env = { ...Object.fromEntries(ctx.env), ...ctx.exportedEnv };
    // From a placeholder executable (a venv's bin/python): Python as that file.
    const as = env.DSH_PYTHON_EXECUTABLE;
    delete env.DSH_PYTHON_EXECUTABLE;
    const plan = as ? { executable: path.resolve(cwd, as), argv: [as, ...args], env } : planPython([name, ...args], { cwd, env });
    if (!plan) return { stdout: '', stderr: `${name}: command not found\n`, exitCode: 127 };
    return collect(startPython({ ...plan, cwd }), ctx, decode);
  }));
}
