// The mini-app command: what it sends the app and what it tells the agent. The pin itself is the
// app's (app/DshIOS/MiniApps/MiniAppPinAgent.swift).
import assert from 'node:assert/strict';
import fs from 'node:fs';
import test from 'node:test';
import { CHECKER, miniAppCommand, runMiniApp, USAGE } from '../runtime/mini-app.mjs';

const recorder = (answers) => {
  const calls = [];
  return { calls, call: async (op, args) => { calls.push([op, args]); return answers[op]; } };
};

test('pin sends the id, and says where it went and what it replaced', async () => {
  const host = recorder({ pin: { app: { id: 'ledger', name: '记账本' }, place: 'tabBar', replaced: { id: 'diary', name: '日记' } } });
  const text = await runMiniApp(['pin', 'ledger', '--replace'], host);
  assert.deepEqual(host.calls, [['pin', { id: 'ledger', replace: true }]]);
  assert.match(text, /^Pinned ledger \("记账本"\) to the tab bar, in place of diary \("日记"\)\./);
  const plain = recorder({ pin: { app: { id: 'ledger', name: '记账本' }, place: 'tabBar' } });
  assert.match(await runMiniApp(['pin', 'ledger'], plain), /^Pinned ledger \("记账本"\) to the tab bar\./);
  assert.deepEqual(plain.calls, [['pin', { id: 'ledger', replace: false }]]);
});

test('pin says when the tab shows the default mark, and why', async () => {
  const pinned = (tab) => runMiniApp(['pin', 'ledger'], recorder({ pin: { app: { id: 'ledger', name: '记账本' }, place: 'tabBar', tab } }));
  assert.match(await pinned('own'), /one tap\.$/);
  assert.match(await pinned('default'), /no tab icon of its own \("tabIcon" in app\.json/);
  assert.match(await pinned('sign-in'), /signs in to Fish Pocket/);
  assert.match(await pinned('review'), /until Fish Pocket's content review passes/);
  assert.match(await pinned('refused'), /did not pass Fish Pocket's content review/);
});

test('pinned and unpin read and clear the one pinned app', async () => {
  assert.equal(await runMiniApp(['pinned'], recorder({ pinned: { place: 'tabBar' } })), 'No Mini App is pinned to the tab bar.');
  assert.equal(await runMiniApp(['pinned'], recorder({ pinned: { place: 'tabBar', pinned: { id: 'a', name: 'A' } } })), 'a ("A") is pinned to the tab bar.');
  assert.equal(await runMiniApp(['unpin'], recorder({ unpin: { place: 'tabBar' } })), 'No Mini App was pinned.');
  assert.equal(await runMiniApp(['unpin'], recorder({ unpin: { place: 'tabBar', unpinned: { id: 'a', name: 'A' } } })), 'Took a ("A") off the tab bar.');
});

test('wrong arguments say how to use it, and send nothing', async () => {
  const host = recorder({});
  await assert.rejects(runMiniApp(['pin'], host), /pin needs one Mini App id/);
  await assert.rejects(runMiniApp(['pin', 'a', 'b'], host), /pin needs one Mini App id/);
  await assert.rejects(runMiniApp(['unpin', 'a'], host), /unpin takes no arguments/);
  await assert.rejects(runMiniApp(['open'], host), /unknown command open/);
  assert.equal(host.calls.length, 0);
  assert.equal(await runMiniApp([], host), USAGE);
});

test('the mini-apps skill tells the agent how to pin', () => {
  const skill = fs.readFileSync(new URL('../skills/mini-apps/SKILL.md', import.meta.url), 'utf8');
  for (const command of ['mini-app check <id>', 'mini-app pin <id>', 'mini-app pin <id> --replace', 'mini-app pinned', 'mini-app unpin']) {
    assert.ok(skill.includes(command), command);
  }
});

test('check runs the skill\'s checker on the one id it is given', async () => {
  // The checker the old skills name by path is the one the command runs: it cannot move.
  assert.ok(CHECKER.endsWith('/skills/mini-apps/scripts/check.mjs') && fs.existsSync(CHECKER));
  const runs = [];
  const command = miniAppCommand((name, run) => ({ name, run }), async (script, args) => {
    runs.push([script, args]);
    return { stdout: 'ledger: OK\n', stderr: '', exitCode: 0 };
  });
  assert.equal(command.name, 'mini-app');
  assert.deepEqual(await command.run(['check', 'ledger'], {}), { stdout: 'ledger: OK\n', stderr: '', exitCode: 0 });
  assert.deepEqual(runs, [[CHECKER, ['ledger']]]);
  const missing = await command.run(['check'], {});
  assert.equal(missing.exitCode, 1);
  assert.match(missing.stderr, /check needs one Mini App id/);
  assert.equal(runs.length, 1);
});

test('pinning without the app says so instead of failing somewhere deeper', async () => {
  const command = miniAppCommand((name, run) => ({ name, run }), async () => assert.fail('no script'));
  const answer = await command.run(['pin', 'ledger'], {});
  assert.equal(answer.exitCode, 1);
  assert.match(answer.stderr, /pinning is done by the app/);
  assert.equal((await command.run([], {})).stdout, USAGE + '\n');
});
