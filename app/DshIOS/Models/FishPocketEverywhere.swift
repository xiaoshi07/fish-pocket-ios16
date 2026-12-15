import Foundation

/// 全部使用 Fish Pocket: every global default that can go through the Fish Pocket account, set
/// to it at once. The default model new sessions start on, the model new Bots start on (back to
/// following that default), hold-to-talk, reading aloud and voice messages, calls, and image
/// generation. Only the defaults: a conversation or a Bot that picked its own model or voice
/// keeps it. Nothing here runs unless the user asks for it.
@MainActor
enum FishPocketEverywhere {
    static let modelNamespace = "agent-default-model"

    /// Every default already goes through Fish Pocket. Image generation counts once its plugin
    /// is up; the default model needs the engine's settings.
    static func applied(_ app: AppModel) -> Bool {
        let mirror = app.settings
        guard mirror.namespace(modelNamespace)?["value"]["provider"].string == FishPocketAPI.provider else { return false }
        guard VolcSpeech.shared.route == .fishPocket,
              VoicePreferences.shared.source == .volcengine,
              VoicePreferences.shared.readingSource == .volcengine else { return false }
        if mirror.serves(ImageGenModel.namespace),
           !FishPocketImageGen.isChosen(mirror.namespace(ImageGenModel.namespace)?["value"] ?? .null) { return false }
        return botsFollow(app)
    }

    /// Switch every default. The model first: it needs the account's models, and when they are
    /// not there nothing else is changed.
    static func apply(_ app: AppModel) async throws {
        let mirror = app.settings
        if !mirror.loaded { await mirror.reload() }
        guard mirror.serves(modelNamespace) else { throw Failure.notReady }
        let catalog = try await app.client.call("session/modelCatalog")
        guard let model = catalog["groups"].array.first(where: { $0["id"].string == FishPocketAPI.provider })?["models"].array.first?["id"].string
        else { throw Failure.noModels }
        var ops: [SettingsOp] = [.set(["provider"], .string(FishPocketAPI.provider)), .set(["model"], .string(model))]
        // A thinking level picked for another provider's model may not exist on this one.
        if mirror.namespace(modelNamespace)?["value"].has(["reasoningEffort"]) == true { ops.append(.unset(["reasoningEffort"])) }
        try await mirror.mutate(modelNamespace, ops, expectedRevision: mirror.namespace(modelNamespace)?["revision"].int)

        // The way in is shared by calls, hold-to-talk and reading aloud; voice messages follow reading.
        VolcSpeech.shared.route = .fishPocket
        VoicePreferences.shared.source = .volcengine
        VoicePreferences.shared.readingSource = .volcengine

        if mirror.serves(ImageGenModel.namespace) { try await FishPocketImageGen.choose(in: mirror) }

        if !botsFollow(app) { _ = await app.botTeam.setPrefs(["defaultBotModel": .null]) }
    }

    /// New Bots start on the default model, or on a Fish Pocket one picked for them.
    private static func botsFollow(_ app: AppModel) -> Bool {
        guard let ref = app.botTeam.prefs["defaultBotModel"].string, !ref.isEmpty else { return true }
        return ref.hasPrefix(FishPocketAPI.provider + "/")
    }

    enum Failure: LocalizedError {
        case notReady, noModels

        var errorDescription: String? {
            switch self {
            case .notReady: String(localized: "引擎还没准备好，稍后再试")
            case .noModels: String(localized: "Fish Pocket 的模型还没加载出来，稍后再试")
            }
        }
    }
}
