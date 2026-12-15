// Old copies in the profile of what the app ships, removed before the engine starts:
// DSH's own packages, and the plugins built into the app.
//
// The profile installs plugins with pnpm's hoisted linker, so a plugin that depends on
// an official package (`@deepseek-ai/dsh-*`) leaves a copy of it at the top of the
// profile's node_modules, at the version DSH had then. The profile resolves from there
// before the engine's folder, so after an app update that copy shadows the version the
// app ships. DSH then switches the row off as incompatible, and every service behind it
// stays pending: with `dsh-storage-domain` that is workspaces, sessions and Bot, and the
// app opens with nothing in it and nothing to tap.
//
// A builtin plugin (plugins/ios-host/pins.json `builtin`) the profile installed itself,
// as DS Bot was from the plugin store before the app shipped it, shadows the same way:
// the plugin manager reads its entries from the app's copy, the loader imports its code
// from the profile's. Once the app moves on to a newer version the two disagree (DS Bot
// 0.4.6's entries name a `ds-bot/web-fetch` that 0.3.1 has not), and the user runs the
// old plugin, without what the app's pages were built against. The pin refuses every
// other version, so such a copy is only ever an older pin.
//
// Removing such a copy hands the package back to the engine's own version: DSH finds it
// there (as in a profile that never had one), and a plugin that imports it falls back to
// the engine's folder (module-redirects.mjs). A copy at the shipped version stays, and so
// does any package the app does not ship. Nothing else in the profile is touched. pnpm may
// put a copy back on the next install; the next start removes it again.
import { readdir, readFile, rm, stat } from 'node:fs/promises';
import path from 'node:path';
import { writeFileAtomic } from '@deepseek-ai/dsh-atomic-write';
import { PINS } from '../plugins/ios-host/pins.mjs';

const SCOPE = '@deepseek-ai';
/** DSH's runtime packages; other packages of the scope are libraries a plugin may pin on purpose. */
export const isOfficial = (name) => /^@deepseek-ai\/dsh(?:-|$)/.test(name);
/** The plugins the app ships in its engine. */
export const BUILTINS = Object.keys(PINS).filter((name) => PINS[name].builtin === true);

const versionIn = async (dir) => {
  try {
    return JSON.parse(await readFile(path.join(dir, 'package.json'), 'utf8')).version;
  } catch {
    return undefined;
  }
};

/**
 * Remove the profile's copies of official packages and builtin plugins that differ from the engine's.
 * @param {{ profile: string, engineModules: string, builtins?: string[] }} dirs - the profile
 *   directory (`$DSH_HOME/profiles/web`), the engine's node_modules, and the builtin plugins.
 * @returns {Promise<{ name: string, found: string, shipped: string }[]>} what was removed:
 *   copies in node_modules, and dependencies of the profile's package.json.
 */
export async function removeStaleCopies({ profile, engineModules, builtins = BUILTINS }) {
  const removed = [];
  const shippedVersion = (name) => versionIn(path.join(engineModules, name));
  const ours = (name) => isOfficial(name) || builtins.includes(name);

  const modules = path.join(profile, 'node_modules');
  const copies = (await readdir(path.join(modules, SCOPE)).catch(() => [])).map((entry) => `${SCOPE}/${entry}`).filter(isOfficial);
  for (const name of builtins) {
    if (!copies.includes(name) && (await stat(path.join(modules, name)).catch(() => undefined)) !== undefined) copies.push(name);
  }
  for (const name of copies) {
    const shipped = await shippedVersion(name);
    if (shipped === undefined) continue;
    const found = await versionIn(path.join(modules, name));
    if (found === shipped) continue;
    await rm(path.join(modules, name), { recursive: true, force: true });
    removed.push({ name, found: found ?? 'unknown', shipped });
  }

  // A dependency the profile names itself would come back with the next install.
  const file = path.join(profile, 'package.json');
  let manifest;
  try {
    manifest = JSON.parse(await readFile(file, 'utf8'));
  } catch {
    return removed;
  }
  const dependencies = manifest.dependencies ?? {};
  let changed = false;
  for (const [name, spec] of Object.entries(dependencies)) {
    if (!ours(name)) continue;
    const shipped = await shippedVersion(name);
    if (shipped === undefined || spec === shipped) continue;
    delete dependencies[name];
    changed = true;
    if (!removed.some((item) => item.name === name)) removed.push({ name, found: String(spec), shipped });
  }
  // The plugin manager's own form: two-space JSON, owner-only.
  if (changed) await writeFileAtomic(file, `${JSON.stringify(manifest, undefined, 2)}\n`, { mode: 0o600 });
  return removed;
}
