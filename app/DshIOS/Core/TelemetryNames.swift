import Foundation

/// The names usage statistics count things by (`Telemetry`): which counter and page names are
/// kept, in the shapes the service takes. What a tool call becomes is decided in the engine, which
/// counts the agent's work (engine/plugins/ios-telemetry). Plain Foundation, so
/// `scripts/test-swift-units.sh` checks it.
enum TelemetryNames {
    /// A counter's name in the form the service takes (`send.bot.typed`): up to four lowercase words
    /// joined by dots, 48 characters at most; or nil.
    static func counter(_ name: String) -> String? {
        let key = name.lowercased()
        return key.count <= 48 && key.range(of: #"^[a-z][a-z0-9_-]{0,31}(\.[a-z0-9_-]{1,32}){0,3}$"#, options: .regularExpression) != nil ? key : nil
    }

    /// A page's name in the form the service takes (`bots`, `sessions`): one lowercase word; or nil.
    static func screen(_ name: String) -> String? {
        name.range(of: #"^[a-z][a-z0-9_-]{0,31}$"#, options: .regularExpression) != nil ? name : nil
    }
}
