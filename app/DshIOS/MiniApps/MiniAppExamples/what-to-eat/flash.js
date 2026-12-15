// The model this app's conversations run on: DeepSeek Flash with thinking off. The answers here
// are short, so quick and cheap beats thorough. Flash on the connection of the user's default
// comes first; a user without Flash gets their default.
let chosen = null;

/// `{model, effort}` for a new conversation, or `{}` to run it on the user's default.
export function flash() {
  const fp = window.fishpocket;
  if (!fp || !fp.canUse('agent.models')) return Promise.resolve({});
  if (!chosen) {
    chosen = fp.agent.models().then(({ default: base, models }) => {
      const on = String(base?.model || '').split('/')[0];
      const all = (models || []).filter((entry) => /deepseek.*flash/i.test(entry.model));
      const pick = all.find((entry) => entry.model.startsWith(`${on}/`)) || all[0];
      if (!pick) return {};
      return pick.efforts?.some((level) => level.id === 'off') ? { model: pick.model, effort: 'off' } : { model: pick.model };
    }, () => ({}));
  }
  return chosen;
}
