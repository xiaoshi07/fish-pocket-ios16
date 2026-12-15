// The chat preset (ios.patch.yml) is a chatbot: its own whole system prompt, the
// date, web search, `read` and `read_image` for what the user sends, and
// compaction. The rest (engine-wide tools, thinking) is plugins/ios-host/chat-preset.mjs.
// This composes the real profile with the overlay, as `dsh web` does, and checks
// the row that comes out; every package it names has to resolve, so a DSH upgrade
// that renames one fails here instead of leaving the preset broken in the app.
import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';
import YAML from 'yaml';

const engine = path.dirname(path.dirname(fileURLToPath(import.meta.url)));
const bin = path.join(engine, 'node_modules/@deepseek-ai/dsh/lib/bin.js');
const overlay = path.join(engine, 'ios.patch.yml');
const require = createRequire(path.join(engine, 'package.json'));

function composed(t) {
  const home = fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-chat-preset-'));
  t.after(() => fs.rmSync(home, { recursive: true, force: true }));
  const run = spawnSync(process.execPath, [bin, 'web', '--patch', overlay, '--dump-config'], {
    encoding: 'utf8',
    env: { ...process.env, DSH_HOME: home, DSH_IOS_DOCUMENTS: home },
  });
  assert.equal(run.status, 0, run.stderr);
  return YAML.parse(run.stdout, { customTags: [{ tag: '!!js', resolve: (source) => source }] });
}

const flatten = (rows) => rows.flatMap((row) => (row.group ? [row, ...flatten(row.config)] : [row]));

test('the chat preset is a chatbot', (t) => {
  const rows = composed(t);
  const declaration = rows.find((row) => row.id === 'preset-chat');
  assert.ok(declaration, 'preset-chat is in the composed profile');
  assert.equal(declaration.name, '@deepseek-ai/dsh-agent-preset');
  assert.equal(declaration.config.id, 'chat');

  const plugins = declaration.config.plugins;
  assert.deepEqual(plugins.map((row) => row.id), ['persona', 'time-context', 'tool-fs', 'tool-web', 'compaction']);

  // Its prompt is the whole system prompt; runtime context stays (dsh-image-gen's defaults are there).
  const persona = plugins.find((row) => row.id === 'persona');
  assert.equal(persona.config.complete, true);
  assert.notEqual(persona.config.includeRuntimeContext, false);
  assert.match(persona.config.prefix, /untrusted/, 'the web tools\' warning, which a complete prompt leaves out');

  const fsTools = plugins.find((row) => row.id === 'tool-fs');
  assert.equal(fsTools.config.write, false);
  assert.equal(fsTools.config.edit, false);
  assert.notEqual(fsTools.config.read, false);
  assert.notEqual(fsTools.config.readImage, false);
  assert.notEqual(fsTools.config.applyPatch, true);

  for (const row of flatten(plugins)) {
    if (row.group) continue;
    assert.doesNotThrow(() => require.resolve(`${row.name}/package.json`), `${row.name} resolves`);
  }

  // Shown right after the standard preset, before PTC.
  const orders = Object.fromEntries(rows
    .filter((row) => row.name === '@deepseek-ai/dsh-agent-preset')
    .map((row) => [row.config.id, row.config.order]));
  assert.ok(orders.chat > orders.standard && orders.chat < orders.ptc, JSON.stringify(orders));
});
