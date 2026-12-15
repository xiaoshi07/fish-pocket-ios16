// The model and thinking level of one Session, set without touching the default new Sessions
// start on. DSH's `session/selectModel` also saves what it selects as that default (the composer
// behaves like the web UI); a Mini App picking a model for its own conversations
// (`fishpocket.agent.run(prompt, {model, effort})`) must not change what the user starts on.
//
//   POST /api/ios-host/session-model  { sessionId, model?, effort? }  → { selected: {provider, model, reasoningEffort?} }
//
// `model` is `provider/model`, as the model catalog lists it. `effort` is one of that model's
// thinking levels. Without `model`, the effort applies to the model the Session runs on now;
// with `model` and no `effort`, the model runs at its own default level. The selection is
// recorded in the Session (`agent.model.select`, the call `selectModel` itself makes after it
// checks the same things), so it holds across restarts and shows in the app's model picker.

export const ROUTE = '/api/ios-host/session-model';

const json = (value, status = 200) =>
  new Response(JSON.stringify(value), { status, headers: { 'content-type': 'application/json' } });

const failure = (kind, message, status) => json({ error: { kind, message } }, status);

/**
 * The selection a request asks for.
 * @param {{groups: {id: string, models: {id: string, reasoning?: {efforts: {id: string}[]}}[]}[]}} catalog - `session.modelCatalog()`.
 * @param {{provider: string, model: string, reasoningEffort?: string} | undefined} current - what the Session runs on now.
 * @param {{model?: string, effort?: string}} wanted
 * @returns {{selection: {provider: string, model: string, reasoningEffort?: string}} | {error: {kind: string, message: string}}}
 */
export function chooseSelection(catalog, current, { model, effort }) {
  let provider, id;
  if (model !== undefined) {
    const slash = model.indexOf('/');
    if (slash <= 0 || slash === model.length - 1) {
      return { error: { kind: 'invalid-argument', message: `a model is "provider/model", as agent.models() lists it; "${model}" is not` } };
    }
    provider = model.slice(0, slash);
    id = model.slice(slash + 1);
  } else if (current !== undefined) {
    ({ provider, model: id } = current);
  } else {
    return { error: { kind: 'unavailable', message: 'no model is set up yet' } };
  }
  const entry = catalog.groups.find((group) => group.id === provider)?.models.find((candidate) => candidate.id === id);
  if (entry === undefined) {
    return { error: { kind: 'not-found', message: `${provider}/${id} is not one of the models agent.models() lists` } };
  }
  if (effort === undefined) return { selection: { provider, model: id } };
  const levels = entry.reasoning?.efforts?.map((level) => level.id) ?? [];
  if (!levels.includes(effort)) {
    const known = levels.length ? `its levels are ${levels.join(', ')}` : 'it has no thinking levels';
    return { error: { kind: 'invalid-argument', message: `${provider}/${id} has no thinking level "${effort}": ${known}` } };
  }
  return { selection: { provider, model: id, reasoningEffort: effort } };
}

/** Registers the route on `ctx.connection.fetch`. */
export function installSessionModel(ctx) {
  ctx.effect(() => ctx.connection.fetch.register({
    path: ROUTE,
    methods: ['POST'],
    requestBody: 'buffered',
    fetch: async (request) => {
      let body;
      try { body = await request.json(); } catch { body = undefined; }
      const sessionId = typeof body?.sessionId === 'string' ? body.sessionId.trim() : '';
      const text = (value) => (typeof value === 'string' && value.trim() ? value.trim() : undefined);
      const model = text(body?.model);
      const effort = text(body?.effort);
      if (!sessionId || (model === undefined && effort === undefined)) {
        return failure('invalid-argument', 'expected { sessionId, model?, effort? } with a model or an effort', 400);
      }
      const controller = ctx.get('sessionController');
      const resolved = await controller.resolveAgent(sessionId);
      if ('error' in resolved) return failure('not-found', String(resolved.error), 404);
      const catalog = await controller.modelCatalog();
      const chosen = chooseSelection(catalog, resolved.agent.model.current() ?? catalog.default, { model, effort });
      if ('error' in chosen) return failure(chosen.error.kind, chosen.error.message, chosen.error.kind === 'not-found' ? 404 : 400);
      try {
        // What selectModel checks before it records: the route resolves to a callable adapter.
        await ctx.get('llm')?.resolveCallConfig?.(chosen.selection);
      } catch (error) {
        return failure('unavailable', error instanceof Error ? error.message : String(error), 409);
      }
      resolved.agent.model.select(chosen.selection);
      return json({ selected: chosen.selection });
    },
  }), 'ios-host: session model');
}
