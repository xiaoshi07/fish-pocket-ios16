// Web fetch defaults to `http` instead of DS Bot's `auto` (runtime/web-fetch-default.mjs).
// The value goes into the profile's own `web` row, the one 设置 writes, so the user can still pick `auto`.
import test from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { parseDocument } from 'yaml';
import { CONFIG, ENTRY, seedWebFetchDefault } from '../runtime/web-fetch-default.mjs';

const engine = path.dirname(path.dirname(fileURLToPath(import.meta.url)));
const bin = path.join(engine, 'node_modules/@deepseek-ai/dsh/lib/bin.js');
const installAnchor = path.join(engine, 'node_modules/@deepseek-ai/dsh/package.json');
const overlay = path.join(engine, 'ios.patch.yml');

function setup(t) {
  const home = fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-web-fetch-'));
  t.after(() => fs.rmSync(home, { recursive: true, force: true }));
  const marker = path.join(home, '.ios-web-fetch-default');
  const patchFile = path.join(home, 'profiles/web/cordis.patch.yml');
  return { home, marker, patchFile, seed: () => seedWebFetchDefault({ home, marker, installAnchor }) };
}

/** The `web` entry's composed config under `home`, with the iOS overlay, as `dsh web` composes it. */
function web(home) {
  const dump = execFileSync(process.execPath, [bin, 'web', '--patch', overlay, '--dump-config'], {
    encoding: 'utf8',
    stdio: ['ignore', 'pipe', 'ignore'],
    env: { ...process.env, DSH_HOME: home, DSH_IOS_DOCUMENTS: home },
  });
  return parseDocument(dump, { logLevel: 'silent' }).toJS().find((entry) => entry.id === ENTRY)?.config;
}

test('the iOS overlay leaves `web` alone, so the provider stays the user\'s to pick', () => {
  const rows = parseDocument(fs.readFileSync(overlay, 'utf8')).toJS();
  assert.equal(rows.some((row) => row.id === ENTRY), false);
});

test('a first launch fetches over http and keeps DS Bot\'s search', async (t) => {
  const { home, marker, seed } = setup(t);
  assert.equal(await seed(), 'seeded');
  assert.equal(fs.readFileSync(marker, 'utf8'), 'seeded\n');
  assert.deepEqual(web(home), CONFIG);
});

test('providers the user picked stay theirs, and the seed runs once', async (t) => {
  const { home, patchFile, seed } = setup(t);
  await seed();
  fs.rmSync(path.join(home, '.ios-web-fetch-default'));
  fs.writeFileSync(patchFile, `- id: ${ENTRY}\n  config:\n    searchProvider: auto\n    fetchProvider: auto\n`);
  assert.equal(await seed(), 'kept');
  assert.equal(web(home).fetchProvider, 'auto');
  // A later reset in the settings is not undone at the next boot.
  fs.writeFileSync(patchFile, '[]\n');
  assert.equal(await seed(), 'done');
});
