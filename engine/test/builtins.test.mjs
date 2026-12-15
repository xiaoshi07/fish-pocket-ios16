import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { builtinsRecord, enableBuiltins, selectBuiltins } from '../plugins/ios-host/builtins.mjs';
import { PINS } from '../plugins/ios-host/pins.mjs';

const pins = { 'ds-bot': { version: '0.3.1', builtin: true }, other: { version: '1.0.0' } };

test('a builtin is switched on once, and a later switch-off is left alone', async () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-builtins-'));
  const calls = [];
  const manager = { setBundleEnabled: async (name, enabled) => { calls.push([name, enabled]); return { application: 'applied' }; } };
  assert.deepEqual(await enableBuiltins(manager, dir, { pins }), ['ds-bot']);
  assert.deepEqual(await enableBuiltins(manager, dir, { pins }), []);
  assert.deepEqual(calls, [['ds-bot', true]]);
  assert.deepEqual(JSON.parse(fs.readFileSync(builtinsRecord(dir), 'utf8')), { 'ds-bot': '0.3.1' });
});

test('a refusal is reported and tried again on the next start', async () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-builtins-'));
  const warnings = [];
  let refuse = true;
  const manager = { setBundleEnabled: async () => (refuse ? { error: { code: 'unknown-plugin' } } : { application: 'applied' }) };
  assert.deepEqual(await enableBuiltins(manager, dir, { pins, warn: (message) => warnings.push(message) }), []);
  assert.match(warnings[0], /ds-bot not switched on: unknown-plugin/);
  refuse = false;
  assert.deepEqual(await enableBuiltins(manager, dir, { pins }), ['ds-bot']);
});

test('every builtin ships in the engine at its pinned version', () => {
  const engine = JSON.parse(fs.readFileSync(new URL('../package.json', import.meta.url), 'utf8'));
  for (const [name, pin] of Object.entries(PINS).filter(([, pin]) => pin.builtin)) {
    assert.equal(engine.dependencies[name], pin.version, name);
  }
});

/** A profile with the shipped bundle list, and node_modules holding `bundles` as DSH bundles. */
function fixture(bundles = ['ds-bot']) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'dsh-builtins-'));
  const profile = path.join(root, 'profile');
  const modules = path.join(root, 'node_modules');
  fs.mkdirSync(profile);
  const manifest = { name: 'dsh-profile-web', private: true, dependencies: {}, dsh: { profile: { bundles: ['@deepseek-ai/dsh-base', '@deepseek-ai/dsh-web-app'] } } };
  fs.writeFileSync(path.join(profile, 'package.json'), JSON.stringify(manifest));
  for (const name of bundles) {
    fs.mkdirSync(path.join(modules, name), { recursive: true });
    fs.writeFileSync(path.join(modules, name, 'package.json'), JSON.stringify({ name, dsh: { bundle: { patch: './cordis.patch.yml' } } }));
  }
  return { profile, modules, dir: root, bundles: () => JSON.parse(fs.readFileSync(path.join(profile, 'package.json'), 'utf8')).dsh.profile.bundles };
}

test('before the engine starts, a builtin goes into the bundle list once, and the manager is not asked again', async () => {
  const { profile, modules, dir, bundles } = fixture();
  assert.deepEqual(await selectBuiltins({ profile, modules, dir, pins }), ['ds-bot']);
  assert.deepEqual(bundles(), ['@deepseek-ai/dsh-base', '@deepseek-ai/dsh-web-app', 'ds-bot']);
  assert.deepEqual(JSON.parse(fs.readFileSync(builtinsRecord(dir), 'utf8')), { 'ds-bot': '0.3.1' });
  const calls = [];
  const manager = { setBundleEnabled: async (name) => { calls.push(name); return { application: 'applied' }; } };
  assert.deepEqual(await enableBuiltins(manager, dir, { pins }), []);
  assert.deepEqual(calls, []);
});

test('a builtin the user switched off stays off', async () => {
  const { profile, modules, dir, bundles } = fixture();
  await selectBuiltins({ profile, modules, dir, pins });
  const manifest = path.join(profile, 'package.json');
  const switchedOff = JSON.parse(fs.readFileSync(manifest, 'utf8'));
  switchedOff.dsh.profile.bundles = switchedOff.dsh.profile.bundles.filter((name) => name !== 'ds-bot');
  fs.writeFileSync(manifest, JSON.stringify(switchedOff));
  assert.deepEqual(await selectBuiltins({ profile, modules, dir, pins }), []);
  assert.deepEqual(bundles(), ['@deepseek-ai/dsh-base', '@deepseek-ai/dsh-web-app']);
});

test('without a profile or a shipped bundle, the switch-on is left to the plugin manager', async () => {
  const missing = fixture([]);
  assert.deepEqual(await selectBuiltins({ ...missing, pins }), []);
  assert.equal(fs.existsSync(builtinsRecord(missing.dir)), false);
  const noProfile = fixture();
  fs.rmSync(path.join(noProfile.profile, 'package.json'));
  assert.deepEqual(await selectBuiltins({ ...noProfile, pins }), []);
});
