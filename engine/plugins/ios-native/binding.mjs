// The dsh_ios_native addon (native/ios-native): linked into the iOS app and
// reached through process._linkedBinding. Null anywhere else — on a development
// machine there is no UIKit to talk to, so the native capabilities are simply
// not part of the execution world there (the same stance runtime/git/binding.mjs
// takes for libgit2).
//
// `_linkedBinding` is visible to any JavaScript in the process, so a plugin can
// reach the addon without going through ctx.iosNative. That is by design: the
// permission model does not distinguish callers, because it cannot
// (docs/native-services.md §2.2, §4.1). What matters is that the addon itself
// holds every check — there is no unchecked variant of a capability in here.
import { HarnessError } from '@deepseek-ai/dsh-llm';

let cached;

export function binding() {
  if (cached !== undefined) return cached;
  cached = null;
  try {
    cached = process._linkedBinding('dsh_ios_native');
  } catch {
    // Not an iOS build.
  }
  return cached;
}

/**
 * What this build implements: `{ capability: [op, ...] }`, or null without the
 * addon. The addon is the only source — the engine never keeps its own copy of
 * the list, so a capability cannot appear in the tool set without existing
 * natively.
 */
export function capabilities() {
  const addon = binding();
  if (addon === null) return null;
  try {
    return JSON.parse(addon.capabilities());
  } catch {
    return null;
  }
}

/**
 * The catalog of a capability that lists its own operations (the browser):
 * `{ description, actions, params }`, or null without the addon or for any
 * other capability. Read once, when the tool is built.
 * @param capability - capability name.
 */
export function describe(capability) {
  const addon = binding();
  if (addon === null || typeof addon.describe !== 'function') return null;
  try {
    return JSON.parse(addon.describe(capability));
  } catch {
    return null;
  }
}

/**
 * Call one capability operation.
 * @param capability - capability name, as `capabilities()` lists it.
 * @param op - operation within that capability.
 * @param args - JSON-serialisable arguments object.
 * @param callerClaim - who the caller says it is, for the user's audit list
 *   only. Left empty it is recorded as unknown, which is the honest answer when
 *   nobody claimed anything — including when a plugin reaches the addon
 *   directly and simply omits it. Never a basis for any decision (see caller.mjs).
 * @returns the capability's result, already parsed.
 * @throws when the addon is absent, or with the capability's own message.
 */
export async function invoke(capability, op, args = {}, callerClaim = null) {
  const addon = binding();
  if (addon === null) throw new Error('native capabilities are only available in the iOS app');
  let reply;
  try {
    reply = await addon.invoke(capability, op, JSON.stringify(args), callerClaim ?? '');
  } catch (error) {
    throw refusalOf(capability, error) ?? error;
  }
  return JSON.parse(reply);
}

/**
 * A refusal the user can do something about: the capability is not switched on yet (`off`), is
 * off in iOS Settings (`denied`), is blocked by Screen Time or a management profile
 * (`restricted`), has too low a tier of access (`insufficient`), or is set to read-only by the
 * user (`read-only`). The addon marks these (`DSH_REFUSED` in native/ios-native); the mark is
 * taken off here, so the sentence reads as before, and the kind travels as the error's code: the
 * tool result keeps it, the app puts a card under the command that answers it.
 */
export class NativeRefusal extends HarnessError {
  constructor(capability, kind, message) {
    super(message, refusalCode(kind));
    this.name = 'NativeRefusal';
    this.capability = capability;
    this.kind = kind;
  }
}

const MARK = /^\[refused:([a-z-]+)\] /;
const CODE_PREFIX = 'NATIVE_REFUSED_';

/** `off` → `NATIVE_REFUSED_OFF`, `read-only` → `NATIVE_REFUSED_READ_ONLY`. */
export const refusalCode = kind => CODE_PREFIX + kind.toUpperCase().replace(/-/g, '_');

/** The kind a refusal code stands for, or undefined for any other error. */
export function refusalKind(code) {
  if (typeof code !== 'string' || !code.startsWith(CODE_PREFIX)) return undefined;
  return code.slice(CODE_PREFIX.length).toLowerCase().replace(/_/g, '-');
}

/** The addon's rejection as a `NativeRefusal` when it carries the mark, else undefined. */
export function refusalOf(capability, error) {
  const message = typeof error === 'string' ? error : error?.message;
  const mark = typeof message === 'string' ? MARK.exec(message) : null;
  return mark ? new NativeRefusal(capability, mark[1], message.slice(mark[0].length)) : undefined;
}
