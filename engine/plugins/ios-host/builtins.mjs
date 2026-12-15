// Plugins the app ships inside its engine (pins.json `builtin`, listed in the
// engine's own dependencies). The profile resolves a bundle from the installation
// before its own folder, so naming one in the profile's bundle list is all it takes
// to load it, offline. Each is switched on once, the first time an engine that has
// it starts; a user who switches it off later keeps it off.
//
// Before DSH starts (boot.mjs), `selectBuiltins` names them in the profile's bundle
// list itself, so the first engine already loads them. Switched on through the plugin
// manager once the engine is up, they would each restart it: DS Bot and the image
// plugin do not reload in place (`no-hmr`), and a first launch went from the new
// conversation back to an empty list and showed the engine as disconnected, twice.
// `enableBuiltins` stays for what that leaves undone.
import { existsSync, readFileSync } from 'node:fs';
import { readFile } from 'node:fs/promises';
import path from 'node:path';
import { writeFileAtomic } from '@deepseek-ai/dsh-atomic-write';
import { PINS } from './pins.mjs';

/** The record of builtins already switched on once: `{name: version}`. */
export const builtinsRecord = (dir) => path.join(dir, 'builtins.json');

/**
 * Switch on every builtin not switched on before.
 * @param {{ setBundleEnabled: (name: string, enabled: boolean) => Promise<unknown> }} manager
 * @param {string} dir - where the record lives (DSH_IOS_DATA).
 * @param {{ pins?: object, warn?: (message: string) => void }} [options]
 * @returns {Promise<string[]>} the names switched on now.
 */
export async function enableBuiltins(manager, dir, { pins = PINS, warn = () => {} } = {}) {
  const file = builtinsRecord(dir);
  const record = await readFile(file, 'utf8').then(JSON.parse).catch(() => ({}));
  const enabled = [];
  for (const [name, pin] of Object.entries(pins)) {
    if (pin.builtin !== true || Object.hasOwn(record, name)) continue;
    try {
      const result = await manager.setBundleEnabled(name, true);
      if (result?.error) throw new Error(result.error.diagnostic ?? result.error.code);
      record[name] = pin.version;
      enabled.push(name);
    } catch (error) {
      warn(`builtin ${name} not switched on: ${error?.message ?? error}`);
    }
  }
  if (enabled.length > 0) await writeFileAtomic(file, `${JSON.stringify(record, null, 2)}\n`, { mode: 0o600 });
  return enabled;
}

/**
 * Before the engine starts: name every builtin not switched on before in the profile's
 * bundle list, as the plugin manager's switch-on would, and record it.
 * @param {object} options
 * @param {string} options.profile - the profile directory (`$DSH_HOME/profiles/web`).
 * @param {string} options.modules - the engine's node_modules, where the builtins are installed.
 * @param {string} options.dir - where the record lives (DSH_IOS_DATA).
 * @param {object} [options.pins]
 * @returns {Promise<string[]>} the names selected now.
 */
export async function selectBuiltins({ profile, modules, dir, pins = PINS }) {
  // The profile is created by the first engine's set-up (boot.mjs's seeds load it):
  // without one, `enableBuiltins` does it once the engine is up.
  const manifestFile = path.join(profile, 'package.json');
  if (!existsSync(manifestFile)) return [];
  const file = builtinsRecord(dir);
  const record = await readFile(file, 'utf8').then(JSON.parse).catch(() => ({}));
  const manifest = JSON.parse(await readFile(manifestFile, 'utf8'));
  const bundles = manifest.dsh?.profile?.bundles ?? [];
  const selected = [];
  for (const [name, pin] of Object.entries(pins)) {
    if (pin.builtin !== true || Object.hasOwn(record, name)) continue;
    // Only one the engine ships as a bundle: anything else is the plugin manager's to refuse.
    if (!shipsBundle(modules, name)) continue;
    if (!bundles.includes(name)) bundles.push(name);
    record[name] = pin.version;
    selected.push(name);
  }
  if (selected.length === 0) return [];
  manifest.dsh = { ...manifest.dsh, profile: { ...manifest.dsh?.profile, bundles } };
  // The bundle list first: a record without it would leave the builtin off for good.
  await writeFileAtomic(manifestFile, `${JSON.stringify(manifest, null, 2)}\n`, { mode: 0o600 });
  await writeFileAtomic(file, `${JSON.stringify(record, null, 2)}\n`, { mode: 0o600 });
  return selected;
}

function shipsBundle(modules, name) {
  try {
    return JSON.parse(readFileSync(path.join(modules, name, 'package.json'), 'utf8')).dsh?.bundle !== undefined;
  } catch {
    return false;
  }
}
