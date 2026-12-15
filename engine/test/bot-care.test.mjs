// plugins/ios-host/bot-care.mjs adds a fixed note on looking after the user to Bots' Sessions, and
// finds them by ds-bot's team-rules section; in minor mode every other Session gets the minor line. An upgrade that renames that section, or starts
// rendering it outside Bots' Sessions, would quietly move the note: the first test fails then, and
// whoever upgrades checks how ds-bot tells a Bot's Session apart now.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { createRequire } from 'node:module';
import { Context } from '@deepseek-ai/cordis';
import { SystemPrompt, renderContextSections } from '@deepseek-ai/dsh-system-prompt';
import { BOT_SECTION, CONTEXT, MINOR_CONTEXT, MINOR_NOTE, MINOR_OFF_CONTEXT, MINOR_OFF_NOTE, MINOR_OFF_TEXT, MINOR_TEXT, NOTE, addBotCare, careText, installBotCare, minorModeOn, toldMinorMode } from '../plugins/ios-host/bot-care.mjs';

test('ds-bot still renders its team rules for Bots\' Sessions alone', () => {
  const require = createRequire(import.meta.url);
  const prompt = path.join(path.dirname(require.resolve('ds-bot/package.json')), 'src/host/prompt.js');
  const source = fs.readFileSync(prompt, 'utf8');
  assert.ok(source.includes(`name: '${BOT_SECTION}'`), `ds-bot no longer registers ${BOT_SECTION}: find how it marks a Bot's Session now`);
  assert.match(source, /bot === undefined \? '' : TEAM_RULES/, 'ds-bot renders its team rules differently now: check they are still empty outside Bots\' Sessions');
});

test('only a Bot\'s Session gets the note, once', () => {
  const bot = { sections: [{ name: BOT_SECTION, text: '## How your Bot team works' }], contexts: [{ name: 'other', text: 'x' }] };
  addBotCare(bot);
  assert.deepEqual(bot.contexts.map((entry) => entry.name), ['other', CONTEXT]);
  assert.equal(bot.contexts[1].text, NOTE);
  assert.equal(bot.contexts[1].interpolate, false);
  assert.equal(addBotCare(bot).contexts.length, 2);

  // A group's relay, an ordinary conversation, or a subagent: ds-bot's section is empty or missing.
  const relay = addBotCare({ sections: [{ name: BOT_SECTION, text: '' }], contexts: [] });
  assert.deepEqual(relay.contexts, []);
  const ordinary = addBotCare({ sections: [{ name: 'tool:bash', text: 'x' }], contexts: [] });
  assert.deepEqual(ordinary.contexts, []);
});

test('minor mode adds its line', () => {
  assert.equal(careText(), NOTE);
  assert.equal(careText({ minor: true }), `${NOTE}\n${MINOR_NOTE}`);
  const bot = addBotCare({ sections: [{ name: BOT_SECTION, text: 'rules' }], contexts: [] }, { minor: true });
  assert.deepEqual(bot.contexts.map((entry) => entry.name), [CONTEXT]);
  assert.ok(bot.contexts[0].text.endsWith(MINOR_NOTE));
});

test('minor mode gives every other Session the line alone, once', () => {
  assert.equal(MINOR_TEXT, MINOR_NOTE.slice(2));
  for (const sections of [[{ name: 'tool:bash', text: 'x' }], [{ name: BOT_SECTION, text: '' }]]) {
    const other = addBotCare({ sections, contexts: [] }, { minor: true });
    assert.deepEqual(other.contexts, [{ name: MINOR_CONTEXT, text: MINOR_TEXT, interpolate: false }]);
    assert.equal(addBotCare(other, { minor: true }).contexts.length, 1);
  }
});

test('the switch is read from the app\'s file, off when it is missing or unreadable', () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'bot-care-'));
  const file = path.join(dir, 'minor-mode.json');
  assert.equal(minorModeOn(file), false);
  fs.writeFileSync(file, '{"on":true}');
  assert.equal(minorModeOn(file), true);
  fs.writeFileSync(file, '{"on":false}');
  assert.equal(minorModeOn(file), false);
  fs.writeFileSync(file, 'not json');
  assert.equal(minorModeOn(file), false);
  assert.equal(minorModeOn(undefined), false);
  fs.rmSync(dir, { recursive: true, force: true });
});

test('the note holds through the per-request refresh and follows the switch', async () => {
  const ctx = new Context();
  await ctx.plugin(SystemPrompt, {});
  let isBot = true;
  let minor = false;
  ctx.systemPrompt.section({ name: BOT_SECTION, order: 640, interpolate: false, text: () => (isBot ? 'rules' : '') });
  ctx.systemPrompt.context({ name: 'working-directory', order: 10, text: () => 'cwd' });
  installBotCare(ctx, { minor: () => minor });

  const names = (value) => renderContextSections(value).map((section) => section.name);
  const assembly = await ctx.systemPrompt.assemble({});
  assert.deepEqual(names(assembly), ['working-directory', CONTEXT]);
  assert.deepEqual(names(ctx.systemPrompt.refreshContext(assembly, {})), ['working-directory', CONTEXT]);

  minor = true;
  const young = await ctx.systemPrompt.assemble({});
  assert.ok(renderContextSections(young).at(-1).text.endsWith(MINOR_NOTE));

  isBot = false;
  const ordinary = await ctx.systemPrompt.assemble({});
  assert.deepEqual(names(ordinary), ['working-directory', MINOR_CONTEXT]);
  assert.deepEqual(names(ctx.systemPrompt.refreshContext(ordinary, {})), ['working-directory', MINOR_CONTEXT]);

  // A grown-up's conversation is left as it was.
  minor = false;
  assert.deepEqual(names(await ctx.systemPrompt.assemble({})), ['working-directory']);
});

test('DSH still keeps the latest runtime-context snapshot on the agent it assembles for', () => {
  // The off line is decided by what the Session's latest snapshot said; a DSH upgrade that moves
  // it would quietly stop telling Sessions that minor mode was turned off.
  const require = createRequire(import.meta.url);
  const read = (name) => fs.readFileSync(require.resolve(name), 'utf8');
  const agent = read('@deepseek-ai/dsh-agent');
  assert.match(agent, /function assembleContextFor\(agent, signal\) \{\s*return \{\s*agent,/, 'assemble no longer gets the agent: find where the Session is now');
  const loop = read('@deepseek-ai/dsh-agent-loop');
  assert.match(loop, /this\.runtimeContext = new RuntimeContextProjection\(/, 'the agent no longer keeps runtimeContext');
  assert.match(loop, /this\.retained = \{\s*seq: event\.seq,\s*sections: sectionsOf\(event\.data\)/, 'runtimeContext.retained.sections is gone');
});

test('a Session told the user is a minor is told once when minor mode is turned off', () => {
  assert.equal(careText({ turnedOff: true }), `${NOTE}\n${MINOR_OFF_NOTE}`);
  assert.equal(careText({ minor: true, turnedOff: true }), `${NOTE}\n${MINOR_NOTE}`);
  assert.equal(MINOR_OFF_TEXT, MINOR_OFF_NOTE.slice(2));

  assert.equal(toldMinorMode(undefined), false);
  assert.equal(toldMinorMode([{ name: CONTEXT, text: NOTE }, { name: 'other', text: 'x' }]), false);
  assert.equal(toldMinorMode([{ name: CONTEXT, text: careText({ minor: true }) }]), true);
  assert.equal(toldMinorMode([{ name: CONTEXT, text: careText({ turnedOff: true }) }]), true);
  assert.equal(toldMinorMode([{ name: MINOR_CONTEXT, text: MINOR_TEXT }]), true);
  assert.equal(toldMinorMode([{ name: MINOR_OFF_CONTEXT, text: MINOR_OFF_TEXT }]), true);

  const bot = addBotCare({ sections: [{ name: BOT_SECTION, text: 'rules' }], contexts: [] }, { told: true });
  assert.equal(bot.contexts[0].text, careText({ turnedOff: true }));
  const other = addBotCare({ sections: [], contexts: [] }, { told: true });
  assert.deepEqual(other.contexts, [{ name: MINOR_OFF_CONTEXT, text: MINOR_OFF_TEXT, interpolate: false }]);
  assert.equal(addBotCare(other, { told: true }).contexts.length, 1);
  // Never told: nothing to take back.
  assert.deepEqual(addBotCare({ sections: [], contexts: [] }, { told: false }).contexts, []);
});

test('turning minor mode off changes the snapshot once, then it holds', async () => {
  for (const isBot of [true, false]) {
    const ctx = new Context();
    await ctx.plugin(SystemPrompt, {});
    let minor = true;
    ctx.systemPrompt.section({ name: BOT_SECTION, order: 640, interpolate: false, text: () => (isBot ? 'rules' : '') });
    ctx.systemPrompt.context({ name: 'working-directory', order: 10, text: () => 'cwd' });
    installBotCare(ctx, { minor: () => minor });
    // DSH appends a snapshot only when its sections differ from the retained one.
    let retained;
    const step = async () => {
      const sections = renderContextSections(await ctx.systemPrompt.assemble({ agent: { runtimeContext: { retained } } }));
      const changed = JSON.stringify(sections) !== JSON.stringify(retained?.sections);
      retained = { sections };
      return { sections, changed };
    };
    const text = (sections) => sections.map((section) => section.text).join('\n');

    assert.ok(text((await step()).sections).includes(MINOR_NOTE.slice(2)));
    assert.equal((await step()).changed, false);

    minor = false;
    const off = await step();
    assert.equal(off.changed, true);
    assert.ok(text(off.sections).includes(MINOR_OFF_NOTE.slice(2)));
    assert.ok(!text(off.sections).includes(MINOR_NOTE.slice(2)));
    assert.equal((await step()).changed, false, 'the off line is said once, not again every turn');

    minor = true;
    const on = await step();
    assert.ok(text(on.sections).includes(MINOR_NOTE.slice(2)));
    assert.ok(!text(on.sections).includes(MINOR_OFF_NOTE.slice(2)));

    // A summary replaced the snapshot: DSH keeps none, and there is nothing to take back.
    minor = false;
    retained = null;
    assert.ok(!text((await step()).sections).includes(MINOR_OFF_NOTE.slice(2)));
  }
});
