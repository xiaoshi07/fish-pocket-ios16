import Foundation
import VisionKit
import WebKit

/// The Mini App SDK: what `window.fishpocket` (SDK/miniapp-sdk.js) offers, and the version it is at.
/// The list is engine/skills/mini-apps/sdk.json, read from the bundle: the agent's skill, its checker
/// and the tests read the same file. Within a major version methods are only added: an app the user
/// made keeps working with every later version of Fish Pocket.
enum MiniAppSDK {
    struct Version: Comparable, CustomStringConvertible {
        let major: Int
        let minor: Int

        init?(_ text: String) {
            let parts = text.trimmingCharacters(in: .whitespaces).split(separator: ".", omittingEmptySubsequences: false)
            guard (1...2).contains(parts.count), let major = Int(parts[0]), major >= 0 else { return nil }
            let minor = parts.count == 2 ? Int(parts[1]) : 0
            guard let minor, minor >= 0 else { return nil }
            self.major = major
            self.minor = minor
        }

        static func < (lhs: Version, rhs: Version) -> Bool { (lhs.major, lhs.minor) < (rhs.major, rhs.minor) }
        var description: String { "\(major).\(minor)" }
    }

    /// `network`: requests sent through Fish Pocket (MiniAppNetwork.swift). Like storage it needs no
    /// permission and works in the agent's browser too, so the agent can try the app as it builds it.
    enum Kind: String { case data, agent, native, background, network }

    struct Method {
        let name: String
        let since: Version
        let kind: Kind
        /// What the app must declare in `app.json` (`permissions`) to call it; nil when nothing.
        let permission: String?
        /// It also works in the app's background script (MiniAppBackground.swift).
        let inBackground: Bool
        /// It also works in an app imported from a file (`MiniApp.imported`): only what a web page
        /// has anyway, its own storage and the like.
        let inImported: Bool
    }

    struct Catalog {
        let version: Version
        let methods: [String: Method]
        let permissions: [String]
    }

    static let catalog: Catalog = {
        let url = EnginePaths.real("/opt/dsh/nodejs-project/skills/mini-apps/sdk.json")
        guard let data = try? Data(contentsOf: url), let json = try? JSON.parse(data),
              let version = json["version"].string.flatMap(Version.init) else {
            assertionFailure("sdk.json is missing from the bundle")
            return Catalog(version: Version("1.0")!, methods: [:], permissions: [])
        }
        var methods: [String: Method] = [:]
        for (name, entry) in json["methods"].object {
            methods[name] = Method(name: name, since: entry["since"].string.flatMap(Version.init) ?? version,
                                   kind: entry["kind"].string.flatMap(Kind.init) ?? .data, permission: entry["permission"].string,
                                   inBackground: entry["inBackground"].bool ?? false,
                                   inImported: entry["inImported"].bool ?? false)
        }
        return Catalog(version: version, methods: methods, permissions: json["permissions"].array.compactMap(\.string))
    }()

    static var version: Version { catalog.version }

    /// Whether this Fish Pocket runs an app that says it needs `required` (`app.json` `sdk`). A
    /// version it cannot read is left to the checker, not held against the user.
    static func supports(_ required: String?) -> Bool {
        guard let required, let wanted = Version(required) else { return true }
        return wanted.major == version.major && wanted <= version
    }

    /// Whether this device has a scanner (`camera.scanCode`): read once on the main thread, where
    /// VisionKit answers, for the server's queue to use. Only what the device can do: whether the
    /// camera may be used is asked at the call, so a no given later is a `denied`, not a missing method.
    nonisolated(unsafe) private(set) static var scannerAvailable = false

    @MainActor static func prepare() {
        scannerAvailable = DataScannerViewController.isSupported
    }

    /// Where the SDK runs: the page the user opened, the agent's browser, or the app's background
    /// script.
    enum Place { case page, preview, background }

    /// What the page learns before its own scripts run: the version, and which methods it can call
    /// here (`fishpocket.canUse`). The agent's browser has data only: the agent and the phone's
    /// capabilities are the user's to use, from the app they opened. A background script has what
    /// sdk.json marks `inBackground`, an imported app what it marks `inImported`.
    static func boot(for app: MiniApp?, context place: Place) -> String {
        let declared = Set(app?.permissions.keys.map { $0 } ?? [])
        var methods: [String: JSON] = [:]
        for method in catalog.methods.values {
            var available: Bool
            switch method.kind {
            case .data, .network: available = true
            case .agent, .background: available = place != .preview
            case .native:
                if place == .preview { available = false }
                else if let permission = method.permission { available = declared.contains(permission) }
                else if method.name == "camera.scanCode" { available = scannerAvailable }
                else { available = true }
            }
            if let permission = method.permission, !declared.contains(permission) { available = false }
            if place == .background, !method.inBackground { available = false }
            if app?.imported == true, place != .preview, !method.inImported { available = false }
            methods[method.name] = ["available": .bool(available)]
        }
        let boot: JSON = [
            "version": .string(version.description),
            "methods": .object(methods),
            "geolocation": .bool(place == .page),
        ]
        return String(decoding: (try? JSONEncoder().encode(boot)) ?? Data("{}".utf8), as: UTF8.self)
    }

    /// The script, read once from the bundle.
    static let script: String = {
        guard let url = Bundle.main.url(forResource: "miniapp-sdk", withExtension: "js"),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            assertionFailure("miniapp-sdk.js is missing from the bundle")
            return ""
        }
        return text
    }()
}

/// How a call fails, as the page sees it: `FishPocketError` with a stable `code`.
struct MiniAppSDKError: Error {
    let code: String
    let message: String

    init(_ code: String, _ message: String) {
        self.code = code
        self.message = message
    }

    /// A call an imported app may not make (`MiniApp.imported`).
    static func restricted(_ method: String) -> MiniAppSDKError {
        MiniAppSDKError("restricted", "This Mini App was imported from a file and runs restricted: fishpocket.\(method) works once the user has their own Agent make it theirs.")
    }
}

/// The page's way to the app: `window.webkit.messageHandlers.fishpocket`, which answers. It takes
/// calls only from the page's main frame at the app's own `fishapp://<id>`: a frame inside the page
/// (an ad, an embedded site) is someone else, and that is also how the caller is known.
final class MiniAppBridge: NSObject, WKScriptMessageHandlerWithReply {
    static let name = "fishpocket"

    /// The app the user opened, the agent's browser (any app, on a copy of its data), or the app's
    /// background script (MiniAppBackground.swift).
    enum Context {
        case user(MiniApp)
        case preview
        case background(MiniApp)
    }

    let context: Context
    weak var page: MiniAppPage?
    weak var webView: WKWebView?
    /// The open page's data folder, followed for changes made elsewhere (the user's app only).
    @MainActor private var watcher: MiniAppDataWatcher?
    /// The Music app's player, for an app that declares `music` (`music.onChange`).
    @MainActor private var musicWatcher: MiniAppMusicWatcher?

    init(_ context: Context) {
        self.context = context
    }

    @MainActor func startWatching() {
        guard case .user(let app) = context, watcher == nil else { return }
        watcher = MiniAppDataWatcher(MiniAppData.of(app.id), changed: { [weak self] key, json in
            self?.emit("storage.change", "{\"key\":\(MiniAppServer.jsString(key)),\"value\":\(json ?? "null")}")
        }, invalid: { [weak self] key in
            self?.page?.report(String(localized: "数据文件 .data/\(key).json 不是有效的 JSON，页面仍用原来的数据。"))
        })
        watcher?.start()
        if !app.imported, app.permissions[MiniAppPermission.music.rawValue] != nil {
            musicWatcher = MiniAppMusicWatcher(app: app) { [weak self] state in
                self?.emit("music.change", "{\"state\":\(MiniAppServer.jsString(state))}")
            }
            musicWatcher?.start()
        }
    }

    @MainActor func stopWatching() {
        watcher?.stop()
        watcher = nil
        musicWatcher?.stop()
        musicWatcher = nil
    }

    /// An event to the page's listeners (`fishpocket.storage.onChange`, an agent's progress).
    @MainActor func emit(_ event: String, _ json: String) {
        guard let webView, webView.url?.scheme == MiniAppServer.scheme else { return }
        webView.evaluateJavaScript("window.__fishpocketEmit&&window.__fishpocketEmit(\(MiniAppServer.jsString(event)),\(json))", completionHandler: nil)
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage, replyHandler: @escaping @MainActor @Sendable (Any?, String?) -> Void) {
        MainActor.assumeIsolated {
            let origin = message.frameInfo.securityOrigin
            guard message.frameInfo.isMainFrame, origin.protocol == MiniAppServer.scheme, MiniApp.validId(origin.host) else {
                replyHandler(nil, "refused")
                return
            }
            let appId = origin.host
            if case .user(let app) = context, app.id != appId {
                replyHandler(nil, "refused")
                return
            }
            guard let body = message.body as? [String: Any], let method = body["method"] as? String else {
                replyHandler(Self.encode(error: MiniAppSDKError("invalid-argument", "Malformed call.")), nil)
                return
            }
            let args = (body["args"] as? String).flatMap { try? JSON.parse(Data($0.utf8)) } ?? .null
            Task { @MainActor in replyHandler(await self.answer(method, args, appId: appId), nil) }
        }
    }

    /// One call, answered as the JSON text the SDK reads: `{value}` or `{error: {code, message}}`.
    @MainActor func answer(_ method: String, _ args: JSON, appId: String) async -> String {
        do {
            switch try await handle(method, args, appId: appId) {
            case .value(let value): return Self.encode(value: value)
            case .raw(let json): return Self.encode(raw: json)
            }
        } catch let error as MiniAppSDKError {
            return Self.encode(error: error)
        } catch {
            return Self.encode(error: MiniAppSDKError("failed", error.localizedDescription))
        }
    }

    private static func encode(value: JSON) -> String {
        let data = (try? JSONEncoder().encode(["value": value])) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
    }

    /// A value that is already JSON text (what storage keeps), passed through untouched.
    private static func encode(raw: String) -> String { "{\"value\":\(raw)}" }

    private static func encode(error: MiniAppSDKError) -> String {
        let data = (try? JSONEncoder().encode(["error": ["code": JSON.string(error.code), "message": JSON.string(error.message)]])) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
    }

    /// An answer: a value, or JSON text passed through as it is (a stored value, byte for byte).
    private enum Reply {
        case value(JSON)
        case raw(String)
    }

    @MainActor private func handle(_ method: String, _ args: JSON, appId: String) async throws -> Reply {
        guard let entry = MiniAppSDK.catalog.methods[method] else {
            throw MiniAppSDKError("unsupported", "fishpocket.\(method) is not in this version of Fish Pocket (SDK \(MiniAppSDK.version)).")
        }
        if case .background = context, !entry.inBackground {
            throw MiniAppSDKError("unavailable", "fishpocket.\(method) does not work in a background script: it needs the page.")
        }
        // Someone else's code: what a web page has, and no more, until the user's Agent makes it theirs.
        // `navigator.geolocation` is a page's in Safari too (the SDK marks its call `web`); called
        // straight with the mark, it gets no more than that, through the same card.
        let web = method == "location.getCurrent" && args["web"].bool == true
        if case .user(let app) = context, app.imported, !entry.inImported, !web {
            page?.noteRestricted()
            throw MiniAppSDKError.restricted(method)
        }
        switch entry.kind {
        case .data:
            return try storage(method, args, appId: appId)
        case .network:
            return .value(try await MiniAppNetwork.fetch(args))
        case .agent, .native, .background:
            let app: MiniApp
            switch context {
            case .user(let opened), .background(let opened): app = opened
            case .preview:
                throw MiniAppSDKError("unavailable", "fishpocket.\(method) works only when the user opens the app, not in the agent's browser.")
            }
            if let permission = entry.permission, app.permissions[permission] == nil {
                throw MiniAppSDKError("not-declared", "Declare \"\(permission)\" under \"permissions\" in app.json to use fishpocket.\(method).")
            }
            switch entry.kind {
            case .agent: return .value(try await agent(method, args, app: app))
            case .background: return .value(try await background(method, app: app))
            default: return .value(try await MiniAppNative.call(method, args, app: app, page: page))
            }
        }
    }

    // MARK: storage

    @MainActor private func storage(_ method: String, _ args: JSON, appId: String) throws -> Reply {
        let data: MiniAppData
        switch context {
        case .user, .background: data = MiniAppData.of(appId)
        case .preview: data = MiniAppData.preview(appId)
        }
        if method == "storage.keys" { return .value(.array(data.keys().map(JSON.string))) }
        guard let key = args["key"].string, MiniAppData.validKey(key) else {
            throw MiniAppSDKError("invalid-argument", "A key is 1–128 letters, digits, '_', '-' or '.', and does not start with '.' or '-'.")
        }
        switch method {
        case "storage.get":
            guard let json = try data.read(key) else { return .value(.null) }
            return .raw(json)
        case "storage.set":
            // The page's own JSON text, stored as it wrote it.
            guard let json = args["json"].string else { throw MiniAppSDKError("invalid-argument", "storage.set needs a value.") }
            try data.write(key, json: json)
            watcher?.noteOwnWrite(key)
            return .value(.null)
        case "storage.remove":
            try data.remove(key)
            watcher?.noteOwnWrite(key)
            return .value(.null)
        default:
            throw MiniAppSDKError("unsupported", "fishpocket.\(method) is not in this version of Fish Pocket.")
        }
    }

    // MARK: background

    /// `start` from the page, after the user allows it on the card; `stop` and `status` from the
    /// page or the script itself.
    @MainActor private func background(_ method: String, app: MiniApp) async throws -> JSON {
        let background = MiniAppBackground.shared
        switch method {
        case "background.start":
            try await MiniAppNative.authorize(.background, app: app, page: page)
            try background.start(app)
        case "background.stop":
            background.stop(app.id)
        case "background.status":
            break
        default:
            throw MiniAppSDKError("unsupported", "fishpocket.\(method) is not in this version of Fish Pocket.")
        }
        return background.status(app.id)
    }

    // MARK: agent

    /// `onProgress` for `agent.run` and `agent.reply`: the answer so far, as `agent.progress` events
    /// tagged with the page's request.
    @MainActor private func progress(_ args: JSON) -> ((String, String) -> Void)? {
        guard args["progress"].bool == true else { return nil }
        let request = args["request"].string ?? ""
        return { [weak self] session, text in
            let payload: JSON = ["request": .string(request), "session": .string(session), "text": .string(text)]
            let json = String(decoding: (try? JSONEncoder().encode(payload)) ?? Data("{}".utf8), as: UTF8.self)
            self?.emit("agent.progress", json)
        }
    }

    @MainActor private func agent(_ method: String, _ args: JSON, app: MiniApp) async throws -> JSON {
        let agent = MiniAppAgent.shared
        switch method {
        case "agent.run", "agent.start":
            guard let prompt = args["prompt"].string?.trimmingCharacters(in: .whitespacesAndNewlines), !prompt.isEmpty else {
                throw MiniAppSDKError("invalid-argument", "A prompt must be a non-empty string.")
            }
            let session = args["session"].string
            let sent = args["images"].array
            guard sent.count <= 4 else { throw MiniAppSDKError("invalid-argument", "At most 4 images.") }
            let images = try await Task.detached(priority: .userInitiated) {
                try sent.enumerated().map { index, image in
                    guard let data = image["data"].string else { throw MiniAppSDKError("invalid-argument", "Image \(index + 1) has no data.") }
                    return try MiniAppAgent.imageBlock(base64: data, index: index)
                }
            }.value
            let choice = MiniAppAgent.ModelPick(model: args["model"].string, effort: args["effort"].string)
            if method == "agent.start" {
                return ["session": .string(try await agent.start(prompt, from: app, session: session, images: images, choice: choice))]
            }
            let result = try await agent.run(prompt, from: app, session: session, images: images, choice: choice, progress: progress(args))
            return ["session": .string(result.session), "reply": .string(result.reply)]
        case "agent.reply":
            guard let session = args["session"].string, !session.isEmpty else { throw MiniAppSDKError("invalid-argument", "reply needs a session id.") }
            let result = try await agent.reply(in: session, of: app, progress: progress(args))
            return ["session": .string(result.session), "reply": .string(result.reply)]
        case "agent.sessions":
            return try await agent.sessionList(of: app.id)
        case "agent.models":
            return try await agent.models()
        case "agent.open":
            guard let session = args["session"].string else { throw MiniAppSDKError("invalid-argument", "open needs a session id.") }
            try agent.open(session, of: app.id)
            return .null
        default:
            throw MiniAppSDKError("unsupported", "fishpocket.\(method) is not in this version of Fish Pocket.")
        }
    }
}
