// DSH serializes the writers of a file with a sibling `<file>.lock` (dsh-atomic-write's
// withFileLock): the lock holds the holder's pid, and a contender takes it over only once
// no process with that pid exists. On iOS the engine is a worker in the app's process, so
// every lock it takes records the app's own pid. An engine cut off while it held one
// (main.mjs stops an engine that has not come up by terminating it) leaves a lock whose
// holder, as far as DSH can tell, still runs: every engine after it in this process waits
// it out and fails to start, the launch screen's recovery restarts too, until the app is
// killed. main.mjs takes no such lock itself, so with no engine running a lock recording
// this process is left over: remove it before the next engine starts. A lock of another
// pid is DSH's to judge.
import fs from 'node:fs';
import path from 'node:path';

/** Where DSH keeps no locks, and which can be large: installed packages, session logs, the
 * Bot's workspace. */
const SKIP = new Set(['node_modules', 'sessions', 'workspace', '.git']);
/** Directories listed, counting `home` as 1: DSH's deepest lock is four below it, in
 * profiles/<profile>/.plugin-market/repositories/. */
const DEPTH = 5;

/**
 * Remove the `*.lock` files under `home` that withFileLock wrote for `pid`.
 * @returns the paths removed.
 */
export function removeOwnLocks(home, { pid = process.pid } = {}) {
  const mine = `${pid}\n`;
  const removed = [];
  const walk = (dir, level) => {
    let entries;
    try {
      entries = fs.readdirSync(dir, { withFileTypes: true });
    } catch {
      return;
    }
    for (const entry of entries) {
      const file = path.join(dir, entry.name);
      if (entry.isDirectory()) {
        if (level < DEPTH && !SKIP.has(entry.name)) walk(file, level + 1);
        continue;
      }
      if (!entry.isFile() || !entry.name.endsWith('.lock')) continue;
      try {
        // A pid and a newline: anything longer is some other kind of lock.
        if (fs.statSync(file).size !== mine.length || fs.readFileSync(file, 'utf8') !== mine) continue;
        fs.rmSync(file, { force: true });
        removed.push(file);
      } catch {}
    }
  };
  walk(home, 1);
  return removed;
}
