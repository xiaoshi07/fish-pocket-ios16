// The device skill is how the agent learns the phone's services exist and what each does,
// so its table has to match what the `device` command offers.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import { TOOLS } from '../plugins/ios-native/tools.mjs';
import { LISTED } from '../plugins/ios-native/cli.mjs';

const dir = new URL('../skills/device/', import.meta.url);
const text = fs.readFileSync(new URL('SKILL.md', dir), 'utf8');

test('has the frontmatter the skill catalog needs', () => {
  const [, frontmatter] = /^---\n([\s\S]*?)\n---\n/.exec(text);
  assert.match(frontmatter, /^name: device$/m);
  // tool-skill caps catalog descriptions at 500 characters.
  const description = /^description: (.+)$/m.exec(frontmatter)[1];
  assert.ok(description.length <= 500);
  assert.match(description, /`device` command/);
});

test('the table lists every capability behind `device`, with its actions', () => {
  const rows = new Map([...text.matchAll(/^\| `([a-z_]+)` \| ([^|]+) \|/gm)].map((m) => [m[1], m[2].trim()]));
  // Static definitions only: `browser` has its own command and skill, LISTED ones are tools.
  const expected = Object.values(TOOLS)
    .filter((tool) => typeof tool !== 'function' && !LISTED.has(tool.name))
    .map((tool) => [tool.name, tool.parameters.properties.action?.enum.join(', ') ?? '(none)']);
  assert.deepEqual([...rows.keys()].sort(), expected.map(([name]) => name).sort());
  for (const [name, actions] of expected) assert.equal(rows.get(name), actions, name);
});

test('every reference the skill points to ships with it, and none is left unmentioned', () => {
  const mentioned = new Set([...text.matchAll(/`references\/([^`]+)`/g)].map((m) => m[1]));
  const shipped = new Set(fs.readdirSync(new URL('references/', dir)));
  assert.deepEqual([...mentioned].sort(), [...shipped].sort());
});
