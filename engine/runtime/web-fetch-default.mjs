// Web fetch defaults to `http`, not DS Bot's `auto`.
//
// DS Bot 0.4.6 turns every session's web fetch to its own `auto` provider. That
// one refuses a host whose addresses look half public, half private, and it
// counts the IPv6 form a fake-IP proxy hands out (198.18.0.0/15; Shadowrocket
// answers AAAA with `::ffff:0:c612:3a` for 198.18.0.58) as private while it knows
// the IPv4 one is a proxy address: behind such a proxy every fetch fails. `http` has no such check
// and is what fetched pages before the upgrade. `auto`'s other gain, a browser
// for pages that need one, cannot run here: there is no Chromium on iOS.
//
// The value cannot go into ios.patch.yml: an overlay sits above the layer 设置
// writes, so the provider the user picks there could never apply. Like the
// permission default, it goes into the profile's own `web` row, once per install,
// unless that row exists: then the user chose. A patch config replaces the
// entry's whole config, so the row names the search provider too, DS Bot's `auto`,
// as it was.
import { existsSync } from 'node:fs';
import { readFile } from 'node:fs/promises';
import { loadProfile } from '@deepseek-ai/dsh-app-boot';
import { writeFileAtomic } from '@deepseek-ai/dsh-atomic-write';
import { isMap, isSeq, parseDocument } from 'yaml';

export const ENTRY = 'web';
export const CONFIG = { searchProvider: 'auto', fetchProvider: 'http' };

/**
 * Give the `web` profile `http` web fetch unless it has a `web` row of its own.
 * @param {object} options
 * @param {string} options.home - DSH_HOME.
 * @param {string} options.marker - the file that records this ran.
 * @param {string} options.installAnchor - the dsh package's package.json, where profile bundles resolve from.
 * @returns {Promise<'seeded' | 'kept' | 'done'>} wrote the default, found the user's own, or had already run.
 */
export async function seedWebFetchDefault({ home, marker, installAnchor }) {
  if (existsSync(marker)) return 'done';
  // Creates the profile on a first launch, as `dsh web` would; otherwise only reads it.
  const profile = loadProfile('dsh', 'web', installAnchor, home);
  const outcome = await addRow(profile.patchPath);
  await writeFileAtomic(marker, `${outcome}\n`, { mode: 0o600 });
  return outcome;
}

async function addRow(file) {
  let text;
  try {
    text = await readFile(file, 'utf8');
  } catch (error) {
    if (error.code !== 'ENOENT') throw error;
    text = '[]\n';
  }
  const document = parseDocument(text, {
    customTags: [{ tag: 'tag:yaml.org,2002:js', resolve: (value) => value }],
  });
  if (document.errors[0] !== undefined) throw document.errors[0];
  if (document.contents === null) document.contents = document.createNode([]);
  if (!isSeq(document.contents)) throw new Error(`${file}: a profile patch must be a YAML sequence`);
  // The row a 设置 write leaves: the entry's id and a config, no insert.
  if (document.contents.items.some((item) => isMap(item) && item.get('id') === ENTRY && !item.has('insert'))) return 'kept';
  document.contents.flow = false;
  document.add(document.createNode({ id: ENTRY, config: CONFIG }));
  // The config editor's own form: owner-only.
  await writeFileAtomic(file, String(document), { mode: 0o600 });
  return 'seeded';
}
