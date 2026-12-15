// Which Python programs run in the app's shared interpreter
// (native/python/python.c): the engine decides it for the processes it starts
// (runtime/python/index.mjs), boot.py for Python's own children. Both must
// agree, so the same cases go through both.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { wantsShared, SHARED_MODULES } from '../runtime/python/index.mjs';

const BOOT = fileURLToPath(new URL('../runtime/python/boot.py', import.meta.url));

const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'python-shared-'));
const write = (name, text) => {
  fs.mkdirSync(path.dirname(path.join(dir, name)), { recursive: true });
  fs.writeFileSync(path.join(dir, name), text);
};
write('report.py', 'import os, sys\nfrom docx import Document\nDocument().save("a.docx")\n');
write('plain.py', 'import json\nprint(json.dumps({}))\n');
write('helper.py', 'import pandas as pd\n');
write('uses_helper.py', 'import helper\nhelper.pd.DataFrame()\n');
write('pkg/__init__.py', 'from lxml import etree\n');
write('uses_pkg.py', 'from pkg import etree\n');
write('cycle_a.py', 'import cycle_b\n');
write('cycle_b.py', 'import cycle_a\n');
write('indented.py', 'def load():\n    import numpy as np\n    return np\n');
write('aliases.py', 'import os as o, PIL.Image as Image\n');
write('commented.py', '# import pandas\nprint(1)\n');
write('openpyxl_only.py', 'import openpyxl\nfrom xlsxwriter import Workbook\n');

const cases = [
  [['report.py'], true],
  [['plain.py'], false],
  [['uses_helper.py'], true],
  [['uses_pkg.py'], true],
  [['cycle_a.py'], false],
  [['indented.py'], true],
  [['aliases.py'], true],
  [['commented.py'], false],
  [['openpyxl_only.py'], false],
  [['-u', 'report.py'], true],
  [['-W', 'ignore', 'report.py'], true],
  [['-X', 'utf8', 'plain.py'], false],
  [['missing.py'], false],
  [['-c', 'import pandas as pd; print(pd.__version__)'], true],
  [['-c', 'import sys; import numpy'], true],
  [['-uc', 'import json'], false],
  [['-c', 'import helper'], true],
  [['-m', 'numpy.f2py'], true],
  [['-m', 'pip', 'list'], false],
  [['-m', 'helper'], true],
  [['-'], false],
  [[], false],
];

test('shared modules are the packages that cannot load in a subinterpreter, and what imports them', () => {
  assert.deepEqual([...SHARED_MODULES].sort(), ['PIL', 'docx', 'lxml', 'numpy', 'pandas', 'pptx']);
});

test('the engine routes a program by what it imports', () => {
  for (const [args, expected] of cases) {
    assert.equal(wantsShared(args, dir, {}), expected, JSON.stringify(args));
  }
  assert.equal(wantsShared(['plain.py'], dir, { DSH_PYTHON_SHARED: '1' }), true);
  assert.equal(wantsShared(['plain.py'], dir, { DSH_PYTHON_SHARED: '0' }), false);
});

test("boot.py routes Python's children the same way", (t) => {
  const python = spawnSync('python3', ['--version']);
  if (python.status !== 0) {
    t.skip('no python3 on this machine');
    return;
  }
  // boot.py needs the app's _dsh module only once it runs a program; a stand-in lets it load.
  const script = [
    'import sys, types, json',
    "sys.modules['_dsh'] = types.ModuleType('_dsh')",
    "boot = types.ModuleType('boot')",
    "exec(compile(open(sys.argv[1]).read(), sys.argv[1], 'exec'), boot.__dict__)",
    'cases = json.loads(sys.stdin.read())',
    "print(json.dumps([boot.wants_shared(args, sys.argv[2], env) for args, env in cases]))",
    "print(json.dumps(sorted(boot.SHARED_MODULES)))",
  ].join('\n');
  const input = [...cases.map(([args]) => [args, {}]), [['plain.py'], { DSH_PYTHON_SHARED: '1' }]];
  const run = spawnSync('python3', ['-I', '-c', script, BOOT, dir], { input: JSON.stringify(input), encoding: 'utf8' });
  assert.equal(run.status, 0, run.stderr);
  const [answers, modules] = run.stdout.trim().split('\n').map((line) => JSON.parse(line));
  assert.deepEqual(answers, [...cases.map(([, expected]) => expected), true]);
  assert.deepEqual(modules, [...SHARED_MODULES].sort());
});
