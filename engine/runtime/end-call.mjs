// `end-call`: the model hangs up the voice call it is on. It says its goodbye as
// ordinary text first, then runs this; the app's `call.end` capability
// (native/ios-native/caps_call.m) has the call hang up once that goodbye has
// been heard. Nothing is decided here.
import { invoke } from '../plugins/ios-native/binding.mjs';

/**
 * @param end - the capability call (injectable for tests).
 * @returns {{ stdout: string, stderr: string, exitCode: number }}
 */
export async function runEndCall(end = () => invoke('call', 'end')) {
  try {
    await end();
  } catch (error) {
    return { stdout: '', stderr: `end-call: ${error?.message ?? error}\n`, exitCode: 1 };
  }
  return { stdout: 'The call hangs up once your goodbye has been heard. Say nothing more.\n', stderr: '', exitCode: 0 };
}

/** The command as a just-bash command. */
export const endCallCommand = (defineCommand) => defineCommand('end-call', async () => runEndCall());
