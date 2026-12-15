// The ios-environment skill is what the agent believes about this shell, so
// what it lists as available has to exist.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import { parse as parseYaml } from 'yaml';
import { COMMANDS } from '../runtime/shell.mjs';
import { FFMPEG_COMMANDS } from '../runtime/ffmpeg/index.mjs';
import { OPEN_COMMANDS } from '../runtime/open-url.mjs';

const text = fs.readFileSync(new URL('../skills/ios-environment/SKILL.md', import.meta.url), 'utf8');

test('has the frontmatter the skill catalog needs', () => {
  const [, frontmatter] = /^---\n([\s\S]*?)\n---\n/.exec(text);
  assert.match(frontmatter, /^name: ios-environment$/m);
  // tool-skill caps catalog descriptions at 500 characters.
  assert.ok(/^description: (.+)$/m.exec(frontmatter)[1].length <= 500);
});

test('every bundled skill has frontmatter the catalog accepts', () => {
  // DSH skips a skill whose frontmatter does not parse as YAML, with only a log line, so the
  // agent never sees it. An unquoted description holding ": " is the easy way to do that.
  const root = new URL('../skills/', import.meta.url);
  for (const dir of fs.readdirSync(root).filter((name) => fs.existsSync(new URL(`${name}/SKILL.md`, root)))) {
    const raw = fs.readFileSync(new URL(`${dir}/SKILL.md`, root), 'utf8');
    const [, frontmatter] = /^---\n([\s\S]*?)\n---\n/.exec(raw) ?? [];
    assert.ok(frontmatter, `${dir}: no frontmatter`);
    let data;
    assert.doesNotThrow(() => { data = parseYaml(frontmatter); }, `${dir}: frontmatter is not valid YAML`);
    assert.equal(data.name, dir, `${dir}: name`);
    assert.ok(typeof data.description === 'string' && data.description.length > 0 && data.description.length <= 500, `${dir}: description`);
  }
});

test('the catalog description routes plugin work and iCTRL discovery here', () => {
  // The skill only loads when its description matches the task at hand.
  const description = /^description: (.+)$/m.exec(text)[1];
  assert.match(description, /\bplugin\b/);
  assert.match(description, /\biCTRL\b/);
});

test('device work goes to the small device skill, not to this one', () => {
  // Loading this page (about 20,000 characters) to run one `device` command costs more than the
  // command saves; the catalog description stays about the shell.
  assert.doesNotMatch(/^description: (.+)$/m.exec(text)[1], /\bdevice\b/);
  assert.match(/## Device capabilities\n([\s\S]*?)\n## /.exec(text)[1], /load the `device` skill/);
});

test('every command listed as existing exists', () => {
  const section = /## Commands that exist\n([\s\S]*?)\n## /.exec(text)[1];
  const listed = [...section.matchAll(/`([^`]+)`/g)].flatMap((m) => m[1].split(' '));
  assert.ok(listed.length > 80);
  // Shell builtins are not commands of the world.
  const builtin = new Set(['type', 'command']);
  // FFmpeg and open (the native addon) exist in the app only: a development machine has no binding for them.
  const appOnly = new Set([...FFMPEG_COMMANDS, ...OPEN_COMMANDS, 'browser', 'device', 'desk-pet']);
  assert.deepEqual(listed.filter((name) => !COMMANDS.has(name) && !builtin.has(name) && !appOnly.has(name)), []);
});

test('every reference the skill points to ships with it, and none is left unmentioned', () => {
  // The skill names its longer topics by relative path; the agent reads them from the bundle.
  const mentioned = [...new Set([...text.matchAll(/`(references\/[\w-]+\.md)`/g)].map((m) => m[1]))].sort();
  const shipped = fs.readdirSync(new URL('../skills/ios-environment/references/', import.meta.url)).map((name) => `references/${name}`).sort();
  assert.ok(mentioned.length > 0);
  assert.deepEqual(mentioned, shipped);
});
