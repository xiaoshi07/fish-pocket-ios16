// The just-bash interpreter itself, with what it needs from us that is plain
// JavaScript: the filesystem view (and its confinement), rg's ripgrep
// compatibility and `trap`. Nothing here reaches the app's native addons, so a
// shell worker (shell-worker.mjs) loads it without them; the commands that do
// need the engine are added by the caller (shell.mjs).
import path from 'node:path';
import { Bash, InMemoryFs, MountableFs, OverlayFs, ReadWriteFs, defineCommand } from 'just-bash';

/** Keep only the outermost of nested roots, sorted: one key per confinement. */
export function normalizeWritable(writable) {
  // Mounts cannot nest; a root inside another granted root is already covered.
  return writable?.filter((root) => !writable.some((other) => other !== root && root.startsWith(`${other}/`))).sort();
}

/** The cache key of a (normalized) confinement. */
export const writableKey = (writable) => (writable === undefined ? '*' : JSON.stringify(writable));

/** The largest file the interpreter's filesystems read (just-bash's default, named here for rg). */
const READ_LIMIT = 10 * 1024 * 1024;

/**
 * An rg result with the files over READ_LIMIT that it found under a searched
 * directory turned from errors into notes; with no other error left, an exit
 * status of 2 becomes the one for its matches. A file the caller named stays
 * an error, saying why.
 */
async function skipLargeFiles({ stdout, stderr, exitCode }, args, ctx) {
  const cwd = path.resolve('/', ctx.cwd);
  let failed = false;
  const lines = [];
  for (const line of stderr.split('\n').filter(Boolean)) {
    const unread = /^rg: (.+): Unable to read file$/.exec(line);
    let size = 0;
    if (unread) {
      try { size = (await ctx.fs.stat(path.resolve(cwd, unread[1]))).size; } catch { /* gone: an error as reported */ }
    }
    if (size <= READ_LIMIT) {
      lines.push(line);
      failed = true;
    } else if (args.includes(unread[1])) {
      lines.push(`rg: ${unread[1]}: over 10 MB, more than shell commands read; search it with Node or Python`);
      failed = true;
    } else {
      lines.push(`rg: ${unread[1]}: skipped, over 10 MB`);
    }
  }
  const matched = args.includes('--json') ? stdout.includes('"type":"match"') : stdout.length > 0;
  return { stderr: lines.map((line) => `${line}\n`).join(''), exitCode: exitCode !== 2 || failed ? exitCode : matched ? 0 : 1 };
}

/** Where the character class opening at `start` closes (its `]`), or -1. */
function classEnd(glob, start) {
  let i = start + 1;
  if (glob[i] === '!' || glob[i] === '^') i++;
  if (glob[i] === ']') i++;
  while (i < glob.length && glob[i] !== ']') i++;
  return i < glob.length ? i : -1;
}

/**
 * The alternatives of a glob's braces, nested ones too: `*.{ts,tsx}` is
 * `*.ts` and `*.tsx`. Escaped characters stay escaped; a brace that is never
 * closed is a plain character. At most 64.
 */
function braces(glob) {
  let depth = 0;
  let open = -1;
  let commas = [];
  for (let i = 0; i < glob.length; i++) {
    const c = glob[i];
    if (c === '\\') { i++; continue; }
    if (c === '[') {
      const close = classEnd(glob, i);
      if (close > 0) { i = close; continue; }
    }
    if (c === '{') {
      if (depth++ === 0) { open = i; commas = []; }
    } else if (c === '}' && depth > 0 && --depth === 0) {
      const parts = [...commas, i].map((stop, k) => glob.slice(k === 0 ? open + 1 : commas[k - 1] + 1, stop));
      const out = [];
      for (const part of parts) {
        for (const alternative of braces(`${glob.slice(0, open)}${part}${glob.slice(i + 1)}`)) {
          if (out.push(alternative) === 64) return out;
        }
      }
      return out;
    } else if (c === ',' && depth === 1) {
      commas.push(i);
    }
  }
  return [glob];
}

/**
 * A glob in each form that matches what ripgrep's `**` does: as the first
 * directory of a glob, or one inside it, `**` also matches no directory at
 * all, where just-bash wants one. Without '/', a glob is matched against the
 * name at any depth, which is all a leading `**` directory adds.
 */
function zeroDirectories(glob) {
  if (glob.startsWith('**/') && glob.length > 3) {
    const rest = glob.slice(3);
    return rest.includes('/') ? [...innerDirectories(glob), ...zeroDirectories(rest)] : zeroDirectories(rest);
  }
  return innerDirectories(glob);
}

function innerDirectories(glob, from = 0) {
  const at = glob.indexOf('/**/', from);
  if (at < 0) return [glob];
  return [...innerDirectories(glob, at + 1), ...innerDirectories(`${glob.slice(0, at)}${glob.slice(at + 3)}`, at)];
}

/** A glob's escapes (`\*`) in the form just-bash reads: a one-character class. */
const unescaped = (glob) => glob.replace(/\\([\s\S])/g, (_, c) => ('*?['.includes(c) ? `[${c}]` : c));

/**
 * One ripgrep glob (.gitignore rules) as the globs just-bash's rg matches
 * the same paths with. just-bash turns a glob straight into a regular
 * expression: no braces, `**` must match a directory, and a trailing '/'
 * (directories only) is a '/' no path ends with. So braces are expanded,
 * `**` gets its no-directory forms, and a directory glob loses its '/',
 * marked `directories` for rgCommand to drop the files it then matches.
 * Unlike ripgrep it matches paths as printed, so for searches under an
 * absolute path a glob anchored to the current directory (one with a
 * '/' not at its end) gets an absolute form too.
 */
function ripgrepGlob(glob, cwd, absolute) {
  const not = glob.startsWith('!') ? '!' : '';
  const out = [];
  for (let alternative of braces(glob.slice(not.length))) {
    const directories = alternative.length > 1 && /[^\\]\/$/.test(alternative);
    if (directories) alternative = alternative.replace(/\/+$/, '');
    for (const form of zeroDirectories(alternative).map(unescaped)) {
      out.push({ glob: `${not}${form}`, directories });
      const anchored = form.startsWith('/') ? form.slice(1) : form.includes('/') && !form.startsWith('**') ? form : undefined;
      if (absolute && anchored !== undefined) {
        // just-bash reads a leading '/' as "from the root of the search", so the absolute form starts with two.
        out.push({ glob: `${not}/${cwd === '/' ? '' : cwd.replace(/[*?[]/g, (c) => `[${c}]`)}/${anchored}`, directories });
      }
    }
  }
  return out;
}

/** just-bash's rg's own reading of a glob (in its rg), for the files rgCommand drops. */
function globRegex(glob, ignoreCase) {
  let source = '^';
  for (let i = 0; i < glob.length; i++) {
    const c = glob[i];
    const close = c === '[' ? classEnd(glob, i) : -1;
    if (c === '*') {
      if (glob[i + 1] === '*') { source += '.*'; i++; } else source += '[^/]*';
    } else if (c === '?') {
      source += '[^/]';
    } else if (close > 0) {
      const cls = glob.slice(i, close + 1);
      source += cls.startsWith('[!') ? `[^${cls.slice(2)}` : cls;
      i = close;
    } else {
      source += c.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
    }
  }
  return new RegExp(`${source}$`, ignoreCase ? 'i' : '');
}

/**
 * A `--files` listing without the files that only a directory glob (one
 * that ended in '/', see ripgrepGlob) let in: ripgrep never matches a file
 * with one. Decided the way just-bash's rg does: the last glob that matches
 * the path or its name, `--iglob`s after `--glob`s.
 */
function directoriesOnly({ stdout, exitCode }, matchers, nul) {
  const ordered = [...matchers.filter((m) => !m.iglob), ...matchers.filter((m) => m.iglob)].map((m) => {
    const not = m.glob.startsWith('!');
    const body = not ? m.glob.slice(1) : m.glob;
    return { not, directories: m.directories, rooted: body.startsWith('/'), re: globRegex(body.startsWith('/') ? body.slice(1) : body, m.ignoreCase) };
  });
  const decide = (file, skipDirectories) => {
    const relative = file.replace(/^\.\//, '');
    const name = relative.split('/').pop() || relative;
    return ordered.findLast((m) => !(skipDirectories && m.directories) && (m.rooted ? m.re.test(relative) : m.re.test(name) || m.re.test(relative)));
  };
  const separator = nul ? '\0' : '\n';
  const files = stdout.split(separator).filter(Boolean).filter((file) => {
    const by = decide(file, false);
    if (by === undefined || by.not || !by.directories) return true;
    const otherwise = decide(file, true);
    return otherwise !== undefined && !otherwise.not;
  });
  return { stdout: files.map((file) => `${file}${separator}`).join(''), exitCode: files.length > 0 || exitCode !== 0 ? exitCode : 1 };
}

/** The options of just-bash's rg that take a value: their letters, and their long names. */
const RG_VALUE_LETTERS = 'gtTmefrdj';
const RG_VALUE_NAMES = ['glob', 'iglob', 'type', 'type-not', 'type-add', 'type-clear', 'max-count', 'color', 'regexp', 'file', 'replace', 'max-depth', 'max-filesize', 'context-separator', 'threads', 'ignore-file', 'pre', 'pre-glob'];

/**
 * The option of an argument of rg that takes a value, if it has one: its name
 * (a letter, or a long name), the value where the argument itself holds it,
 * and for a letter the switches written before it in that argument. As rg
 * reads them, ripgrep and just-bash's alike: `-nM30` is -n and -M 30, `-eM30`
 * is -e with M30 for a pattern, and an option written without its value has
 * the next argument for it, whatever that looks like. -M is --max-columns,
 * which is ripgrep's and not just-bash's.
 */
const RG_VALUED = new RegExp(`^-(?!-)([^${RG_VALUE_LETTERS}ABCM]*)([${RG_VALUE_LETTERS}ABCM])([\\s\\S]*)$`);
function rgValued(arg) {
  const long = /^--([^=]+)(?:=([\s\S]*))?$/.exec(arg);
  if (long) return [...RG_VALUE_NAMES, 'sort', 'max-columns'].includes(long[1]) ? { name: long[1], value: long[2], before: '' } : undefined;
  const [, before, name, value] = RG_VALUED.exec(arg) ?? [];
  return name ? { name, value: value || undefined, before } : undefined;
}

/** Nothing rg prints before the text of a line is longer: a path, and a few numbers. */
const RG_LEAD = 4096;

/**
 * Where the text starts in the lines just-bash's rg (3.6) prints for these
 * arguments: a function from a line to the index, -1 for a line that is not
 * a line of a file (the name over a file's lines under --heading, the
 * separator between groups). Undefined for a search that prints no lines of
 * files: --count, --files, --json and the like.
 *
 * rg marks the place nowhere and a line does not show it: a path can hold
 * `-12-`, a text can begin `10:20:`. So it is taken from what decides it.
 * - The arguments say whether a line begins with its file, and which numbers
 *   follow (byte offset, line, column), each with a colon after it; and
 *   whether the lines around a match are printed, which have a dash after
 *   their file and after their line number. They are read here the way
 *   just-bash's rg reads them, its defaults included: lines are numbered
 *   unless one file is named or -o is given (ripgrep numbers them for a
 *   terminal).
 * - Which file a line begins with, the disk says: the line goes on after it
 *   in one of those two ways, and it is a file. Where the line goes on as
 *   another name beside that file does (notes, and notes-2026-12-13.md), the
 *   longest that is a file: the other reading needs a text that begins as
 *   that name goes on. A line that begins with no file is none of this
 *   search's.
 */
async function rgTextStart(args, ctx, cwd) {
  const on = new Set();
  const paths = [];
  const context = { A: -1, B: -1, C: -1 };
  let numbered = true;
  let named = false; // -n: line numbers asked for by name
  let column = false;
  let separator = '--';
  let patterns = 0; // from -e and -f
  let patternsFromStdin = false;
  let pattern = false; // the first plain argument, taken as the pattern
  let ended = false;
  const valued = (option, value) => {
    if (['e', 'regexp', 'f', 'file'].includes(option)) patterns++;
    if ((option === 'f' || option === 'file') && value === '-') patternsFromStdin = true;
    if (option === 'context-separator') separator = value;
    if (option in context) context[option] = option === 'C' ? Number(value) : Math.max(context[option], Number(value));
  };
  const flag = (name) => {
    on.add(name);
    if (name === 'n' || name === 'line-number') named = numbered = true;
    if (name === 'N' || name === 'no-line-number') numbered = false;
    if (name === 'column' || name === 'vimgrep') column = numbered = true;
    if (name === 'no-column') column = false;
  };
  for (let i = 0; i < args.length; i++) {
    const arg = args[i];
    if (!ended && arg === '--') { ended = true; continue; }
    if (ended || arg === '-' || !arg.startsWith('-')) {
      // The pattern, when -e or -f gave none before it; after it, the paths.
      if (!pattern && patterns === 0) pattern = true; else paths.push(arg);
      continue;
    }
    if (arg.startsWith('--')) {
      const [, name, value] = /^--([^=]*)(?:=([\s\S]*))?$/.exec(arg);
      if (RG_VALUE_NAMES.includes(name)) valued(name, value ?? args[++i]);
      else if (name === 'sort') i += Number(value === undefined);
      else flag(name);
      continue;
    }
    // Letters, each a switch, up to one that takes a value: the rest of the argument, or the next one.
    for (let at = 1; at < arg.length; at++) {
      if (RG_VALUE_LETTERS.includes(arg[at]) || arg[at] in context) { valued(arg[at], arg.slice(at + 1) || args[++i]); break; }
      flag(arg[at]);
    }
  }
  const has = (...names) => names.some((name) => on.has(name));
  const stdin = paths.length === 0 && (ctx.stdinProvided || ctx.stdin?.length > 0) && !ctx.stdinUnavailable && !patternsFromStdin;
  // What it is given on standard input it prints as lines, whatever --json says.
  if (has('help', 'type-list', 'files', 'q', 'quiet', 'l', 'files-with-matches', 'files-without-match', 'c', 'count', 'count-matches') || (has('json') && !stdin)) return undefined;

  const known = new Map();
  const isFile = (name) => {
    if (!known.has(name)) known.set(name, ctx.fs.stat(path.resolve(cwd, name)).then((stat) => stat.isFile, () => false));
    return known.get(name);
  };
  const longer = new Map(); // of each directory: for what comes before a colon or a dash in a name, how the name goes on
  /** Whether the line goes on, after the file its first `at` characters name, as another name in that file's directory does. */
  const goesOn = async (line, at) => {
    const full = path.resolve(cwd, line.slice(0, at));
    const dir = path.dirname(full);
    if (!longer.has(dir)) {
      const rests = (names) => {
        const all = new Map();
        for (const name of names) {
          for (const { index } of name.matchAll(/[:-]/g)) all.set(name.slice(0, index), [...(all.get(name.slice(0, index)) ?? []), name.slice(index)]);
        }
        return all;
      };
      longer.set(dir, ctx.fs.readdir(dir).then(rests, () => new Map()));
    }
    return ((await longer.get(dir)).get(path.basename(full)) ?? []).some((rest) => line.startsWith(rest, at));
  };

  const one = !stdin && paths.length === 1 && await isFile(paths[0]);
  const names = !stdin && !has('I', 'no-filename') && (has('H', 'with-filename') || !one);
  const file = names && !has('heading');
  const only = has('o', 'only-matching');
  const lineNumbers = numbered && (stdin || named || column || has('vimgrep') || !(one || only));
  const n = Number(lineNumbers);
  const all = n + Number(has('b', 'byte-offset')) + Number(column);
  const multiline = has('U', 'multiline', 'multiline-dotall');
  const passthru = !multiline && has('passthru');
  const around = !passthru && Math.max(context.A, context.B, context.C) > 0; // -A, -B, -C at work
  // How many numbers a matching line has (or: at least, at most).
  let numbers = `${all}`;
  // Over several lines only a match's first has the offset and the column: numbers a later line's text begins with pass for them.
  if (multiline) numbers = `${n},${all}`;
  else if (passthru) numbers = `${n}`;
  else if (around) numbers = `${n + Number(only && column)}`;
  const matching = new RegExp(`${file ? ':' : ''}(?:\\d+:){${numbers}}`, 'y');
  // The lines that are no matches, where they are printed.
  const other = around || passthru ? new RegExp(`${file ? '-' : ''}${lineNumbers ? '\\d+-' : ''}`, 'y') : undefined;
  /** The index a line goes on to from `at` the way a matching line (or one around a match) does, or -1. */
  const after = (shape, line, at) => {
    if (!shape) return -1;
    shape.lastIndex = at;
    return shape.test(line) ? shape.lastIndex : -1;
  };
  // Under -o a match over several lines is printed as it is: nothing comes before its later lines.
  const bare = multiline && only ? 0 : -1;

  return async (line) => {
    // Between groups of lines apart in a file: the lines around matches, and matches over several lines.
    if ((around || multiline) && line === separator) return -1;
    if (!file) {
      const start = Math.max(after(matching, line, 0), after(other, line, 0), bare);
      // With no number before it, a file's name under --heading reads like a text.
      return start === 0 && names && line.length < RG_LEAD && await isFile(line) ? -1 : start;
    }
    let start = bare;
    for (let at = 0; at < line.length && at < RG_LEAD; at++) {
      const end = line[at] === ':' ? after(matching, line, at) : line[at] === '-' ? after(other, line, at) : -1;
      if (end < 0 || !(await isFile(line.slice(0, at)))) continue;
      start = end;
      if (!(await goesOn(line, at))) break;
    }
    return start;
  };
}

/**
 * ripgrep as DSH's search tools invoke it (dsh-tool-fs-search, through
 * shims/ripgrep.mjs), and as scripts do: just-bash's rg plus what it lacks —
 * `--no-config` (it reads no config anyway), `--sort=modified` for `--files`
 * (oldest first, like ripgrep), ripgrep's globs (see ripgrepGlob),
 * `--max-columns` or `-M` (Claude Code's Grep passes it), `--path-separator=/`
 * (dsh-api-workspace-files passes it for the file search; paths here use no
 * other separator), and flags like `(?i)` at the start of a pattern, which
 * it drops: the grep tool has no other way to ignore case. Its default is
 * smart case; ripgrep's is case-sensitive. A file over READ_LIMIT found
 * under a searched directory is skipped with a note, not reported as
 * unreadable: ripgrep would search it, and DSH's tools fail the whole search
 * on that exit status (2).
 */
function rgCommand() {
  return defineCommand('rg', async (args, ctx) => {
    const end = args.indexOf('--');
    let options = [];
    for (let i = 0; i < (end >= 0 ? end : args.length); i++) {
      const a = args[i];
      if (a === '--no-config' || a === '--path-separator=/') continue;
      // One spelling for a glob: --glob=x (--iglob=x).
      if ((a === '-g' || a === '--glob' || a === '--iglob') && i + 1 < (end >= 0 ? end : args.length)) options.push(`${a === '--iglob' ? '--iglob' : '--glob'}=${args[++i]}`);
      else options.push(/^-g./s.test(a) ? `--glob=${a.slice(2)}` : a);
    }
    const fixedStrings = options.some((a) => /^(-[a-zA-Z]*F[a-zA-Z]*|--fixed-strings)$/.test(a));
    const flagged = (pattern) => {
      const flags = /^\(\?([ims]+(?:-[ims]+)?|-[ims]+)\)([\s\S]+)$/.exec(pattern);
      return flags && !fixedStrings ? `(?${flags[1]}:${flags[2]})` : pattern;
    };
    options = options.map((a) => {
      const regexp = /^(--regexp=|-e)([\s\S]+)$/.exec(a);
      if (regexp) return `${regexp[1]}${flagged(regexp[2])}`;
      return a.startsWith('-') ? a : flagged(a);
    });
    const paths = end >= 0 ? args.slice(end + 1).map(flagged) : [];
    // --max-columns is taken out here, under its name or its letter, with a
    // value that is a number. With any other it stays, and just-bash's rg ends
    // the search over an option it does not know, as ripgrep does over the value.
    let maxColumns = 0;
    const kept = [];
    for (let i = 0; i < options.length; i++) {
      const valued = rgValued(options[i]);
      // Its value is the next argument: that one is no option.
      const apart = valued !== undefined && valued.value === undefined;
      // After its letter the value may follow an equals sign: -M=30.
      const value = apart ? options[i + 1] : valued?.name === 'M' ? valued.value.replace(/^=/, '') : valued?.value;
      if ((valued?.name === 'M' || valued?.name === 'max-columns') && /^\d+$/.test(value ?? '')) {
        maxColumns = Number(value);
        if (valued.before) kept.push(`-${valued.before}`);
      } else {
        kept.push(...options.slice(i, i + 1 + Number(apart)));
      }
      i += Number(apart);
    }
    options = kept;
    if (!options.some((a) => /^(-[a-zA-Z]*[isS][a-zA-Z]*|--ignore-case|--smart-case|--case-sensitive)$/.test(a))) options.unshift('--case-sensitive');
    const sortModified = options.includes('--sort=modified');
    const cwd = path.resolve('/', ctx.cwd);
    // What is not an option may be a search root (or the pattern).
    const roots = [...options.filter((a) => !a.startsWith('-')), ...paths];
    // Each glob is checked for every file and directory, and each costs, `**`
    // most: the glob tool passes nineteen. Its `!**/.git/**` and the like go
    // when `!**/.git` comes after every including glob, which keeps rg out of
    // .git, unless the search starts in there.
    const lastInclude = options.findLastIndex((a) => /^--i?glob=[^!]/.test(a));
    const inExcluded = (a) => {
      const under = /^--glob=!\*\*\/([^/*?[{\\]+)\/\*\*$/.exec(a);
      return under !== null && options.lastIndexOf(`--glob=!**/${under[1]}`) > lastInclude
        && !roots.some((root) => root.split('/').includes(under[1]));
    };
    const absolute = roots.some((root) => root.startsWith('/'));
    const matchers = [];
    const globs = options.filter((a) => a !== '--sort=modified' && !inExcluded(a)).flatMap((a) => {
      const glob = /^--(i?glob)=([\s\S]*)$/.exec(a);
      if (!glob) return [a];
      return ripgrepGlob(glob[2], cwd, absolute).map((form) => {
        matchers.push({ ...form, iglob: glob[1] === 'iglob', ignoreCase: glob[1] === 'iglob' || options.includes('--glob-case-insensitive') });
        return `--${glob[1]}=${form.glob}`;
      });
    });
    const forRg = [...globs, ...(paths.length > 0 ? ['--', ...paths] : [])];
    let result = await ctx.origCommand(forRg);
    if (result.stderr.includes(': Unable to read file')) result = { ...result, ...(await skipLargeFiles(result, args, ctx)) };
    if (options.includes('--files') && matchers.some((m) => m.directories && !m.glob.startsWith('!'))) {
      result = { ...result, ...directoriesOnly(result, matchers, options.includes('--null') || options.includes('-0')) };
    }
    const lines = maxColumns > 0 && result.exitCode === 0 ? result.stdout.split('\n') : [];
    if (lines.some((line) => line.length > maxColumns)) {
      // As ripgrep does: what comes before an over-long text stays, the text is replaced.
      const textStart = await rgTextStart(forRg, ctx, cwd);
      for (let i = 0; textStart && i < lines.length; i++) {
        const start = lines[i].length > maxColumns ? await textStart(lines[i]) : -1;
        if (start >= 0 && lines[i].length - start > maxColumns) lines[i] = `${lines[i].slice(0, start)}[Omitted long line]`;
      }
      result = { ...result, stdout: lines.join('\n') };
    }
    if (!sortModified || !options.includes('--files') || result.exitCode !== 0) return result;
    const files = result.stdout.split('\n').filter(Boolean);
    const mtimes = new Map();
    for (const file of files) {
      try { mtimes.set(file, (await ctx.fs.stat(path.resolve(cwd, file))).mtime?.getTime?.() ?? 0); } catch { mtimes.set(file, 0); }
    }
    files.sort((a, b) => mtimes.get(a) - mtimes.get(b));
    return { ...result, stdout: files.map((f) => `${f}\n`).join('') };
  });
}

/**
 * `trap`: accepted and ignored. Nothing in the in-process world delivers
 * signals, and EXIT traps do not run — scripts that rely on them for cleanup
 * leave it undone.
 */
const trapCommand = () => defineCommand('trap', async () => ({ stdout: '', stderr: '', exitCode: 0 }));

/** The interpreter's own commands, which run wherever the interpreter does. */
export const LOCAL_COMMANDS = [rgCommand(), trapCommand()];

// just-bash's real-directory filesystems rooted at "/" return realpath()
// without the leading slash ("Users/x"), which then leaks into $PWD and pwd.
const absoluteRealpath = (Base) => class extends Base {
  async realpath(target) { return path.posix.resolve('/', await super.realpath(target)); }
};
const RootReadWriteFs = absoluteRealpath(ReadWriteFs);
const RootOverlayFs = absoluteRealpath(OverlayFs);

/**
 * /dev for the interpreter: `null` discards writes and reads empty. just-bash
 * handles redirects to /dev/null itself, but commands that name it (`cat`,
 * `cp`, `tee`, `test -e`) go to the filesystem, and the real /dev holds device
 * files, which it refuses to write (EACCES).
 */
class DevFs extends InMemoryFs {
  constructor() { super({ '/null': '' }); }
  async writeFile(target, content, options) { if (target !== '/null') await super.writeFile(target, content, options); }
  async appendFile(target, content, options) { if (target !== '/null') await super.appendFile(target, content, options); }
}

/**
 * The interpreter's filesystem for one (normalized) confinement: `writable`
 * undefined is the whole filesystem; otherwise everything is read-only except
 * the listed roots (see sandbox-ios). /bin and /usr/bin hold just-bash's
 * command stubs, which make its commands resolvable through PATH.
 */
export function shellFs(writable) {
  return new MountableFs({
    base: writable === undefined
      ? new RootReadWriteFs({ root: '/', allowSymlinks: true, maxFileReadSize: READ_LIMIT })
      : new RootOverlayFs({ root: '/', mountPoint: '/', readOnly: true, allowSymlinks: true, maxFileReadSize: READ_LIMIT }),
    mounts: [
      { mountPoint: '/bin', filesystem: new InMemoryFs() },
      { mountPoint: '/usr/bin', filesystem: new InMemoryFs() },
      { mountPoint: '/dev', filesystem: new DevFs() },
      ...(writable ?? []).map((root) => ({ mountPoint: root, filesystem: new ReadWriteFs({ root, allowSymlinks: true, maxFileReadSize: READ_LIMIT }) })),
    ],
  });
}

/** One interpreter over shellFs(writable) with these commands besides its own. */
export function createShell(writable, customCommands) {
  // Each exec() starts from the interpreter's own state (just-bash 3.6.1):
  // what one script sets (shopt, readonly, hashed command paths) does not
  // reach the next, whichever conversation runs it.
  return new Bash({
    fs: shellFs(writable),
    customCommands,
    network: { dangerouslyAllowFullInternetAccess: true },
    executionLimitProfile: 'normal',
    // While a script runs this replaces global eval with a proxy, so any direct
    // eval sharing the thread loses its scope. cordis evaluates plugin
    // `disabled` expressions that way, and the engine failed to start with
    // `ctx is not defined` when a command overlapped it, back when scripts ran
    // on the engine's thread. It guards nothing here: the fence is the
    // filesystem, node runs outside it.
    defenseInDepth: false,
  });
}
