import Foundation

/// The Fish Pocket service's content safety review, as the app sees it. A round the service
/// refuses still ends with an ordinary answer (older versions of the app show it as one), whose
/// id carries a fixed prefix; the engine keeps the id with the message
/// (`source.replayState.response.responseId`). The app goes by that id, never by the answer's
/// wording, to hide what was refused.
enum FishPocketModeration {
    /// How the service starts a refused round's answer id (its `MODERATED_ID_PREFIX`).
    static let idPrefix = "fp-moderated-"

    /// Whether an assistant message is the service's refusal.
    static func refused(_ message: JSON) -> Bool {
        message["source"]["replayState"]["response"]["responseId"].string?.hasPrefix(idPrefix) == true
    }
}

extension FishPocketModeration {
    /// The title a conversation whose first message was refused gets: an automatic one would come
    /// from that message (and be the refusal, or worse, a summary of what was refused).
    static var neutralTitle: String { String(localized: "无法处理的对话") }

    /// Whether a conversation's first message from the user is a refused one.
    static func firstTurnRefused(_ items: [TimelineItem]) -> Bool {
        for item in items {
            switch item {
            case .moderated: return true
            case .user: return false
            default: continue
            }
        }
        return false
    }

    /// Conversations already retitled, so a title the user gives one later is left alone. Kept in a
    /// file of its own: writing UserDefaults would redraw every view that reads it.
    private static let retitledFile: URL = {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("moderation-retitled.json")
    }()

    private static let retitledLock = NSLock()

    /// Claims the retitling of a conversation: true the first time only.
    static func claimRetitle(_ sessionId: String) -> Bool {
        retitledLock.withLock {
            var ids = (try? Data(contentsOf: retitledFile)).flatMap { try? JSONDecoder().decode([String].self, from: $0) } ?? []
            guard !ids.contains(sessionId) else { return false }
            ids.append(sessionId)
            if let data = try? JSONEncoder().encode(ids.suffix(2_000)) { try? data.write(to: retitledFile, options: .atomic) }
            return true
        }
    }
}
