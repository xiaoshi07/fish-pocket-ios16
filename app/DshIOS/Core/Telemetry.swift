import Foundation
import SwiftUI
import UIKit

/// Usage statistics: which features are used and how often, never what anyone wrote. A message
/// counts as "a Bot chat message, typed", a tool call as its tool's name, a Mini App as "opened":
/// no text, file names, Bot names or settings values.
///
/// Off until the user turns it on: the box by the sign-in buttons (`StatsConsent`) or 设置 → 使用统计,
/// the same switch. They go to the service's statistics (`TelemetryUpload`, at
/// `<FishPocketStatsURL>/api/batch`) under this app's website there (`FishPocketStatsWebsite`), both
/// in Info.plist; builds without either (forks, local builds) never send anything.
///
/// What the user does is an event of its own, at the time it happened (`record`, and `view` for a
/// page coming on screen); what the agent does is counted (`count`) and goes as one event per name
/// with `count`. With them go the app's launches and, once a day, a few numbers about how it is set
/// up (`config`). Each event names this install by a random id made on its first launch
/// (`installId`, kept in UserDefaults: a new install is a new id); nothing in them names the account.
/// While signed in, the app tells the service once a day which account this install belongs to
/// (`linkToday`), so the statistics can be looked up by account there.
/// While the app is on screen they go out every `sendEvery`, or sooner once `sendAt` are waiting,
/// and when it leaves the screen. What could not be sent waits on disk for the next try; turning
/// the statistics off drops it.
final class Telemetry: @unchecked Sendable {
    static let shared = Telemetry()

    /// The user's choice; absent: off.
    static let enabledKey = "dsh.telemetry.enabled"
    private static let installKey = "dsh.telemetry.installId"
    private static let configDayKey = "dsh.telemetry.configDay"
    /// The account and day the service last learned this install belongs to: `<uid> <day>`.
    private static let linkedKey = "dsh.telemetry.linked"

    /// The most events kept for later (the oldest go first), how many send at once, and how often.
    private static let keptLimit = 1000
    private static let sendAt = 30
    private static let sendEvery: Duration = .seconds(45)

    /// Where the statistics go, and this app's website there: nil in builds without them.
    static let endpoint: URL? = {
        guard let raw = Bundle.main.object(forInfoDictionaryKey: "FishPocketStatsURL") as? String,
              let url = URL(string: raw.trimmingCharacters(in: .whitespaces)), url.scheme == "https" else { return nil }
        return url.appending(path: "api/batch")
    }()
    static let website: String? = {
        guard let raw = Bundle.main.object(forInfoDictionaryKey: "FishPocketStatsWebsite") as? String,
              let id = UUID(uuidString: raw.trimmingCharacters(in: .whitespaces)) else { return nil }
        return id.uuidString.lowercased()
    }()

    /// A counter since the last upload: how many uses, and when the first was.
    private struct Counter {
        var count: Int
        let first: Date
    }

    private let lock = NSLock()
    private var counters: [String: Counter] = [:]
    private var queue: [JSON]
    private var sending = false
    private var sendSoon = false
    /// Sends every `sendEvery` while the app is on screen.
    @MainActor private var ticker: Task<Void, Never>?

    /// A few numbers about how the app is set up, read once a day (`AppModel` sets it).
    @MainActor var describe: (() -> [String: JSON])?

    /// The signed-in Fish Pocket account, and how to tell the service that this install's statistics
    /// are its (`POST /v1/telemetry/install`; true once it took it). `AppModel` sets it; nil signed out.
    struct Account {
        let uid: String
        let link: (String) async -> Bool
    }
    @MainActor var account: (() -> Account?)?
    /// What the agent did in every session since the last look, counted by the engine
    /// (engine/plugins/ios-telemetry): handed over and cleared when on, dropped and no longer
    /// counted when off; nil when the engine could not be asked. `AppModel` sets it.
    @MainActor var engineCounts: ((_ on: Bool) async -> [String: Int]?)?
    @MainActor private var lastLinkTry = Date.distantPast

    private init() {
        queue = Self.readQueue()
    }

    // MARK: - Choice

    /// Whether this build can send statistics at all (the setting shows only then).
    static var available: Bool { endpoint != nil && website != nil }

    /// Whether this install sends statistics now: only once the user turned them on.
    static var enabled: Bool {
        available && UserDefaults.standard.bool(forKey: enabledKey)
    }

    static func setEnabled(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: enabledKey)
        if !on { shared.discard() }
        // The engine counts what the agent does only while they are on.
        Task { @MainActor in _ = await shared.engineCounts?(on) }
    }

    // MARK: - Recording

    /// Something the user did (`send.bot.typed`, `call.bot`), as an event of its own at this moment,
    /// with short string, number or boolean properties. The name: lowercase words, digits, `_` and
    /// `-`, joined by dots (`TelemetryNames.counter`). Cheap and safe from any thread.
    static func record(_ name: String, _ props: [String: JSON] = [:]) {
        guard let name = TelemetryNames.counter(name) else { return }
        // What the agent does is counted, whichever way it comes.
        if TelemetryUpload.counted(name), props.isEmpty { return count(name) }
        shared.add(TelemetryUpload.event(name, props, at: Date(), tag: tag))
    }

    /// One more of something the agent does many times a turn (`tool.browser`, `turn.completed`):
    /// counted, and sent as one event per name with `count`, at the first since the last upload.
    static func count(_ name: String, by amount: Int = 1) {
        guard let key = TelemetryNames.counter(name) else { return }
        shared.lock.withLock { shared.counters[key, default: Counter(count: 0, first: Date())].count += amount }
    }

    /// A page of the app came on screen (`bots`, `sessions`): lowercase, as `TelemetryNames.screen` takes.
    /// One gone again within a second was never really seen (the first tab of a launch, before the
    /// last place comes back): the page after it takes its place.
    static func view(_ screen: String) {
        guard let screen = TelemetryNames.screen(screen) else { return }
        let now = Date()
        let event = TelemetryUpload.event("view", ["screen": .string(screen)], at: now, tag: tag)
        shared.add(event) { queue in
            if let last = queue.last, last["name"].string == "view",
               let at = last["at"].double, now.timeIntervalSince1970 * 1000 - at < 1000 {
                queue.removeLast()
            }
        }
    }

    /// Queues an event, dropping the oldest beyond `keptLimit`; once `sendAt` are waiting, sends them.
    private func add(_ event: JSON, before: ((inout [JSON]) -> Void)? = nil) {
        let send: Bool = lock.withLock {
            before?(&queue)
            append(event)
            guard queue.count >= Self.sendAt, !sendSoon else { return false }
            sendSoon = true
            return true
        }
        if send { Task { @MainActor in await self.flush() } }
    }

    // MARK: - Life cycle

    /// The app started.
    @MainActor
    func launched() {
        Self.record("app.launch")
    }

    /// On screen, statistics go out every `sendEvery`; leaving it sends what waits.
    @MainActor
    func scene(_ phase: ScenePhase) {
        switch phase {
        case .active:
            guard ticker == nil else { return }
            ticker = Task { @MainActor [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: Self.sendEvery)
                    guard !Task.isCancelled else { return }
                    await self?.flush()
                }
            }
        case .background:
            ticker?.cancel()
            ticker = nil
            let task = UIApplication.shared.beginBackgroundTask(withName: "telemetry")
            Task {
                await flush()
                if task != .invalid { UIApplication.shared.endBackgroundTask(task) }
            }
        default:
            break
        }
    }

    // MARK: - Sending

    /// Turns the counters into events and sends what waits, `TelemetryUpload.batchLimit` at a time,
    /// until it is all sent or the statistics cannot be reached.
    @MainActor
    func flush() async {
        guard Self.enabled, let endpoint = Self.endpoint, let website = Self.website else {
            discard()
            return
        }
        // The mainland edition sends nothing before the user agrees to its privacy policy.
        guard !PrivacyConsent.shared.needed else { return }
        await linkToday()
        if let counts = await engineCounts?(true) {
            for (name, amount) in counts where amount > 0 { Self.count(name, by: amount) }
        }
        let config = configToday()
        lock.withLock {
            if let config { append(TelemetryUpload.event("config", config, at: Date(), tag: Self.tag)) }
            appendCounters()
            sendSoon = false
        }
        let installId = Self.installId, client = Self.client
        // A long backlog (after days offline) goes over a few rounds of this.
        for _ in 0 ..< 10 {
            let batch: [JSON]? = lock.withLock {
                guard !sending, !queue.isEmpty else { return nil }
                sending = true
                return Array(queue.prefix(TelemetryUpload.batchLimit))
            }
            guard let batch else { break }
            let items = batch.compactMap { TelemetryUpload.item($0, website: website, installId: installId, client: client) }
            let sent = items.isEmpty ? true : await Self.post(items, to: endpoint)
            lock.withLock {
                // Sent or refused, the batch is done with; unreachable, it waits for the next try.
                if sent { queue.removeFirst(min(batch.count, queue.count)) }
                sending = false
                saveQueue()
            }
            if !sent { break }
        }
    }

    /// Sends one batch. False when it should be tried again: offline, the statistics down or busy
    /// (5xx, 429); anything else, accepted or refused (a malformed batch), is done with.
    private static func post(_ items: [JSON], to endpoint: URL) async -> Bool {
        var request = URLRequest(url: endpoint, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        guard let body = try? JSONEncoder().encode(JSON.array(items)) else { return true }
        request.httpBody = body
        guard let (_, response) = try? await URLSession.shared.data(for: request),
              let status = (response as? HTTPURLResponse)?.statusCode else { return false }
        return status != 429 && status < 500
    }

    /// The engine (re)connected: it learns whether to count what the agent does, and what it
    /// counted while the app was away comes over.
    @MainActor
    func engineConnected() async {
        guard let counts = await engineCounts?(Self.enabled), Self.enabled else { return }
        for (name, amount) in counts where amount > 0 { Self.count(name, by: amount) }
    }

    /// Off: what was counted and kept goes, unsent.
    private func discard() {
        lock.withLock {
            counters = [:]
            queue = []
            sendSoon = false
            saveQueue()
        }
    }

    /// Once a day while signed in, and at once after signing in to another account: the service
    /// learns which account this install's statistics belong to. Tried again ten minutes after a failure.
    @MainActor
    private func linkToday() async {
        guard let account = account?(), Date().timeIntervalSince(lastLinkTry) > 600 else { return }
        let mark = "\(account.uid) \(Date().formatted(.iso8601.year().month().day()))"
        guard UserDefaults.standard.string(forKey: Self.linkedKey) != mark else { return }
        lastLinkTry = Date()
        if await account.link(Self.installId) { UserDefaults.standard.set(mark, forKey: Self.linkedKey) }
    }

    /// Once a day, the setup numbers `describe` gives.
    @MainActor
    private func configToday() -> [String: JSON]? {
        let day = Date().formatted(.iso8601.year().month().day())
        guard UserDefaults.standard.string(forKey: Self.configDayKey) != day, let describe else { return nil }
        UserDefaults.standard.set(day, forKey: Self.configDayKey)
        let props = describe()
        return props.isEmpty ? nil : props
    }

    /// Under the lock: each counter as an event of its own, at its first use, in the order of use.
    private func appendCounters() {
        for (name, counter) in counters.sorted(by: { $0.value.first < $1.value.first }) {
            append(TelemetryUpload.event(name, ["count": .number(Double(counter.count))], at: counter.first, tag: Self.tag))
        }
        counters = [:]
    }

    /// Under the lock: queues an event, dropping the oldest beyond `keptLimit`.
    private func append(_ event: JSON) {
        queue.append(event)
        if queue.count > Self.keptLimit { queue.removeFirst(queue.count - Self.keptLimit) }
    }

    // MARK: - Identity

    static var installId: String {
        if let id = UserDefaults.standard.string(forKey: installKey) { return id }
        let id = UUID().uuidString.lowercased()
        UserDefaults.standard.set(id, forKey: installKey)
        return id
    }

    /// The version events happen in.
    private static let tag: String = {
        let info = Bundle.main.infoDictionary
        return TelemetryUpload.tag(version: info?["CFBundleShortVersionString"] as? String ?? "",
                                   build: info?["CFBundleVersion"] as? String ?? "")
    }()

    private static let client: TelemetryUpload.Client = {
        var device = utsname()
        uname(&device)
        let machine = withUnsafeBytes(of: &device.machine) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
        let os = ProcessInfo.processInfo.operatingSystemVersion
        return TelemetryUpload.Client(
            bundle: Bundle.main.bundleIdentifier ?? "",
            os: "iOS \(os.majorVersion).\(os.minorVersion)",
            // The simulator reports the Mac's architecture; it names the model it stands for apart.
            model: ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] ?? machine,
            locale: Bundle.main.preferredLocalizations.first ?? "")
    }()

    // MARK: - Disk

    private static var queueURL: URL {
        URL.applicationSupportDirectory.appending(path: "telemetry-pending.json")
    }

    private static func readQueue() -> [JSON] {
        guard let data = try? Data(contentsOf: queueURL),
              case .array(let events) = (try? JSONDecoder().decode(JSON.self, from: data)) ?? .null else { return [] }
        return events
    }

    /// Under the lock.
    private func saveQueue() {
        let url = Self.queueURL
        if queue.isEmpty {
            try? FileManager.default.removeItem(at: url)
            return
        }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(JSON.array(queue)).write(to: url, options: .atomic)
    }
}

extension Telemetry {
    /// The first time this install did something since its statistics were turned on (`first.send`,
    /// `first.reply`), once: how far new users get. Not while they are off, so it waits for one
    /// that happens with them on.
    static func first(_ step: String) {
        guard enabled else { return }
        let key = "dsh.telemetry.first.\(step)"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        record("first.\(step)")
    }

    /// What a `fishpocket://` link opens, for usage statistics: its kind, never the id or text in it.
    static func linkName(_ link: DshLink) -> String {
        switch link {
        case .session: "session"
        case .new: "new"
        case .share: "share"
        case .app: "miniapp"
        case .miniApps: "miniapps"
        case .web: "web"
        case .bot: "bot"
        case .bots: "bots"
        case .balance: "balance"
        case .call: "call"
        }
    }

    /// Whole days since this install's statistics began (its id was made), for the daily `config`.
    static var installDays: Int {
        _ = installId
        let start = UserDefaults.standard.object(forKey: installedAtKey) as? Date ?? {
            let now = Date()
            UserDefaults.standard.set(now, forKey: installedAtKey)
            return now
        }()
        return max(0, Int(Date().timeIntervalSince(start) / 86400))
    }
    private static let installedAtKey = "dsh.telemetry.installedAt"
}

extension View {
    /// Counts this page in usage statistics each time it comes on screen (`Telemetry.view`); the
    /// name as `TelemetryNames.screen` takes it (`connectors`, `model-settings`).
    func statsPage(_ name: String) -> some View {
        onAppear { Telemetry.view(name) }
    }
}
