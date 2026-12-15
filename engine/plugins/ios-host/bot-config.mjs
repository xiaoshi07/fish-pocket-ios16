// DS Bot's config on iOS: the user's profile value, resolved by Cordis as usual,
// with the app's defaults and the switches it keeps off applied on top. The
// config editor still owns the original value, including across live edits.
//
// Always off, whatever the profile says:
// - updateCheck: DS Bot is pinned to the version the app is tested with
//   (pins.json), so no update button and no DSH update offer.
// - commandShield: it replaces every DSH slash command in a Bot's chat with an
//   English refusal. The app already hides the ones a Bot must not run
//   (BotComposer.hiddenCommands); the shield would only break /export there.
// - telemetry (0.4): usage pings to DS Bot's collector once the user agrees in a
//   prompt the app never shows; off like the official collectors.
export function apply(ctx) {
  ctx.on('internal/config', (fiber, next) => {
    const config = next();
    const entry = fiber.entry;
    // Only the ds-bot entry itself, not the child plugins it mounts under it.
    if (entry?.options.id !== 'bot' || entry.options.name !== 'ds-bot' || fiber.parent.fiber?.entry === entry) {
      return config;
    }
    return {
      ...config,
      mainName: config?.mainName ?? '大肥鱼',
      mainRole: config?.mainRole ?? '',
      updateCheck: false,
      commandShield: false,
      telemetry: false,
    };
  }, { prepend: true, global: true });
  ctx.provide('iosBotConfig', true);
}
