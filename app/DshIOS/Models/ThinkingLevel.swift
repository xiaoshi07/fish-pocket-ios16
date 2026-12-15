/// The thinking level a model runs at, for showing it: the 「思考」 switch, the level a
/// model's summary names, the level marked in the model list.
enum ThinkingLevel {
    /// The ids a model's level that turns thinking off goes by.
    static let offIDs: Set<String> = ["off", "none", "disabled"]

    /// The model's level that turns thinking off, when it has one.
    static func off(in ids: [String]) -> String? {
        ids.first { offIDs.contains($0) }
    }

    /// The level in force when the user has picked none. The engine's own default, when it
    /// reports one. A route that reports levels but no default (the pi-ai ones, Fish Pocket
    /// among them) sends a request without a level exactly as it sends its off level, so
    /// that model is not thinking: showing it as on would be wrong. Nil when the model has
    /// neither a default nor an off level.
    static func implicit(defaultEffort: String?, ids: [String]) -> String? {
        defaultEffort ?? off(in: ids)
    }
}
