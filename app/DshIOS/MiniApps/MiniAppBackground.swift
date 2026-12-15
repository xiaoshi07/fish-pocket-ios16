import Foundation
import JavaScriptCore
import Combine

/// Mini Apps' background scripts. A web view's scripts stop the moment Fish Pocket leaves the
/// screen, even while the app is kept running, so an app that has work to do with its page closed
/// (refresh a site every hour, check something and leave a note) names a script for it in app.json
/// (`"background": "background.js"`). The script runs here, in JavaScriptCore, as long as Fish
/// Pocket runs: on screen, kept alive off screen, and again after a relaunch. It has `fishpocket`
/// (the methods sdk.json marks `inBackground`), timers, `fetch` and `console`; no page, so nothing
/// that asks the user. Its page starts it (`fishpocket.background.start()`, after the user allows it
/// on the app's card); it runs until the page, the script itself or the user stops it.
///
/// Each running one keeps the app alive off screen and is listed on the 活动 tab
/// (BackgroundWork.swift, ActivityPage.swift). What it prints goes to `.background.log` in the
/// app's folder, where the agent that wrote it reads it.
@MainActor
final class MiniAppBackground: ObservableObject  {
    static let shared = MiniAppBackground()

    struct Entry: Codable, Equatable {
        /// When the user's app first started it.
        var since: Date
    }

    /// The apps whose script the user let run, by id: kept across launches.
    @Published private(set) var entries: [String: Entry]
    /// Those running now. One in `entries` but not here failed to load: listed with its error, it
    /// does not keep the app alive.
    @Published private(set) var active: Set<String> = []
    /// Each one's last error, as `background.status` and the 活动 tab say it.
    @Published private(set) var errors: [String: String] = [:]

    private var runners: [String: MiniAppBackgroundRunner] = [:]
    private static let file = EnginePaths.data.appending(path: "mini-app-background.json")
    private var resumed = false

    private init() {
        entries = (try? Data(contentsOf: Self.file)).flatMap { try? JSONDecoder().decode([String: Entry].self, from: $0) } ?? [:]
    }

    /// Something keeps running off screen: counted by the background keeper.
    var keepsAppAlive: Bool { !active.isEmpty }

    /// The apps listed, the longest running first; ones deleted meanwhile left out.
    var apps: [(app: MiniApp, entry: Entry)] {
        entries.compactMap { id, entry in MiniAppStore.shared.app(id).map { ($0, entry) } }
            .sorted { $0.entry.since != $1.entry.since ? $0.entry.since < $1.entry.since : $0.app.id < $1.app.id }
    }

    /// At launch: the scripts that ran before go on, unless their app, its script or the user's
    /// leave has gone meanwhile.
    func resume() {
        guard !resumed else { return }
        resumed = true
        for id in entries.keys.sorted() {
            guard let app = MiniAppStore.shared.app(id), Self.allowed(app) else {
                entries[id] = nil
                continue
            }
            launch(app)
        }
        save()
    }

    /// `fishpocket.background.start()`: from the user's app, after the card. Running already is fine.
    func start(_ app: MiniApp) throws {
        guard !app.imported else { throw MiniAppSDKError.restricted("background.start") }
        guard let name = app.background else {
            throw MiniAppSDKError("not-declared", "Name the background script in app.json: \"background\": \"background.js\".")
        }
        guard Self.source(of: app) != nil else {
            throw MiniAppSDKError("unavailable", "\(name) is not in the app's published copy yet; it is published when the agent's turn ends.")
        }
        if entries[app.id] == nil {
            entries[app.id] = Entry(since: .now)
            save()
        }
        if runners[app.id] == nil { launch(app) }
    }

    /// Stops it and forgets it: by the page, the script itself, the user (活动 tab, the app's
    /// permissions), or the app's deletion.
    func stop(_ appId: String) {
        runners.removeValue(forKey: appId)?.stop()
        active.remove(appId)
        errors[appId] = nil
        guard entries.removeValue(forKey: appId) != nil else { return }
        save()
    }

    /// `fishpocket.background.status()`.
    func status(_ appId: String) -> JSON {
        var status: [String: JSON] = ["running": .bool(active.contains(appId))]
        if let entry = entries[appId] { status["since"] = .number((entry.since.timeIntervalSince1970 * 1000).rounded()) }
        if let error = errors[appId] { status["error"] = .string(error) }
        return .object(status)
    }

    /// A new published copy of `app` (MiniAppPublisher): a changed script starts over on the new
    /// one, a failed one is tried again, and one no longer declared stops.
    func republished(_ appId: String) {
        guard entries[appId] != nil else { return }
        guard let app = MiniAppStore.shared.app(appId), Self.allowed(app) else {
            stop(appId)
            return
        }
        if let runner = runners[appId], runner.source == Self.source(of: app) { return }
        launch(app)
    }

    // MARK: Running

    private func launch(_ app: MiniApp) {
        runners.removeValue(forKey: app.id)?.stop()
        errors[app.id] = nil
        guard let source = Self.source(of: app) else {
            active.remove(app.id)
            errors[app.id] = String(localized: "找不到后台脚本 \(app.background ?? "")")
            return
        }
        let runner = MiniAppBackgroundRunner(app: app, source: source, bridge: MiniAppBridge(.background(app))) { [weak self] message, fatal in
            guard let self, self.runners[app.id]?.source == source else { return }
            self.errors[app.id] = message
            if fatal {
                self.runners.removeValue(forKey: app.id)?.stop()
                self.active.remove(app.id)
            }
        }
        runners[app.id] = runner
        active.insert(app.id)
        runner.start()
    }

    /// The script as published: what the user's copy of the app runs.
    private static func source(of app: MiniApp) -> String? {
        guard let name = app.background, let build = MiniAppPublisher.served(app.folder) else { return nil }
        return try? String(contentsOf: build.appending(path: name), encoding: .utf8)
    }

    /// The app still declares a script and asks for `background`, and the user still allows it.
    /// Never for an imported app: it runs restricted (`MiniApp.imported`), and a background script is
    /// not something a web page has.
    private static func allowed(_ app: MiniApp) -> Bool {
        !app.imported && app.background != nil && app.permissions[MiniAppPermission.background.rawValue] != nil
            && MiniAppGrants.shared.answer(app.id, .background) == .allowed
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(entries) else { return }
        try? FileManager.default.createDirectory(at: Self.file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: Self.file, options: .atomic)
    }
}

/// One app's script, in a JavaScriptCore context of its own on a queue of its own: everything
/// the script does happens there, one thing at a time, as on a page.
final class MiniAppBackgroundRunner: NSObject, @unchecked Sendable {
    let source: String
    private let app: MiniApp
    private let bridge: MiniAppBridge
    private let failed: @MainActor (String, Bool) -> Void
    private let queue: DispatchQueue
    private let log: MiniAppBackgroundLog
    // Only touched on `queue`.
    private var context: JSContext?
    private var timers: [Int: DispatchSourceTimer] = [:]
    private var stopped = false
    /// Its own, so that stopping the script cancels what it is fetching (MiniAppNetwork).
    private let session = MiniAppNetwork.session()

    /// The shortest wait of a repeating timer: a background script has no frames to keep up with.
    static let minimumInterval = 1000
    static let minimumTimeout = 10

    init(app: MiniApp, source: String, bridge: MiniAppBridge, failed: @escaping @MainActor (String, Bool) -> Void) {
        self.app = app
        self.source = source
        self.bridge = bridge
        self.failed = failed
        queue = DispatchQueue(label: "fishpocket.miniapp.background.\(app.id)", qos: .utility)
        log = MiniAppBackgroundLog(app.folder.appending(path: MiniAppBackgroundLog.fileName))
        super.init()
    }

    func start() {
        let boot = MiniAppSDK.boot(for: app, context: .background)
        queue.async { [self] in
            guard !stopped, let context = JSContext() else { return }
            context.name = "Mini App · \(app.name)"
            self.context = context
            context.exceptionHandler = { [weak self] _, exception in self?.report(exception, fatal: false) }
            context.setObject(native(in: context), forKeyedSubscript: "__fishpocketNative" as NSString)
            context.evaluateScript("var __fishpocketBoot = \(boot);")
            context.evaluateScript(Self.prelude, withSourceURL: URL(string: "fishpocket://background-prelude.js"))
            context.evaluateScript(MiniAppSDK.script, withSourceURL: URL(string: "fishpocket://miniapp-sdk.js"))
            context.evaluateScript("delete globalThis.webkit; delete globalThis.__fishpocketNative;")
            log.write("info", "started")
            // Errors while the script loads stop it: it would run half set up.
            context.exceptionHandler = { [weak self] _, exception in self?.report(exception, fatal: true) }
            context.evaluateScript(source, withSourceURL: URL(string: "fishapp://\(app.id)/\(app.background ?? "background.js")"))
            context.exceptionHandler = { [weak self] _, exception in self?.report(exception, fatal: false) }
        }
    }

    func stop() {
        queue.async { [self] in
            guard !stopped else { return }
            stopped = true
            timers.values.forEach { $0.cancel() }
            timers = [:]
            context = nil
            session.invalidateAndCancel()
            log.write("info", "stopped")
        }
    }

    // MARK: What the prelude calls

    private func native(in context: JSContext) -> JSValue {
        let native = JSValue(newObjectIn: context)!
        let post: @convention(block) (String, String, Int) -> Void = { [weak self] method, args, id in self?.post(method, args, id) }
        let timer: @convention(block) (Int, Double, Bool) -> Void = { [weak self] id, ms, repeats in self?.addTimer(id, ms, repeats) }
        let clear: @convention(block) (Int) -> Void = { [weak self] id in self?.timers.removeValue(forKey: id)?.cancel() }
        let print: @convention(block) (String, String) -> Void = { [weak self] level, text in self?.log.write(level, text) }
        let fetch: @convention(block) (Int, String, String, String, JSValue) -> Void = { [weak self] id, url, method, headers, body in
            self?.fetch(id, url, method, headers, body.isString ? body.toString() : nil)
        }
        native.setObject(post, forKeyedSubscript: "post" as NSString)
        native.setObject(timer, forKeyedSubscript: "timer" as NSString)
        native.setObject(clear, forKeyedSubscript: "clear" as NSString)
        native.setObject(print, forKeyedSubscript: "log" as NSString)
        native.setObject(fetch, forKeyedSubscript: "fetch" as NSString)
        native.setObject(Bundle.main.preferredLocalizations.first ?? "en", forKeyedSubscript: "language" as NSString)
        return native
    }

    /// A `fishpocket` call: answered by the same bridge a page uses, as the app's background.
    private func post(_ method: String, _ args: String, _ id: Int) {
        let bridge = bridge, appId = app.id
        let parsed = (try? JSON.parse(Data(args.utf8))) ?? .null
        Task { @MainActor in
            let reply = await bridge.answer(method, parsed, appId: appId)
            self.queue.async { self.call("__fishpocketReply", id, reply) }
        }
    }

    private func addTimer(_ id: Int, _ ms: Double, _ repeats: Bool) {
        guard !stopped else { return }
        let wait = max(Int(ms.isFinite ? ms : 0), repeats ? Self.minimumInterval : Self.minimumTimeout)
        let timer = DispatchSource.makeTimerSource(queue: queue)
        // Some leeway lets the system wake the phone for several things at once.
        timer.schedule(deadline: .now() + .milliseconds(wait), repeating: repeats ? .milliseconds(wait) : .never,
                       leeway: .milliseconds(max(10, wait / 10)))
        timer.setEventHandler { [weak self] in
            guard let self, !self.stopped else { return }
            if !repeats { self.timers.removeValue(forKey: id)?.cancel() }
            self.call("__fishpocketFire", id)
        }
        timers.removeValue(forKey: id)?.cancel()
        timers[id] = timer
        timer.resume()
    }

    /// The script's `fetch`: sent by MiniAppNetwork, as `fishpocket.net.fetch` from a page, with
    /// text going out and coming back.
    private func fetch(_ id: Int, _ address: String, _ method: String, _ headers: String, _ body: String?) {
        let fields = (try? JSONSerialization.jsonObject(with: Data(headers.utf8))) as? [String: String] ?? [:]
        let session = session
        Task {
            let result: [String: Any]
            do {
                let reply = try await MiniAppNetwork.send(address, method: method, headers: fields, body: body.map { Data($0.utf8) }, in: session)
                result = ["status": reply.status, "statusText": reply.statusText, "url": reply.url, "redirected": reply.redirected,
                          "headers": reply.headers, "body": String(decoding: reply.body, as: UTF8.self)]
            } catch let error as MiniAppSDKError {
                result = ["error": error.message]
            } catch {
                result = ["error": error.localizedDescription]
            }
            self.queue.async { self.call("__fishpocketFetched", id, Self.text(result)) }
        }
    }

    private func call(_ function: String, _ arguments: Any...) {
        guard !stopped, let context else { return }
        context.objectForKeyedSubscript(function)?.call(withArguments: arguments)
    }

    private func report(_ exception: JSValue?, fatal: Bool) {
        guard let exception, !stopped else { return }
        var message = exception.toString() ?? "error"
        if let line = exception.objectForKeyedSubscript("line"), line.isNumber { message += " (line \(line.toInt32()))" }
        let stack = exception.objectForKeyedSubscript("stack").flatMap { $0.isString ? $0.toString() : nil }
        log.write("error", stack.map { "\(message)\n\($0)" } ?? message)
        let failed = failed
        Task { @MainActor in failed(message, fatal) }
    }

    private static func text(_ object: [String: Any]) -> String {
        String(decoding: (try? JSONSerialization.data(withJSONObject: object)) ?? Data("{}".utf8), as: UTF8.self)
    }

    /// `window`, timers, `console`, `fetch` and the SDK's message handler (SDK/miniapp-background.js).
    private static let prelude: String = {
        guard let url = Bundle.main.url(forResource: "miniapp-background", withExtension: "js"),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            assertionFailure("miniapp-background.js is missing from the bundle")
            return ""
        }
        return text
    }()
}

/// The script's `console` and its errors, in `.background.log` in the app's folder: hidden, so
/// publishing leaves it out, and the agent reads it to see how its script does. Kept short.
final class MiniAppBackgroundLog: @unchecked Sendable {
    static let fileName = ".background.log"
    private static let maxBytes = 200 << 10
    private let file: URL
    private let lock = NSLock()

    init(_ file: URL) {
        self.file = file
    }

    func write(_ level: String, _ text: String) {
        let line = "\(Date.now.ISO8601Format()) [\(level)] \(text.prefix(4000))\n"
        lock.lock()
        defer { lock.unlock() }
        guard let handle = try? FileHandle(forWritingTo: file) else {
            try? Data(line.utf8).write(to: file)
            return
        }
        defer { try? handle.close() }
        let end = (try? handle.seekToEnd()) ?? 0
        if end > Self.maxBytes, let data = try? Data(contentsOf: file) {
            // The newer half, from a line's start.
            var tail = data.suffix(Self.maxBytes / 2)
            if let newline = tail.firstIndex(of: 0x0A) { tail = tail[(newline + 1)...] }
            try? handle.truncate(atOffset: 0)
            try? handle.write(contentsOf: tail)
        }
        try? handle.write(contentsOf: Data(line.utf8))
    }
}
