import Foundation

/// What usage statistics (`Telemetry`) keep on the device and send. They go to the Fish Pocket
/// service's statistics, a self-hosted Umami (https://umami.is) at `<service>/stats/`, in the shape
/// of its `POST /api/batch`. Plain Foundation, so `scripts/test-swift-units.sh` checks it.
///
/// Umami is made for web pages and tells visitors apart by IP address, user agent and `id`. Here
/// the IP and the user agent are the same for every install and `id` is the install's random id,
/// so an install is one visitor on any network and across updates (retention counts installs), and
/// no address goes with the statistics. A page coming on screen (`view`) is a page view at
/// `/<page>`, which is what Umami counts visitors and visits by; anything else is an event of that
/// name, its properties the event's data. The app's bundle ID is the hostname and its version the
/// tag (`1.2.5 (140)`), which the dashboard filters by.
enum TelemetryUpload {
    /// What the upload says of the app and the device.
    struct Client: Equatable {
        /// The app's bundle ID.
        var bundle: String
        /// `iOS 18.2`.
        var os: String
        /// The model's identifier, `iPhone17,1`.
        var model: String
        /// The language the app shows, `zh-Hans`.
        var locale: String
    }

    /// The same for every install (see above).
    static let ip = "127.0.0.1"
    static let userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148"

    /// The most events in one upload (Umami takes 500).
    static let batchLimit = 100

    /// Whether `name` is counted rather than sent one by one: what the agent does, many times a
    /// turn (its tool calls and commands, how its turns end), goes as one event per name and upload,
    /// with `count`. What the user does is an event of its own, at the time it happened.
    static func counted(_ name: String) -> Bool {
        ["tool.", "cmd.", "turn."].contains { name.hasPrefix($0) }
    }

    /// One event as it waits on the device: its name, when (milliseconds since 1970), its
    /// properties, and the version of the app it happened in.
    static func event(_ name: String, _ props: [String: JSON] = [:], at: Date, tag: String) -> JSON {
        var event: [String: JSON] = [
            "name": .string(name),
            "at": .number((at.timeIntervalSince1970 * 1000).rounded()),
            "tag": .string(tag),
        ]
        if !props.isEmpty { event["props"] = .object(props) }
        return .object(event)
    }

    /// `event` as an item of Umami's batch, for `website`; nil for one out of shape.
    static func item(_ event: JSON, website: String, installId: String, client: Client) -> JSON? {
        guard let name = event["name"].string, let at = event["at"].double, at > 0 else { return nil }
        var payload: [String: JSON] = [
            "website": .string(website),
            "hostname": .string(client.bundle),
            "id": .string(installId),
            "timestamp": .number((at / 1000).rounded(.down)),
            "ip": .string(ip),
            "userAgent": .string(userAgent),
            "browser": .string("app"),
            "os": .string("iOS"),
            "device": .string(device(client.model)),
        ]
        if !client.locale.isEmpty { payload["language"] = .string(client.locale) }
        if let tag = event["tag"].string, !tag.isEmpty { payload["tag"] = .string(tag) }
        var data = event["props"].object
        if name == "view" {
            guard let screen = data["screen"]?.string else { return nil }
            payload["url"] = .string("/\(screen)")
            payload["title"] = .string(screen)
        } else {
            payload["name"] = .string(name)
            // Umami keeps a visitor's system and device as first seen: the daily setup carries them.
            if name == "config" {
                if data["os"] == nil { data["os"] = .string(client.os) }
                if data["device_model"] == nil { data["device_model"] = .string(client.model) }
            }
            if !data.isEmpty { payload["data"] = .object(data) }
        }
        return .object(["type": .string("event"), "payload": .object(payload)])
    }

    /// The kind of device, as Umami's reports group them.
    static func device(_ model: String) -> String {
        if model.hasPrefix("iPad") { return "tablet" }
        if model.hasPrefix("iPhone") || model.hasPrefix("iPod") { return "mobile" }
        return "desktop"
    }

    /// The version and build, as the tag.
    static func tag(version: String, build: String) -> String {
        build.isEmpty ? version : "\(version) (\(build))"
    }
}
