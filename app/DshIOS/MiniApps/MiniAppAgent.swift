import Foundation
import UIKit

/// A Mini App calling the agent (`fishpocket.agent`): a new session, or one of the app's own
/// sessions again, with the message labelled with the app it came from. No limits: every app is
/// one the user's own agent wrote. The sessions live in a workspace of their own, the Mini Apps
/// workspace at `~/apps`, listed as「Mini Apps」with the user's own; an app's ··· menu lists
/// its sessions too. Which session belongs to which
/// app is kept here, in the app's own data folder.
@MainActor
final class MiniAppAgent {
    static let shared = MiniAppAgent()

    struct Ledger: Codable {
        /// The Mini Apps workspace, once made.
        var workspaceId: String?
        /// Session id → the app that opened it.
        var sessions: [String: Entry] = [:]

        struct Entry: Codable {
            var app: String
            var created: Date
        }
    }

    private(set) var ledger: Ledger
    private weak var app: AppModel?
    private static let file = EnginePaths.data.appending(path: "mini-app-sessions.json")

    private init() {
        ledger = (try? Data(contentsOf: Self.file)).flatMap { try? JSONDecoder().decode(Ledger.self, from: $0) } ?? Ledger()
    }

    func attach(_ app: AppModel) { self.app = app }

    var workspaceId: String? { ledger.workspaceId }
    func isMiniAppSession(_ id: String) -> Bool { ledger.sessions[id] != nil }
    func appId(of session: String) -> String? { ledger.sessions[session]?.app }

    /// The app's sessions the engine still has, newest first; archived ones too when asked.
    func sessions(of appId: String, includeArchived: Bool = false) -> [SessionSummary] {
        guard let app else { return [] }
        return ledger.sessions.filter { $0.value.app == appId }.keys
            .compactMap { app.sessions[$0] }
            .filter { includeArchived || !app.isArchived($0.id) }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    /// A session's title as the session list would show it (the one the agent gave it).
    func title(of summary: SessionSummary) -> String {
        app?.title(of: summary.id) ?? summary.displayTitle
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(ledger) else { return }
        try? FileManager.default.createDirectory(at: Self.file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: Self.file, options: .atomic)
    }

    // MARK: Calls from a page

    /// The engine, once it is up: a Mini App opens without it (from a widget, at launch), and a
    /// call made then waits for it rather than failing.
    private func engine() async throws -> AppModel {
        let deadline = ContinuousClock.now + .seconds(90)
        while ContinuousClock.now < deadline {
            if let app, app.connected { return app }
            try await Task.sleep(for: .milliseconds(250))
        }
        throw MiniAppSDKError("engine-unavailable", "The agent is not running yet. Try again in a moment.")
    }

    private func workspace(in app: AppModel) async throws -> String {
        if let id = ledger.workspaceId, app.allWorkspaces.contains(where: { $0.id == id }) { return id }
        let value = try await app.client.call("workspace/create", ["request": ["path": .string(MiniAppStore.enginePath)]])
        guard let id = value["workspace"]["workspaceId"].string, !id.isEmpty else {
            throw MiniAppSDKError("failed", "The Mini Apps workspace could not be made.")
        }
        ledger.workspaceId = id
        save()
        return id
    }

    /// The session the message goes to: `session` when it is this app's, else a new one.
    private func session(for appId: String, continuing session: String?, in app: AppModel) async throws -> String {
        if let session {
            guard ledger.sessions[session]?.app == appId else {
                throw MiniAppSDKError("not-found", "This app has no session \(session).")
            }
            return session
        }
        let workspace = try await workspace(in: app)
        let value = try await app.client.call("session/create", ["request": ["workspaceId": .string(workspace)]])
        guard let id = value["sessionId"].string, !id.isEmpty else { throw MiniAppSDKError("failed", "No session was made.") }
        ledger.sessions[id] = Ledger.Entry(app: appId, created: Date())
        save()
        app.notePlaceholder(id, cwd: MiniAppStore.enginePath)
        return id
    }

    /// What the agent reads: the app's own words, then the app it came from and where that app is.
    /// The note goes last: until the agent names the conversation (and for good if that turn
    /// fails) its title is the message's first words, which should be the app's.
    /// Pictures the page sent (`images`, SDK 1.1) go before the words, as the composer sends them.
    private func content(_ prompt: String, from miniApp: MiniApp, images: [JSON] = []) -> [JSON] {
        let label = String(localized: "（来自 Mini App「\(miniApp.name)」，文件夹 \(miniApp.enginePath)）")
        return images + [["type": "text", "text": .string(prompt + "\n\n" + label)]]
    }

    /// A picture from a page as a prompt block: any format iOS opens, at most 2048 px on its long
    /// side, as JPEG. Camera photos are 12 MP and HEIC; the model needs neither.
    nonisolated static func imageBlock(base64: String, index: Int) throws -> JSON {
        guard let data = Data(base64Encoded: base64), data.count <= 50 << 20, let image = UIImage(data: data) else {
            throw MiniAppSDKError("invalid-argument", "Image \(index + 1) is not a picture iOS can open.")
        }
        let longest = max(image.size.width * image.scale, image.size.height * image.scale)
        let scale = min(1, 2048 / max(longest, 1))
        let size = CGSize(width: (image.size.width * image.scale * scale).rounded(), height: (image.size.height * image.scale * scale).rounded())
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = true
        let jpeg = UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.85) { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        return ["type": "image", "mediaType": "image/jpeg", "data": .string(jpeg.base64EncodedString()), "name": .string("image-\(index + 1).jpg")]
    }

    /// The model and thinking level a Mini App asked for (`model`, `effort`, SDK 1.1), for this
    /// session only: the engine's `session/selectModel` would save it as the default new sessions
    /// start on, so it goes through `ios-host`'s route, which records it in the session alone.
    struct ModelPick {
        var model: String?
        var effort: String?
        var isEmpty: Bool { model == nil && effort == nil }
    }

    private func choose(_ choice: ModelPick, for session: String, in app: AppModel) async throws {
        guard !choice.isEmpty else { return }
        var body: [String: Any] = ["sessionId": session]
        if let model = choice.model { body["model"] = model }
        if let effort = choice.effort { body["effort"] = effort }
        let client = app.client
        var request = client.request(client.origin.appendingPathComponent("api/ios-host/session-model"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        request.timeoutInterval = 30
        let (data, response) = try await client.session.data(for: request)
        guard let status = (response as? HTTPURLResponse)?.statusCode, status != 200 else { return }
        let error = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let detail = error?["error"] as? [String: Any]
        throw MiniAppSDKError(detail?["kind"] as? String ?? "failed", detail?["message"] as? String ?? "The model could not be set (HTTP \(status)).")
    }

    /// `agent.models` (SDK 1.1): the models the user's connections offer, in the app's order, and
    /// the default new sessions start on.
    func models() async throws -> JSON {
        let app = try await engine()
        let value = try await app.client.call("session/modelCatalog")
        var current: JSON = .null
        if let provider = value["default"]["provider"].string, let model = value["default"]["model"].string {
            current = ["model": .string("\(provider)/\(model)"), "effort": value["default"]["reasoningEffort"].string.map(JSON.string) ?? .null]
        }
        let models: [JSON] = ModelCatalog.groups(of: value).flatMap { group in
            group.models.map { model -> JSON in
                [
                    "model": .string(model.id),
                    "name": .string(model.name),
                    "provider": .string(group.name),
                    "efforts": .array(model.reasoningEfforts.map { ["id": .string($0.id), "name": .string($0.name)] }),
                    "defaultEffort": model.defaultEffort.map(JSON.string) ?? .null,
                ]
            }
        }
        return ["default": current, "models": .array(models)]
    }

    /// `agent.start`: the message is with the agent; the page does not wait for the answer.
    func start(_ prompt: String, from miniApp: MiniApp, session: String?, images: [JSON] = [], choice: ModelPick = ModelPick()) async throws -> String {
        let app = try await engine()
        let id = try await self.session(for: miniApp.id, continuing: session, in: app)
        try await choose(choice, for: id, in: app)
        let model = SessionModel(sessionId: id, app: app)
        try await model.prompt(content: content(prompt, from: miniApp, images: images), steer: false, requestId: PromptRequest.id(chat: "session", form: .app))
        return id
    }

    /// `agent.run`: the message, then the answer once the turn is over. `progress` hears the
    /// answer's text so far as it streams.
    func run(_ prompt: String, from miniApp: MiniApp, session: String?, images: [JSON] = [], choice: ModelPick = ModelPick(), progress: ((String, String) -> Void)?) async throws -> (session: String, reply: String) {
        let app = try await engine()
        let id = try await self.session(for: miniApp.id, continuing: session, in: app)
        try await choose(choice, for: id, in: app)
        return try await follow(id, in: app, sending: content(prompt, from: miniApp, images: images), progress: progress)
    }

    /// `agent.reply` (SDK 1.1): the answer in one of this app's sessions, waiting for the turn when
    /// one is going or the last message has not been answered yet. A page that closed while its
    /// `agent.run` or `agent.start` was working picks the answer up again here.
    func reply(in session: String, of miniApp: MiniApp, progress: ((String, String) -> Void)?) async throws -> (session: String, reply: String) {
        let app = try await engine()
        let id = try await self.session(for: miniApp.id, continuing: session, in: app)
        return try await follow(id, in: app, sending: nil, progress: progress)
    }

    /// Waits for a turn in `id` to end, after sending `message` when there is one, and gives its answer.
    private func follow(_ id: String, in app: AppModel, sending message: [JSON]?, progress: ((String, String) -> Void)?) async throws -> (session: String, reply: String) {
        let model = app.localSessions.acquire(id) { SessionModel(sessionId: id, app: app) }
        defer { app.localSessions.release(id) }
        // Followed live before the message goes: a turn that starts and ends while the stream is
        // still coming back (a session this app used before, resuming) shows up only in the
        // snapshot, and the page would hear no progress and wait for the quiet fallback below.
        let following = ContinuousClock.now + .seconds(15)
        while !model.following, ContinuousClock.now < following { try await Task.sleep(for: .milliseconds(100)) }

        let key = UUID()
        defer { model.turnObservers[key] = nil }
        let turn: Turn
        if message != nil {
            turn = Turn(skipping: model.running ? 1 : 0)
        } else {
            // Nothing to send: the turn going now is the one, or the next when the last message
            // has nothing after it yet (or has not shown up yet, just after `agent.start`). A turn
            // that failed left a notice after it.
            var waiting = model.items.isEmpty
            if case .user? = model.items.last { waiting = true }
            let running = model.running || (app.sessions[id]?.running ?? false)
            guard running || waiting else { return (id, Self.finalText(of: model.items)) }
            turn = Turn(skipping: 0)
            turn.started = running
        }
        let failed: Bool = try await withCheckedThrowingContinuation { continuation in
            turn.continuation = continuation
            model.turnObservers[key] = { signal in
                switch signal {
                case .turnStarted:
                    if turn.endsToSkip == 0 { turn.started = true; turn.text = "" }
                case .text(let delta):
                    guard turn.started else { return }
                    turn.text += delta
                    turn.unsent = true
                    if let progress, ContinuousClock.now - turn.lastProgress > .milliseconds(120) {
                        turn.lastProgress = .now
                        turn.unsent = false
                        progress(id, turn.shown)
                    }
                case .turnEnded(let failed):
                    if turn.endsToSkip > 0 { turn.endsToSkip -= 1; return }
                    guard turn.started else { return }
                    // The last words often come within the pause between two updates: the page
                    // still sees the whole answer before the call returns.
                    if let progress, turn.unsent { progress(id, turn.shown) }
                    turn.settle(.success(failed))
                }
            }
            Task {
                if let message {
                    do {
                        try await model.prompt(content: message, steer: false, requestId: PromptRequest.id(chat: "session", form: .app))
                    } catch {
                        turn.settle(.failure(error))
                        return
                    }
                }
                // A dropped stream loses the events in between: the list's running flag still says
                // when the turn is over. Without having seen it start, only after a long quiet.
                var idle = 0
                while !turn.settled {
                    try? await Task.sleep(for: .seconds(2))
                    let running = model.running || (app.sessions[id]?.running ?? false)
                    idle = running ? 0 : idle + 1
                    if (turn.started && idle >= 2) || idle >= 10 { turn.settle(.success(false)) }
                }
            }
        }
        let reply = Self.finalText(of: model.items)
        if failed, reply.isEmpty { throw MiniAppSDKError("turn-failed", "The agent's turn ended without an answer.") }
        return (id, reply)
    }

    /// One `agent.run` waiting on its turn.
    private final class Turn {
        var endsToSkip: Int
        var started = false
        var text = ""
        /// What the page hears: the text without the line break models often open with, as the reply.
        var shown: String { String(text.drop(while: \.isWhitespace)) }
        /// Text has come since the page was last told.
        var unsent = false
        var lastProgress = ContinuousClock.now
        var continuation: CheckedContinuation<Bool, Error>?
        var settled: Bool { continuation == nil && done }
        private var done = false

        init(skipping: Int) { endsToSkip = skipping }

        func settle(_ result: Result<Bool, Error>) {
            guard !done, let continuation else { return }
            done = true
            self.continuation = nil
            continuation.resume(with: result)
        }
    }

    /// The answer of the last turn: its text after its last tool call (what it said once done).
    /// Nothing when the last message has no answer: not the one to the message before.
    private static func finalText(of items: [TimelineItem]) -> String {
        for item in items.reversed() {
            if case .user = item { return "" }
            guard case .assistant(_, let blocks, _, _) = item else { continue }
            let lastTool = blocks.lastIndex { if case .tool = $0 { true } else { false } } ?? -1
            // Models often open with a line break (after thinking): the page gets the words alone.
            let after = blocks.suffix(from: lastTool + 1).compactMap { block -> String? in if case .text(_, let text) = block { text } else { nil } }
                .joined().trimmingCharacters(in: .whitespacesAndNewlines)
            if !after.isEmpty { return after }
            return (items.lastAssistantText ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return ""
    }

    /// `agent.sessions`.
    func sessionList(of appId: String) async throws -> JSON {
        _ = try await engine()
        return .array(sessions(of: appId).map { summary in
            [
                "session": .string(summary.id),
                "title": .string(self.title(of: summary)),
                "updatedAt": .number((summary.updatedAt.timeIntervalSince1970 * 1000).rounded()),
                "running": .bool(summary.running),
            ]
        })
    }

    /// `agent.open`: the session, in place of the app.
    func open(_ session: String, of appId: String) throws {
        guard ledger.sessions[session]?.app == appId else { throw MiniAppSDKError("not-found", "This app has no session \(session).") }
        MiniAppPresenter.close { LinkInbox.shared.request = LinkRequest(link: .session(session)) }
    }

    // MARK: The app going

    /// An app deleted: its sessions are archived (not deleted: what was said stays findable under
    /// 已归档会话), and forgotten here.
    func forget(_ appId: String) async {
        let ids = ledger.sessions.filter { $0.value.app == appId }.map(\.key)
        guard !ids.isEmpty else { return }
        if let app, app.connected {
            for id in ids where !app.isArchived(id) {
                _ = try? await app.client.call("workspace/archiveSession", ["request": ["sessionId": .string(id), "stopActivity": true]])
            }
        }
        for id in ids { ledger.sessions[id] = nil }
        save()
    }
}
