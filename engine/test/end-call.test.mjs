import { test } from 'node:test';
import assert from 'node:assert/strict';
import { runEndCall } from '../runtime/end-call.mjs';

test('end-call asks the app to hang up after the goodbye', async () => {
  let ended = 0;
  const result = await runEndCall(async () => { ended += 1; return {}; });
  assert.equal(ended, 1);
  assert.equal(result.exitCode, 0);
  assert.match(result.stdout, /goodbye has been heard/);
});

test('a refusal from the app is the command failing, with its message', async () => {
  const result = await runEndCall(async () => { throw new Error('there is no voice call to end'); });
  assert.deepEqual(result, { stdout: '', stderr: 'end-call: there is no voice call to end\n', exitCode: 1 });
});

test('without the app the command says so', async () => {
  const result = await runEndCall();
  assert.equal(result.exitCode, 1);
  assert.match(result.stderr, /only available in the iOS app/);
});
