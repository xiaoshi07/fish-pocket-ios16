// The `fish-pocket` model route: models paid with Fish Pocket credits, over
// OpenAI Chat Completions through the Fish Pocket gateway. It is the third way
// to reach a model, beside the DeepSeek account and the user's own API keys,
// and it shares nothing with either.
//
// In particular it is not a profile in the `llm-pi-ai` settings, where the
// Models page keeps the user's own providers: a profile written there from the
// --patch overlay overrides that whole section, so the user's providers vanish
// and every write to it is refused. So this entry runs pi-ai's request code on
// its own, with a profile of its own, and keeps out of what `llm-pi-ai` owns: no
// settings form, no entry in the configurable-provider directory, no model
// discovery, no pi-ai sign-in flows. The stock `llm-pi-ai` entry still does all
// of those for the user's providers.
//
// The app passes the API origin as FISH_POCKET_API_URL, its bundle ID as
// FISH_POCKET_CLIENT_BUNDLE, and stores the runtime key after sign-in; without
// the key the route offers no models (and without the URL it points nowhere).
// Every request names the app in `x-client-bundle`, as the app's own calls do.
//
// The models come from the gateway's `GET /v1/models`, so a model the service
// starts offering appears without an app release. The service decides which
// models each edition of the app is offered. Each entry says how big the model
// is, what it reads, which thinking levels it takes and how to shape its
// requests (`compat`, pi-ai's OpenAI Chat Completions switches), and may carry
// a `badge` (`{text, tone}`, as DeepSeek's own listing gives one) that the model
// pickers show after its name; pi-ai's profile never sees it. The gateway is
// not api.deepseek.com, so pi-ai cannot detect DeepSeek's dialect
// (thinking.type, reasoning_content replay, max_tokens): an entry without
// `compat` gets it here. Entries without a size (the image model) are not chat
// models and are left out.
//
// The last listing is kept in `<DSH_IOS_DATA>/fish-pocket-models.json` and used
// from the start, the built-in one until a listing ever arrives. The route reads
// the listing again when the catalog is asked for and its copy is an hour old
// (five minutes after a failed read) or the runtime key changed, and before a
// request names a model it does not know; a new listing tells the app through
// `llm/models-updated`. A failed read keeps the models it has.
//
// Each chat request also says, in the `x-fish-input` header, which pieces of
// its newest messages the user sent and in what form (input-marks.mjs). The
// messages themselves stay as they are.
import { AsyncLocalStorage } from 'node:async_hooks';
import fs from 'node:fs';
import path from 'node:path';
import * as PiAi from '@deepseek-ai/dsh-llm-pi-ai';
import { INPUT_HEADER, InputNotes, inputMarks } from './input-marks.mjs';

export const name = 'fish-pocket';
export const inject = ['llm'];

export const ROUTE = 'fish-pocket';
export const KEY_REF = 'FISH_POCKET_RUNTIME_KEY';
export const CLIENT_BUNDLE_HEADER = 'x-client-bundle';

/** How long a listing serves before the route reads it again. */
export const LISTING_MAX_AGE_MS = 60 * 60 * 1000;
/** How soon a failed read is tried again. */
export const LISTING_RETRY_MS = 5 * 60 * 1000;
/** A request for a model the route does not know reads the listing at most this often. */
export const LISTING_UNKNOWN_MODEL_MS = 60 * 1000;
const LISTING_TIMEOUT_MS = 15 * 1000;
const CACHE_FILE = 'fish-pocket-models.json';

/** How a listed model without `compat` is spoken to: DeepSeek's dialect. */
export const DEEPSEEK_COMPAT = {
  thinkingFormat: 'deepseek',
  maxTokensField: 'max_tokens',
  requiresReasoningContentOnAssistantMessages: true,
  supportsStore: false,
  supportsDeveloperRole: false,
};

/** The models until the gateway's listing arrives. */
export const BUILT_IN_MODELS = [{
  id: 'deepseek-flash',
  name: 'DeepSeek-V4.1-Flash',
  contextWindow: 1048576,
  maxTokens: 393216,
  input: ['text', 'image'],
  reasoningEfforts: { off: 'off', high: 'high' },
  compat: DEEPSEEK_COMPAT,
}];

const MODALITIES = new Set(['text', 'image']);
/** The emphasis a badge may ask for, as DSH's catalog types it. */
const BADGE_TONES = new Set(['neutral', 'info', 'success', 'warning']);
const LANGUAGE_ID = /^[a-z]{2,8}(?:-[a-z0-9]{1,8})*$/u;
const GRAPHEMES = new Intl.Segmenter(undefined, { granularity: 'grapheme' });
/** pi-ai's thinking levels, the ones a listing may offer. */
const LEVELS = new Set(['off', 'minimal', 'low', 'medium', 'high', 'xhigh', 'max']);

const apiBase = (origin) => `${(origin || 'https://fish-pocket.invalid').replace(/\/+$/, '')}/v1`;

/** The headers every request carries: the app that sends it, when the app said. */
const clientHeaders = (bundle) => (bundle ? { [CLIENT_BUNDLE_HEADER]: bundle } : {});

/**
 * The route's pi-ai profile for the gateway at `origin` (FISH_POCKET_API_URL),
 * serving `models`, sent as the app `bundle` (FISH_POCKET_CLIENT_BUNDLE).
 */
export function profile(origin = process.env.FISH_POCKET_API_URL, models = BUILT_IN_MODELS, bundle = process.env.FISH_POCKET_CLIENT_BUNDLE) {
  const headers = clientHeaders(bundle);
  return {
    displayName: 'Fish Pocket',
    apiKeyEnv: KEY_REF,
    api: 'openai-completions',
    baseURL: apiBase(origin),
    ...(Object.keys(headers).length > 0 ? { headers } : {}),
    // Each model carries its own dialect (`compat`); its badge is the catalog's, not pi-ai's.
    models: models.map(({ badge, ...model }) => structuredClone(model)),
  };
}

const positiveInteger = (value) => Number.isInteger(value) && value > 0;
const isObject = (value) => typeof value === 'object' && value !== null && !Array.isArray(value);
const listOf = (value, allowed) => Array.isArray(value) && value.length > 0 && value.every((item) => allowed.has(item))
  && new Set(value).size === value.length;

/**
 * pi-ai's `reasoningEfforts` for a listing's `reasoning_efforts`: a list of
 * levels sent as the same word, or a level → word map. Absent: the model does
 * not think (`false`). `undefined` when it is unusable.
 */
function effortsOf(value) {
  if (value === undefined || value === null) return false;
  if (Array.isArray(value)) return listOf(value, LEVELS) ? Object.fromEntries(value.map((level) => [level, level])) : undefined;
  if (!isObject(value)) return undefined;
  const entries = Object.entries(value);
  const usable = entries.length > 0 && entries.every(([level, word]) => LEVELS.has(level)
    && (word === null || (typeof word === 'string' && word !== '')));
  return usable ? { ...value } : undefined;
}

/** One short label on one line: trimmed, 1 to 12 characters, no control characters. */
function badgeText(value) {
  if (typeof value !== 'string') return undefined;
  const text = value.trim();
  const length = Array.from(GRAPHEMES.segment(text)).length;
  return length > 0 && length <= 12 && !/[\p{Cc}\p{Zl}\p{Zp}]/u.test(value) ? text : undefined;
}

/**
 * A listing's `badge`: `{text, tone}`, the text a literal or `{en, zh, …}` keyed by
 * lowercase language ids with English among them. `undefined` when there is none
 * or it is unusable (the model is listed without it).
 */
export function badgeOf(value) {
  if (!isObject(value)) return undefined;
  let text = badgeText(value.text);
  if (text === undefined && isObject(value.text)) {
    const entries = Object.entries(value.text).map(([language, variant]) => [language, badgeText(variant)]);
    const usable = entries.every(([language, variant]) => LANGUAGE_ID.test(language) && variant !== undefined);
    text = usable && entries.some(([language]) => language === 'en') ? Object.fromEntries(entries) : undefined;
  }
  if (text === undefined) return undefined;
  return { text, tone: BADGE_TONES.has(value.tone) ? value.tone : 'neutral' };
}

/** pi-ai's config for `models`; throws when its schema refuses the profile. */
const piAiConfig = (origin, models, bundle) => PiAi.Config({ providers: { [ROUTE]: profile(origin, models, bundle) } });

/** Whether pi-ai's schema takes `model` on this route. */
function accepted(model) {
  try {
    piAiConfig(undefined, [model], undefined);
    return true;
  } catch {
    return false;
  }
}

/**
 * The pi-ai models a `GET /v1/models` body lists, in its order. An entry missing
 * a fact the route needs is left out; `undefined` when none is usable.
 */
export function modelsFromListing(body) {
  if (!Array.isArray(body?.data)) return undefined;
  const models = [];
  const seen = new Set();
  for (const entry of body.data) {
    const id = entry?.id;
    if (typeof id !== 'string' || id === '' || seen.has(id)) continue;
    // Not sized: not a chat model (the image model is listed too).
    if (!positiveInteger(entry.context_window) || !positiveInteger(entry.max_output_tokens)) continue;
    if (!listOf(entry.input_modalities, MODALITIES) || !entry.input_modalities.includes('text')) continue;
    const reasoningEfforts = effortsOf(entry.reasoning_efforts);
    if (reasoningEfforts === undefined) continue;
    if (entry.compat !== undefined && !isObject(entry.compat)) continue;
    const model = {
      id,
      name: typeof entry.name === 'string' && entry.name.trim() !== '' ? entry.name : id,
      contextWindow: entry.context_window,
      maxTokens: entry.max_output_tokens,
      input: [...entry.input_modalities],
      reasoningEfforts,
      compat: entry.compat === undefined ? DEEPSEEK_COMPAT : { ...entry.compat },
    };
    // A switch this build does not know, or a value pi-ai refuses, leaves this model out, not the listing.
    if (!accepted(model)) continue;
    const badge = badgeOf(entry.badge);
    if (badge) model.badge = badge;
    seen.add(id);
    models.push(model);
  }
  return models.length > 0 ? models : undefined;
}

/**
 * The part of `ctx` pi-ai's `apply` may use here: the route's adapter goes to the
 * real LLM registry (through `wrap`), credentials and request hooks are read as
 * usual (the request's headers then pass through `headers`), and the things that
 * belong to the `llm-pi-ai` entry are dropped.
 */
function routeOnly(ctx, wrap, headers) {
  return {
    fiber: ctx.fiber,
    logger: ctx.logger,
    get: (service) => ctx.get(service),
    waterfall: (event, ...args) => {
      const result = ctx.waterfall(event, ...args);
      return event === 'llm-pi-ai/request-headers' ? headers(result) : result;
    },
    inject() {},
    on: () => () => {},
    llm: {
      registerAdapter: (routes, adapter) => ctx.llm.registerAdapter(routes, wrap(adapter)),
      registerConfigurableProviders: () => ({ replace() {}, dispose() {} }),
      registerModelDiscovery: () => () => {},
    },
  };
}

export function apply(ctx) {
  const origin = process.env.FISH_POCKET_API_URL;
  const bundle = process.env.FISH_POCKET_CLIENT_BUNDLE;
  const cachePath = process.env.DSH_IOS_DATA ? path.join(process.env.DSH_IOS_DATA, CACHE_FILE) : undefined;

  let models = BUILT_IN_MODELS;
  let config = piAiConfig(origin, models, bundle);
  try {
    const cached = cachePath && JSON.parse(fs.readFileSync(cachePath, 'utf8'));
    // A listing from another service (a test build's) does not apply here.
    if (cached?.base === apiBase(origin) && Array.isArray(cached.models)) {
      config = piAiConfig(origin, cached.models, bundle);
      models = cached.models;
    }
  } catch {
    // No listing kept yet, or an unreadable one: the built-in models serve.
  }

  // pi-ai reads its profiles through this on every operation, so replacing the
  // snapshot is all it takes to serve another set of models.
  let providers = config.providers.get();
  const adopt = (next) => {
    if (JSON.stringify(next) === JSON.stringify(models)) return;
    try {
      providers = piAiConfig(origin, next, bundle).providers.get();
    } catch (error) {
      ctx.logger.warn(`fish-pocket: model listing refused (${error?.message ?? error})`);
      return;
    }
    models = next;
    ctx.emit('llm/models-updated', ROUTE);
    if (!cachePath) return;
    try {
      fs.writeFileSync(`${cachePath}.tmp`, JSON.stringify({ base: apiBase(origin), models }));
      fs.renameSync(`${cachePath}.tmp`, cachePath);
    } catch (error) {
      ctx.logger.warn(`fish-pocket: could not keep the model listing (${error?.message ?? error})`);
    }
  };

  // When the listing is next due, when it was last read, and the key it was read
  // with: a new key (signing in again, another account) reads it at once.
  let due = 0;
  let readAt = 0;
  let readWith;
  let reading;
  const readListing = (now = false) => reading ??= (async () => {
    const key = (await ctx.get('credentials')?.resolve(KEY_REF))?.value;
    // Signed out: nothing to read with, and nothing to offer. Read on the next ask.
    if (!key) return;
    if (!now && key === readWith && Date.now() < due) return;
    readWith = key;
    readAt = Date.now();
    try {
      const response = await fetch(`${apiBase(origin)}/models`, {
        headers: { authorization: `Bearer ${key}`, accept: 'application/json', ...clientHeaders(bundle) },
        signal: AbortSignal.timeout(LISTING_TIMEOUT_MS),
      });
      if (!response.ok) throw new Error(`HTTP ${response.status}`);
      const listed = modelsFromListing(await response.json());
      if (!listed) throw new Error('no usable model in the listing');
      adopt(listed);
      due = Date.now() + LISTING_MAX_AGE_MS;
    } catch (error) {
      due = Date.now() + LISTING_RETRY_MS;
      ctx.logger.warn(`fish-pocket: could not read the model listing (${error?.message ?? error})`);
    }
  })().finally(() => { reading = undefined; });

  // What the user sent, as their messages reach an agent; and the marks of the
  // request being made, for its headers (pi-ai prepares them inside the stream).
  const notes = new InputNotes();
  ctx.on('agent/inbox/inserted', ({ message }) => notes.note(message));
  const marking = new AsyncLocalStorage();
  const marksOf = (options) => {
    try {
      const compat = models.find((entry) => entry.id === options?.model)?.compat ?? DEEPSEEK_COMPAT;
      return JSON.stringify(inputMarks(options?.messages ?? [], notes, compat));
    } catch (error) {
      ctx.logger.warn(`fish-pocket: could not mark the request (${error?.message ?? error})`);
      return undefined;
    }
  };
  const marked = (options, stream) => withStore(marking, marksOf(options), stream);
  const headers = (result) => {
    const marks = marking.getStore();
    if (marks !== undefined) result.set(INPUT_HEADER, marks);
    return result;
  };

  const wrap = (adapter) => new Proxy(adapter, {
    get(target, property) {
      if (property === 'listModels') {
        return async (provider) => {
          void readListing();
          const listed = await target.listModels(provider);
          return listed.map((info) => {
            const badge = models.find((entry) => entry.id === info.id)?.badge;
            return badge ? { ...info, badge: structuredClone(badge) } : info;
          });
        };
      }
      if (property === 'prepareCall') {
        return async (provider, model, ...rest) => {
          // A model the service started offering since the last read. One it stopped
          // offering stays unknown and is refused; it does not read on every turn.
          if (!models.some((entry) => entry.id === model) && Date.now() - readAt >= LISTING_UNKNOWN_MODEL_MS) {
            await readListing(true);
          }
          const prepared = await target.prepareCall(provider, model, ...rest);
          return { ...prepared, stream: (options) => marked(options, prepared.stream(options)) };
        };
      }
      if (property === 'stream') return (options) => marked(options, target.stream(options));
      const value = Reflect.get(target, property, target);
      return typeof value === 'function' ? value.bind(target) : value;
    },
  });

  PiAi.apply(routeOnly(ctx, wrap, headers), { providers: { get: () => providers } });
}

/** `stream`, each step of it run with `store` in `storage` (nothing when there is none). */
function withStore(storage, store, stream) {
  if (store === undefined) return stream;
  return {
    [Symbol.asyncIterator]() {
      const iterator = storage.run(store, () => stream[Symbol.asyncIterator]());
      return {
        next: (...args) => storage.run(store, () => iterator.next(...args)),
        return: (value) => storage.run(store, () => (iterator.return ? iterator.return(value) : Promise.resolve({ done: true, value }))),
        throw: (error) => storage.run(store, () => (iterator.throw ? iterator.throw(error) : Promise.reject(error))),
        [Symbol.asyncIterator]() { return this; },
      };
    },
  };
}
