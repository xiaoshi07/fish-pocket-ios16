import CryptoKit
import Foundation

/// Whether a photo can be a Bot's or a group's picture, or a drawing a Mini App's icon (`miniapp`,
/// `MiniAppIconWork`), as the Fish Pocket service says
/// (`POST /v1/avatars/check` with `{kind, image, scene}`, answered `200 {ok}`; `scene` as for texts,
/// `ReviewScene`). Only the mainland edition
/// asks, once the user is signed in (`FishPocketGate`).
///
/// Only `{ok: false}` stops a photo. Anything else lets it through: a service that does not know the
/// call, an error, no answer within a few seconds. `{ok: false, limited: true}` is no verdict: too
/// many pictures of this account were asked about lately, so the picture is not used now and asked
/// about again later (the service answers so rather than with a 429, which an app lets through).
///
/// A photo being saved is asked about every time: the service keeps its verdicts, so asking again
/// costs it nothing, and a review switched on there holds at once. The answers are also kept on this
/// device, by a hash of the kind and the picture, for when the service cannot be asked.
actor AvatarCheck {
    enum Kind: String, Sendable { case bot, group, miniapp }

    /// What asking the service came to.
    enum Answer: Sendable, Equatable {
        /// The service answered: whether the picture can be used.
        case usable(Bool)
        /// The service asked to wait (`limited`): no verdict.
        case limited
        /// Nothing to ask: no account here, or not this edition.
        case unavailable
        /// The call failed or answered something else.
        case failed
    }

    typealias Ask = @Sendable (Kind, String, ReviewScene) async -> Answer

    private let ask: Ask
    private let file: URL?
    private var known: [String: Bool]

    init(file: URL?, ask: @escaping Ask) {
        self.ask = ask
        self.file = file
        let stored = file.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode(Stored.self, from: $0) }
        known = stored?.known ?? [:]
    }

    /// What checking a picture came to.
    enum Decision: Sendable, Equatable {
        /// What the service says; when it cannot be asked now, what it said before.
        case usable(Bool)
        /// It could not be asked and was not asked before: let through, and asked about again later.
        case unknown
        /// It asked to wait: not used now, and asked about again later.
        case tooMany
    }

    /// What the service says of a picture (`data:` URL, as the Bot keeps it), kept on this device.
    func decide(_ picture: String, kind: Kind, scene: ReviewScene) async -> Decision {
        guard !picture.isEmpty else { return .usable(true) }
        let key = Self.key(picture, kind: kind)
        switch await ask(kind, picture, scene) {
        case .usable(let usable):
            remember(key, usable)
            return .usable(usable)
        case .limited:
            return .tooMany
        case .unavailable, .failed:
            return known[key].map(Decision.usable) ?? .unknown
        }
    }

    /// Before saving a picture: false when the service says it cannot be used or asks to wait, or
    /// cannot be asked now and said so before.
    func usable(_ picture: String, kind: Kind, scene: ReviewScene) async -> Bool {
        switch await decide(picture, kind: kind, scene: scene) {
        case .usable(let usable): usable
        case .unknown: true
        case .tooMany: false
        }
    }

    // MARK: Kept on this device

    private struct Stored: Codable {
        var known: [String: Bool]
    }

    private func remember(_ key: String, _ usable: Bool) {
        known[key] = usable
        guard let file, let data = try? JSONEncoder().encode(Stored(known: known)) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }

    /// The picture is not kept, only this.
    static func key(_ picture: String, kind: Kind) -> String {
        SHA256.hash(data: Data("\(kind.rawValue)\n\(picture)".utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
