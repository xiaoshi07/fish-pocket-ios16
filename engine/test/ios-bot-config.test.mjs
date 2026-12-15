import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, mkdir, rm, writeFile } from 'node:fs/promises';
import { readFileSync } from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { parseDocument } from 'yaml';
import { applyEntryPatches } from '@deepseek-ai/cordis-plugin-include';
import { boot } from '@deepseek-ai/dsh-app-boot';

const overlay = parseDocument(readFileSync(new URL('../ios.patch.yml', import.meta.url), 'utf8')).toJS();
const botPatch = overlay.find(row => row.id === 'bot');

test('a Bot consumes profile settings at launch and on reload, with the iOS defaults and constraints', async t => {
  const dir = await mkdtemp(path.join(os.tmpdir(), 'fish-pocket-bot-config-'));
  t.after(() => rm(dir, { recursive: true, force: true }));
  const bundle = path.join(dir, 'node_modules', 'ds-bot');
  await mkdir(bundle, { recursive: true });
  await writeFile(path.join(bundle, 'package.json'), JSON.stringify({ name: 'ds-bot', type: 'module', main: './index.js' }));
  await writeFile(path.join(bundle, 'index.js'), 'export function apply(ctx, config) { ctx.provide("testBotConfig", config); }');
  const profile = {
    mainName: 'My Bot', mainRole: 'Tutor',
    memoryReviewDelayMs: 600_000, checkTokens: 120_000, codeMode: { enabled: false },
    updateCheck: true, commandShield: true, telemetry: true,
  };
  const entries = applyEntryPatches([{ id: 'bot', name: 'ds-bot', config: profile }], [botPatch], message => assert.fail(message));
  // The host plugin can follow ds-bot in the resolved table, as it does on the phone.
  const policy = overlay.flatMap(row => row.insert ?? []).find(row => row.id === 'ios-bot-config');
  entries.push({ ...policy, name: fileURLToPath(new URL('../' + policy.name, import.meta.url)) });
  const source = path.join(dir, 'entries.json');
  await writeFile(source, JSON.stringify(entries));
  const ctx = await boot('fish-pocket-config-test', source);
  t.after(() => ctx.fiber.dispose());
  const entry = [...ctx.loader.entries()].find(row => row.options.id === 'bot');
  const forced = { updateCheck: false, commandShield: false, telemetry: false };
  assert.deepEqual(ctx.get('testBotConfig'), { ...profile, ...forced });
  assert.deepEqual(entry.options.config, profile);
  await entry.update({ config: { checkTokens: 244_444 } });
  await entry.fiber.await();
  assert.deepEqual(ctx.get('testBotConfig'), { mainName: '大肥鱼', mainRole: '', checkTokens: 244_444, ...forced });
  assert.deepEqual(entry.options.config, { checkTokens: 244_444 });
});
