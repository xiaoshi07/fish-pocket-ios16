// One child with a heap cap, through the stand-in, in a process of its own (see ../heap-cap.test.mjs):
//   node case.mjs <spawn | spawnSync | fork> <the child's node arguments, as JSON>
// The last line printed is how the child ended and how often its heap was looked at from this thread,
// if this process lives to say so. A child still there after 5 s is killed.
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { Worker } from 'node:worker_threads';
import { installChildProcess } from '../../runtime/child-process.mjs';

let looks = 0;
const { getHeapStatistics } = Worker.prototype;
Worker.prototype.getHeapStatistics = function counted() {
  looks++;
  return getHeapStatistics.call(this);
};
installChildProcess();
const cp = (await import('node:child_process')).default;
const [how, argv] = [process.argv[2], JSON.parse(process.argv[3])];
const say = (ended) => console.log(JSON.stringify({ ...ended, looks }));
if (how === 'spawnSync') {
  const { status, signal, stdout, stderr } = cp.spawnSync('node', argv, { encoding: 'utf8', timeout: 5000 });
  say({ code: status, signal, stdout, stderr });
} else {
  let child;
  if (how === 'fork') {
    // fork() takes a file: the code of -e goes into one, and what precedes -e is the child's execArgv.
    const script = path.join(fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-ios-heap-')), 'forked.js');
    fs.writeFileSync(script, argv.at(-1));
    child = cp.fork(script, [], { execArgv: argv.slice(0, -2), silent: true });
  } else {
    child = cp.spawn('node', argv, { stdio: ['ignore', 'pipe', 'pipe'] });
  }
  const read = { stdout: '', stderr: '' };
  for (const name of ['stdout', 'stderr']) child[name].on('data', (chunk) => { read[name] += chunk; });
  const timer = setTimeout(() => child.kill('SIGKILL'), 5000);
  child.on('close', (code, signal) => {
    clearTimeout(timer);
    say({ code, signal, ...read });
  });
}
