import MediaPlayer
import MusicKit
import SwiftUI
import WeatherKit

/// `fishpocket.music.*` and `fishpocket.weather.*` (SDK 1.1): the agent's `music` and `weather`
/// capabilities (native/ios-native), reached through the app's own entry, so the same write policy
/// applies and each use is recorded with the app as its source. What crosses back is the
/// capability's answer as it is, less the fields that are only for the record.
@MainActor
extension MiniAppNative {
    /// The artwork side a page gets unless it asks for another (0: none). Pages show covers; the
    /// agent, which cannot see them, gets none by default.
    static let defaultArtwork = 300

    static func music(_ method: String, _ args: JSON, app: MiniApp, page: MiniAppPage?) async throws -> JSON {
        try await authorize(.music, app: app, page: page)
        let artwork = try artworkSide(args)
        switch method {
        case "music.search":
            guard let query = args["query"].string, !query.isEmpty else {
                throw MiniAppSDKError("invalid-argument", "search needs the text to look for.")
            }
            var call: [String: Any] = ["query": query, "kind": args["kind"].string ?? "song", "artwork": artwork]
            if let limit = args["limit"].int { call["limit"] = limit }
            return try await answer("music", "search", call, app: app)
        case "music.playlists":
            return try await answer("music", "playlists", ["artwork": artwork], app: app)
        case "music.nowPlaying":
            return try await answer("music", "now", ["artwork": artwork], app: app)
        case "music.play":
            var call: [String: Any] = [:]
            if let shuffle = args["shuffle"].bool { call["shuffle"] = shuffle }
            if !args["songs"].array.isEmpty { call["songs"] = args["songs"].array.compactMap(\.string) }
            for kind in ["album", "artist", "playlist"] {
                if let id = args[kind].string { call[kind] = id }
            }
            return try await answer("music", "play", call, app: app)
        case "music.control":
            let action = args["action"].string ?? ""
            switch action {
            case "pause", "next": return try await answer("music", action, [:], app: app)
            // Like the Music app's own button: back to the start a few seconds in, or on the first song.
            case "previous": return try await answer("music", action, ["restart": true], app: app)
            case "resume": return try await answer("music", "play", [:], app: app)
            default: throw MiniAppSDKError("invalid-argument", "The action is 'pause', 'resume', 'next' or 'previous'.")
            }
        case "music.catalog.search":
            guard let query = args["query"].string, !query.isEmpty else {
                throw MiniAppSDKError("invalid-argument", "catalog.search needs the text to look for.")
            }
            var call: [String: Any] = ["query": query, "artwork": artwork]
            if !args["types"].array.isEmpty { call["types"] = args["types"].array.compactMap(\.string) }
            if let limit = args["limit"].int { call["limit"] = limit }
            return try await answer("music", "catalog", call, app: app)
        case "music.catalog.charts":
            var call: [String: Any] = ["artwork": artwork]
            if !args["types"].array.isEmpty { call["types"] = args["types"].array.compactMap(\.string) }
            if let limit = args["limit"].int { call["limit"] = limit }
            return try await answer("music", "charts", call, app: app)
        case "music.catalog.play":
            var call: [String: Any] = [:]
            if let shuffle = args["shuffle"].bool { call["shuffle"] = shuffle }
            if !args["songs"].array.isEmpty { call["songs"] = args["songs"].array.compactMap(\.string) }
            if let start = args["start"].string { call["start"] = start }
            for kind in ["album", "playlist"] {
                if let id = args[kind].string { call[kind] = id }
            }
            return try await answer("music", "play-catalog", call, app: app)
        case "music.subscription":
            return try await answer("music", "subscription", [:], app: app)
        case "music.subscribe":
            return try await subscribe(app: app, page: page)
        default:
            throw MiniAppSDKError("unsupported", "fishpocket.\(method) is not in this version of Fish Pocket.")
        }
    }

    /// Weather at a point the page names. No card: a forecast for coordinates says nothing about
    /// the user (the page's own position is `location.getCurrent`, which has one).
    static func weather(_ method: String, _ args: JSON, app: MiniApp) async throws -> JSON {
        guard let latitude = args["latitude"].double, let longitude = args["longitude"].double else {
            throw MiniAppSDKError("invalid-argument", "Weather needs 'latitude' and 'longitude' as numbers.")
        }
        var call: [String: Any] = ["latitude": latitude, "longitude": longitude]
        let op: String
        switch method {
        case "weather.current": op = "current"
        case "weather.hourly":
            op = "hourly"
            if let hours = args["hours"].int { call["hours"] = hours }
        case "weather.daily":
            op = "daily"
            if let days = args["days"].int { call["days"] = days }
        default:
            throw MiniAppSDKError("unsupported", "fishpocket.\(method) is not in this version of Fish Pocket.")
        }
        var result = try await coded { try await invoke("weather", op, call, app: app) }
        // Apple asks for its mark beside the data, linked to the legal page. The agent's answer
        // carries the name and the link; a page also needs the mark to show.
        if var attribution = result["attribution"] as? [String: Any],
           let marks = try? await WeatherService.shared.attribution {
            attribution["markLight"] = marks.combinedMarkLightURL.absoluteString
            attribution["markDark"] = marks.combinedMarkDarkURL.absoluteString
            result["attribution"] = attribution
        }
        return try json(result)
    }

    private static func artworkSide(_ args: JSON) throws -> Int {
        guard !args["artwork"].isNull else { return defaultArtwork }
        guard let side = args["artwork"].int, side >= 0 else {
            throw MiniAppSDKError("invalid-argument", "'artwork' is a size in pixels, or 0 for none.")
        }
        return side
    }

    private static func answer(_ capability: String, _ op: String, _ args: [String: Any], app: MiniApp) async throws -> JSON {
        try json(try await coded { try await invoke(capability, op, args, app: app) })
    }

    /// A refusal the capability tagged (`[refused:no-subscription] …`) becomes that code, so a
    /// page can tell "needs Apple Music" from "the user said no" without reading the sentence.
    private static func coded(_ run: () async throws -> [String: Any]) async throws -> [String: Any] {
        do {
            return try await run()
        } catch let error as MiniAppSDKError {
            guard error.message.hasPrefix("[refused:"), let end = error.message.firstIndex(of: "]") else { throw error }
            let code = String(error.message[error.message.index(error.message.startIndex, offsetBy: 9)..<end])
            let message = error.message[error.message.index(after: end)...].trimmingCharacters(in: .whitespaces)
            throw MiniAppSDKError(code == "off" ? "denied" : code, message)
        }
    }

    /// The capability's answer for the page: `action` and `auditSummary` are the record's.
    private static func json(_ result: [String: Any]) throws -> JSON {
        var result = result
        result["action"] = nil
        result["auditSummary"] = nil
        return try JSON.parse(JSONSerialization.data(withJSONObject: result))
    }

    /// Apple's own subscription sheet, over the app. `{canPlay}` once it closes: whether the
    /// account can now play from the catalogue.
    private static func subscribe(app: MiniApp, page: MiniAppPage?) async throws -> JSON {
        guard let page else { throw MiniAppSDKError("unavailable", "The app is not on screen.") }
        let before: MusicSubscription
        do {
            before = try await MusicSubscription.current
        } catch let error as MusicSubscription.Error {
            if case .privacyAcknowledgementRequired = error {
                throw MiniAppSDKError("privacy", "The user has not yet accepted Apple Music's privacy notice on this device. Opening the Music app once shows it.")
            }
            throw MiniAppSDKError("unavailable", error.localizedDescription)
        } catch {
            throw MiniAppSDKError("unavailable", error.localizedDescription)
        }
        if before.canPlayCatalogContent { return ["canPlay": .bool(true)] }
        guard before.canBecomeSubscriber else {
            throw MiniAppSDKError("unavailable", "This Apple Account cannot start an Apple Music subscription here.")
        }
        await page.offerMusic()
        let after = try? await MusicSubscription.current
        return ["canPlay": .bool(after?.canPlayCatalogContent ?? false)]
    }
}

extension MiniAppPage {
    /// Show Apple Music's subscription offer and wait until it is closed.
    func offerMusic() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            musicOfferClosed?()
            musicOfferClosed = { continuation.resume() }
            musicOffer = true
        }
    }

    func musicOfferDismissed() {
        let closed = musicOfferClosed
        musicOfferClosed = nil
        closed?()
    }
}

enum MusicOffer {
    /// The offer as Fish Pocket makes it: with the affiliate token when the build has one
    /// (`DSH_APPLE_MUSIC_AFFILIATE_TOKEN`), so a subscription started here is credited.
    static var options: MusicSubscriptionOffer.Options {
        var options = MusicSubscriptionOffer.Options()
        options.messageIdentifier = .playMusic
        if let token = Bundle.main.object(forInfoDictionaryKey: "DshAppleMusicAffiliateToken") as? String, !token.isEmpty {
            options.affiliateToken = token
            options.campaignToken = "miniapp"
        }
        return options
    }
}

/// `fishpocket.music.onChange`: the Music app's player changed (another song, paused, playing).
/// Only to an app that has the user's leave and while iOS lets Fish Pocket see the library.
@MainActor
final class MiniAppMusicWatcher {
    private let app: MiniApp
    private let changed: (String) -> Void
    private var observers: [NSObjectProtocol] = []

    init(app: MiniApp, changed: @escaping (String) -> Void) {
        self.app = app
        self.changed = changed
    }

    func start() {
        let player = MPMusicPlayerController.systemMusicPlayer
        player.beginGeneratingPlaybackNotifications()
        for name in [Notification.Name.MPMusicPlayerControllerNowPlayingItemDidChange, .MPMusicPlayerControllerPlaybackStateDidChange] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: player, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.fire() }
            })
        }
    }

    func stop() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        MPMusicPlayerController.systemMusicPlayer.endGeneratingPlaybackNotifications()
    }

    private func fire() {
        guard MiniAppGrants.shared.answer(app.id, .music) == .allowed, MPMediaLibrary.authorizationStatus() == .authorized else { return }
        let state: String
        switch MPMusicPlayerController.systemMusicPlayer.playbackState {
        case .playing: state = "playing"
        case .paused: state = "paused"
        case .interrupted: state = "interrupted"
        case .seekingForward, .seekingBackward: state = "seeking"
        default: state = "stopped"
        }
        changed(state)
    }
}
