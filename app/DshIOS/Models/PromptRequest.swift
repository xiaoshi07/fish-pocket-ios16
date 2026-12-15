import Foundation

/// The request id the app mints for each prompt it sends (`session/prompt`'s and
/// `subagents/prompt`'s `requestId`, kept on the message as `source.rpcId`) says how the
/// user sent it: `fp:<chat>:<form>:<where each attachment came from, comma-separated>:<uuid>`.
/// The engine's `fish-pocket` route reads it back to tell the Fish Pocket service which
/// pieces of a request the user sent and in what form (the `x-fish-input` header). Anything
/// else reads it as an opaque id, as before.
enum PromptRequest {
    /// How the words of a prompt were sent.
    enum Form: String {
        /// Typed or pasted into the composer.
        case typed
        /// Words spoken to the composer (按住说话) are in it.
        case voice
        /// Said on a voice call.
        case call
        /// Sent by the app for the user: 继续, regenerating, a resend, a Mini App, a shortcut.
        case app
    }

    /// Where an attachment came from.
    enum Origin: String {
        case camera, library, paste, share, file, drop, unknown
    }

    /// A new request id for a prompt in `chat` (`session`, `subagent`, `bot`, `group`).
    static func id(chat: String, form: Form, origins: [Origin] = []) -> String {
        // Usage statistics count the kind of chat and how it was sent, never the words (`Telemetry`).
        Telemetry.record("send.\(chat).\(form.rawValue)")
        for origin in origins { Telemetry.record("attach.\(origin.rawValue)") }
        Telemetry.first("send")
        return "fp:\(chat):\(form.rawValue):\(origins.map(\.rawValue).joined(separator: ",")):\(UUID().uuidString.lowercased())"
    }

    /// The kind of chat `session` is: a subagent, a Bot's own chat, a group, or an ordinary session.
    @MainActor
    static func chat(of session: SessionModel?, app: AppModel) -> String {
        guard let session else { return "session" }
        if session.subagentAddress != nil { return "subagent" }
        switch app.botTeam.route(ofSession: session.sessionId) {
        case .bot: return "bot"
        case .room: return "group"
        case nil: return "session"
        }
    }
}
