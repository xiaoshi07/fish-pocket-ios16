import Foundation
import SwiftUI
import Combine

struct Workspace: Identifiable, Hashable {
    let id: String
    var path: String
    var title: String
    var sessionIds: [String]

    init(_ json: JSON) {
        id = json["workspaceId"].string ?? ""
        path = json["path"].string ?? ""
        title = json["title"].string ?? ""
        sessionIds = json["sessionIds"].array.compactMap(\.string)
    }

    /// The first-use workspace keeps its fixed directory name as title; show it in the reader's language.
    /// The ones Mini Apps' conversations (`MiniAppAgent`) and the chat mode's (`ChatWorkspace`) go to are named for them.
    var displayTitle: String {
        if path == MiniAppStore.enginePath { return String(localized: "Mini Apps") }
        if path == ChatWorkspace.enginePath { return String(localized: "聊天") }
        return title == "default-workspace" ? String(localized: "默认工作区") : title
    }
}

struct SessionSummary: Identifiable, Hashable {
    let id: String
    var updatedAt: Date
    var running: Bool
    var blank: Bool
    var title: String?
    var cwd: String?
    var isSubagent: Bool
    /// A subagent's direct parent.
    var parentId: String?
    /// The parent's Agent is live (a continuable child can take messages through it).
    var agentAvailable: Bool
    var migrationRequired: Bool
    /// The cached projections the list carries (`subagent`, `agentPreset`…).
    var projections: JSON

    init(_ json: JSON) {
        id = json["sessionId"].string ?? ""
        updatedAt = Date(timeIntervalSince1970: (json["updatedAt"].double ?? 0) / 1000)
        running = json["running"].bool ?? false
        blank = json["blank"].bool ?? false
        title = json["projections"]["values"]["title"]["title"].string ?? json["projections"]["values"]["title"].string
        cwd = json["cwd"].string
        isSubagent = json["origin"].string == "subagent"
        parentId = json["parentSessionId"].string
        agentAvailable = json["agentAvailable"].bool ?? false
        migrationRequired = json["formatStatus"].string == "migration-required"
        projections = json["projections"]["values"]
    }

    var displayTitle: String { title?.isEmpty == false ? title! : String(localized: "新会话") }

    /// A session the engine just made, before the list is read again: blank, as every new one is
    /// (what the web puts in its list at the same moment).
    init(placeholder id: String) {
        self.init(["sessionId": .string(id), "updatedAt": .number(Date().timeIntervalSince1970 * 1000), "blank": true, "agentAvailable": true])
    }
}

/// A shell toast: short text, an optional tone icon and a button on the right (「已归档」「撤销」).
struct Toast: Identifiable, Equatable {
    enum Tone { case plain, success, warning }
    struct Action {
        let label: String
        let perform: () -> Void
    }

    let id = UUID()
    let text: String
    var tone: Tone = .plain
    var actions: [Action] = []
    let duration: Double

    static func == (lhs: Toast, rhs: Toast) -> Bool { lhs.id == rhs.id }
}

/// `workspace/session-active`: archiving waits for the user to stop the listed work.
/// 删除会话 from a conversation's menus (its row's long press, its title): asked with the sheet that
/// asks before every deletion for good (`ShellDialogs`, `PermanentDeleteSheet`).
struct SessionDeleteRequest: Identifiable {
    let sessionId: String
    let title: String
    var id: String { sessionId }
}

struct ArchiveRequest: Identifiable {
    let sessionId: String
    let title: String
    /// `[{kind, items?:[{id, label?}]}]` as the Host reported it.
    let activity: [JSON]
    var id: String { sessionId }
}

/// Start a conversation in the main view: after adding a workspace, 创建你的插件…
struct NewSessionRequest: Equatable {
    let token = UUID()
    var workspaceId: String?
    var agentPreset: String?
    /// Placed in the composer, not sent.
    var draft: String?
    /// A question written for the reader (询问 AI): sent as the conversation's first message.
    var prompt: String?
    /// A draft sent from the chat mode's new-conversation page, to go from here (`ChatWorkspace`).
    var carried: ComposerModel.CarriedDraft?
}

/// A rename dialog for a session (the system alert) or a workspace (a sheet).
struct RenameRequest: Identifiable {
    enum Target: Hashable { case session(String), workspace(String) }
    let target: Target
    let initial: String
    var id: Target { target }
}

/// Everything above one conversation: the engine connection, workspaces and
/// their sessions. Views read it from the environment.
@MainActor
final class AppModel: ObservableObject  {
    /// iOS 16 兼容：转发子模型的变化（@Observable 的细粒度追踪换成 ObservableObject 后的替代）。
    private var childCancellables: [AnyCancellable] = []

    func forwardChildChanges<Child: ObservableObject>(_ child: Child) {
        dshForwardChildChanges(from: child, to: self, storage: &childCancellables)
    }

    let client: EngineClient
    let mux: StreamMux
    let account: AccountModel
    /// The Fish Pocket account and credits (the `fish-pocket` model route).
    let fishPocket: FishPocketAccount
    let cordis = CordisModel()
    /// Agent sessions on the user's computers, through Agents Anywhere; idle until signed in.
    let remote = RemoteStore.shared
    /// This engine's conversations opened in this run (DSH's own, a Bot's chat, a group's), kept
    /// between visits as remote ones are. A new engine generation starts with none.
    private(set) lazy var localSessions = SessionKeeper<SessionModel>()

    /// Every workspace the engine has, the one Mini Apps' conversations go to (`MiniAppAgent`)
    /// included: those are listed like any other, and also in each app's ··· menu.
    @Published private(set) var allWorkspaces: [Workspace] = []
    var workspaces: [Workspace] { allWorkspaces }
    @Published private(set) var pinned: [String] = []
    @Published private(set) var archived: Set<String> = []
    /// `workspace/follow` has sent its baseline: the workspaces, what is archived, what is pinned.
    private var workspacesRead = false
    /// Conversations deleted for good since launch: the one on screen among them is left, as an
    /// archived one is.
    @Published private(set) var deleted: Set<String> = []
    @Published private(set) var sessions: [String: SessionSummary] = [:]
    /// `sessions` as the session lists read it (`sessions(in:)`). The lists are rebuilt whole from
    /// it, so it is kept apart: a session starting or stopping reaches it with the next read of the
    /// list (`refreshSessions`), a moment later, not with the status event, which lands among a
    /// turn's first frames as the message just sent settles. Every other change to `sessions` is
    /// followed by `syncListed()`.
    @Published private(set) var listed: [String: SessionSummary] = [:]
    /// Whether the list has been read whole from this engine. Until it has, an empty list says
    /// nothing about whether there are conversations: misplaced session folders keep it from
    /// reading (`RecoveryState.misplacedSessions`), and the engine restarted to move them aside
    /// can send its workspaces to this client before its list.
    @Published private(set) var sessionListRead = false
    /// Live per-session projections from `session/control` (title, todos, inbox…), read through
    /// `control(_:_:)`. Each value is observed by itself: the Host sends a frame for every event
    /// it commits, a dozen in a turn's first second, and as one dictionary each of them redrew
    /// every view that reads any session's projection (the list, the conversation, the composer).
    private var controlValues: [String: [String: Tracked<JSON?>]] = [:]
    /// Tool calls waiting for permission, by session (agent) id.
    @Published private(set) var approvals: [String: [PendingApproval]] = [:]
    /// `user-questions/request` waterfalls this client holds, by session id: while one
    /// is open the answer goes back through `$events` (`userQuestions/answer` only takes
    /// a question that has already continued; plan review only ever arrives here).
    @Published private(set) var questionRequests: [String: [QuestionRequest]] = [:]
    @Published var lastError: String?
    /// The single shell toast (S-128): a newer one replaces the current one.
    @Published private(set) var toast: Toast?
    /// Raised each time an ask for a Star or a share is due.
    @Published private(set) var supportMoment = 0
    /// Shell dialogs the root view presents.
    @Published var archiveRequest: ArchiveRequest?
    @Published var deleteRequest: SessionDeleteRequest?
    @Published var renameRequest: RenameRequest?
    @Published var newSessionRequest: NewSessionRequest?
    /// New conversations on their way (`MainView.newConversation`), from the tap until the page
    /// shows or it fails: the 新会话 buttons turn into a spinner meanwhile, so a busy engine is not
    /// a tap that seemed to do nothing.
    @Published var sessionStarts = 0
    var startingSession: Bool { sessionStarts > 0 }
    /// Start a session on a computer (the root view presents the sheet).
    @Published var remoteSessionRequest: RemoteSessionTarget?
    /// Open the remote-control page: sign in, or the account's computers (the root view consumes it).
    @Published var remoteRequest: UUID?
    /// Composer text waiting for a session to show it (appended to any draft there).
    @Published var pendingDrafts: [String: String] = [:]
    /// A written question waiting for a session's composer to show it (询问 AI).
    @Published var pendingPrompts: [String: String] = [:]
    /// Files another app shared, waiting for a session's composer to attach them.
    @Published var pendingFiles: [String: SharedFiles] = [:]
    /// A draft to send from this conversation as it shows (`ChatWorkspace`), its attachments uploading here first.
    @Published var pendingCarried: [String: ComposerModel.CarriedDraft] = [:]
    /// Sessions whose composer takes the keyboard when it appears (`fishpocket://new`).
    @Published var pendingFocus: Set<String> = []
    /// A session to open in the main view (set through `open(session:)`; the root view consumes it).
    @Published var openRequest: (id: String, token: UUID)?
    /// Open the plugin store (the root view consumes it).
    @Published var pluginStoreRequest: UUID?
    /// Open the engine's web version, where plugin interfaces live (the root view consumes it).
    @Published var webRequest: UUID?
    /// Open 模型设置 in a sheet, from the drawer's corner button (the root view consumes it).
    @Published var modelSettingsRequest: UUID?
    /// Open the connectors (the root view consumes it).
    @Published var connectorsRequest: UUID?
    /// Open 操控手机, the iCTRL switch (the root view consumes it).
    @Published var phoneControlRequest: UUID?
    /// The drawer's 我的应用 row: the shell opens the page.
    @Published var miniAppsRequest: UUID?
    /// A credential step to open (set through `requestCredentials`; the root view consumes it).
    @Published var credentialRequest: (step: CredentialStep, token: UUID)?
    /// The session in the main view, kept by the root view (unread completions skip it).
    var currentSession: String? { didSet { if let currentSession { completionUnread.remove(currentSession) } } }
    /// Sessions whose turn finished while they were not open (the web's completion reminder).
    @Published private(set) var completionUnread: Set<String> = []
    /// Projections read on demand, for sessions `session/control` does not carry (nested subagents).
    @Published private(set) var projectionCache: [String: JSON] = [:]
    /// `schedule/catalog`: every Session's tasks, re-read on `schedule/changed` and each connection.
    @Published private(set) var scheduleCatalog: [JSON] = []
    /// How many tasks the automation page lists, ended ones included; nil before the first read.
    @Published private(set) var scheduleCount: Int?
    /// Every session's running or stopping background jobs (`followJobs`).
    @Published private(set) var liveJobs: [JobRow] = []
    /// `$events` is up (a `ready` arrived and the stream has not ended).
    @Published private(set) var connected = false
    /// Bumped on every `ready`: a new connection generation, after which every
    /// view re-reads its baseline (emits missed while offline are not replayed).
    @Published private(set) var generation = 0
    /// Count of `emit`s seen per event name; read through `revision(_:)`. One observed value
    /// per name, so that an event redraws only the views waiting on it.
    private var eventCounts: [String: Tracked<Int>] = [:]

    private var workspaceTask: Task<Void, Never>?
    private var refreshTask: Task<Void, Never>?
    /// The one full read of the list out now (`refreshSessions`); a caller that comes while it is
    /// out waits for it and one more read after.
    private var listRead: Task<Void, Never>?
    private var listRereadPending = false
    /// Every change made to `sessions` while a full read is out, laid over its answer: a read that
    /// left before an event or a session made here cannot undo it (the web's list mutations).
    private var changesDuringRead: [ListChange]?
    private var listSyncTask: Task<Void, Never>?
    /// Sessions a status event named that the list did not have: read once for each, not per event.
    private var unknownAsked: Set<String> = []
    private var eventsTask: Task<Void, Never>?
    private var controlTask: Task<Void, Never>?
    private var scheduleTask: Task<Void, Never>?
    private var jobsTask: Task<Void, Never>?
    /// The chat-app connections the background keeper last heard of (`followChatApps`).
    private var chatAppIds: [String] = []
    private var eventsClientId: String?
    /// `api-session/status` from `$events`: the live running flag, which wins over
    /// `session/list` (that one can read idle while a tool call runs).
    private var runningStatus: [String: Bool] = [:]
    private var listeners: [UUID: (String, [JSON]) -> Void] = [:]
    /// Subagent children by parent, rebuilt with the list; rows ask per redraw.
    private(set) var childSessions: [String: [String]] = [:]

    init(launchURL: URL) {
        client = EngineClient(launchURL: launchURL)
        mux = StreamMux(client: client)
        account = AccountModel(client: client, mux: mux)
        fishPocket = FishPocketAccount(engine: client)
        cordis.attach(self)
        forwardChildChanges(account)
        forwardChildChanges(fishPocket)
        forwardChildChanges(cordis)
        forwardChildChanges(remote)
        DeepSeekSpeech.client = client
        ReadAloud.shared.onError = { [weak self] message in self?.showToast(message, tone: .warning) }
        ReadAloud.shared.ownerFor = { [weak self] session in
            session.flatMap { self?.botTeam.botOwning($0) }.map { .bot($0.id) } ?? session.map(VoiceOwner.session)
        }
        VoiceMessagePlayer.shared.onError = { [weak self] message in self?.showToast(message, tone: .warning) }
        VolcSpeech.shared.onRuntimeKeyRefused = { [weak self] in
            Task { await self?.fishPocket.repairRuntimeKey() }
        }
        fishPocket.onRuntimeKeyChange = { [weak self] in
            guard let self else { return }
            Task { await FishPocketImageGen.sync(in: self.settings) }
            // Icons Mini Apps drew that waited for the account.
            MiniAppIconWork.shared.accountChanged()
        }
        // Usage statistics, once a day: how the app is set up, as counts and kinds only (`Telemetry`).
        Telemetry.shared.describe = { [weak self] in
            guard let self else { return [:] }
            let provider = ModelCatalog.shared.defaultSelection?.provider
            let model = switch provider {
            case nil: "none"
            // Fish Pocket credits, a DeepSeek account or a DeepSeek API key by name; any other service
            // (a custom one has the name the user gave it) only as "other".
            case FishPocketAPI.provider, "deepseek-account", "deepseek-official": provider ?? "none"
            default: "other"
            }
            var props: [String: JSON] = [
                "signed_in": .bool(self.fishPocket.signedIn),
                "default_model": .string(model),
                "miniapps": .number(Double(MiniAppStore.shared.mine.count)),
            ]
            if !self.botTeam.team.isNull {
                props["bots"] = .number(Double(self.botTeam.bots.count))
                props["groups"] = .number(Double(self.botTeam.rooms.count))
                // Connected services by count only: a connector the user added has a name they chose.
                props["connectors"] = .number(Double(self.botTeam.connectors.filter { $0["state"].string == "ready" }.count))
                // Chat apps by platform (`wechat`, `telegram`), the names DS Bot gives them.
                let platforms = Set(self.botTeam.team["im"]["connections"].array
                    .filter { $0["enabled"].bool ?? true }
                    .compactMap { $0["platform"].string?.lowercased() }
                    .filter { $0.range(of: #"^[a-z0-9_-]{1,24}$"#, options: .regularExpression) != nil })
                props["chat_apps"] = .string(platforms.sorted().joined(separator: ","))
            }
            props["install_days"] = .number(Double(Telemetry.installDays))
            props["automations"] = .number(Double(self.scheduleCatalog.filter(ScheduleRule.isArmed).count))
            // The device features the agent may use now (switched on in the app or allowed by iOS), by
            // their fixed ids; those that need no permission are left out, they are always there.
            props["device_on"] = .string(NativeCapability.all.filter { capability in
                guard capability.appGated || capability.systemPermission != nil,
                      case .allowed = CapabilityAccess.immediateStatus(of: capability) else { return false }
                return true
            }.map(\.id).sorted().joined(separator: ","))
            props["voice_route"] = .string(VolcSpeech.shared.route.rawValue)
            props["read_aloud"] = .string(VoicePreferences.shared.readingSource.rawValue)
            props["desk_pet"] = .bool(PetDefaults.isEnabled)
            props["keep_alive"] = .bool(UserDefaults.standard.object(forKey: BackgroundKeeper.enabledKey) as? Bool ?? true)
            props["keep_alive_on_demand"] = .bool(UserDefaults.standard.object(forKey: BackgroundKeeper.onDemandKey) as? Bool ?? BackgroundKeeper.onDemandDefault)
            props["remote_devices"] = .number(Double(self.remote.devices.count))
            props["pinned_miniapp"] = .bool(UserDefaults.standard.string(forKey: "dsh.miniApp.pinned") != nil)
            return props
        }
        // What the agent did in every session, counted in the engine (engine/plugins/ios-telemetry).
        Telemetry.shared.engineCounts = { [weak self] on in
            guard let self, self.connected else { return nil }
            var components = URLComponents(url: self.client.origin.appendingPathComponent("api/ios-telemetry"), resolvingAgainstBaseURL: false)!
            components.queryItems = [URLQueryItem(name: "enabled", value: on ? "1" : "0")]
            var request = self.client.request(components.url!)
            request.timeoutInterval = 10
            guard let (data, _) = try? await self.client.session.data(for: request),
                  let value = try? JSONDecoder().decode(JSON.self, from: data) else { return nil }
            var counts: [String: Int] = [:]
            for (name, amount) in value["counts"].object { if let amount = amount.int { counts[name] = amount } }
            return counts
        }
        // While signed in, the service learns which account this install's statistics belong to.
        Telemetry.shared.account = { [weak self] in
            guard let account = self?.fishPocket, account.signedIn, let uid = account.user?.uid, !uid.isEmpty else { return nil }
            return Telemetry.Account(uid: uid) { installId in
                (try? await account.sendSignedIn("POST", "v1/telemetry/install", body: .object(["installId": .string(installId)]))) != nil
            }
        }
    }

    func connect() async {
        do {
            try await client.authenticate()
            _ = try? await client.call("workspace/initializeDefault")
            // The list is read whole once the engine's events reach here and kept by them after, as
            // the web keeps it: read before, what changed until the stream opened would be missed.
            followRemoteEvents()
            // Sent for beside the list, as the web does: the engine answers it from memory, long
            // before the list, which reads every session's file. The lists wait for it (`syncListed`).
            followWorkspaces()
            let ready = ContinuousClock.now + .seconds(3)
            while !connected, ContinuousClock.now < ready { try? await Task.sleep(for: .milliseconds(20)) }
            await refreshSessions()
            await reloadTheme()
            // After the list: its baseline corrects the blank mark of sessions the list holds
            // (`noteListMetadata`).
            followControl()
            followScheduleCatalog()
            followJobs()
            account.follow()
            Task {
                await fishPocket.start()
                await FishPocketImageGen.sync(in: settings)
            }
            botTeam.start()
            MiniAppAgent.shared.attach(self)
            followChatApps()
            followMiniAppBackground()
            VoiceMessageSync.shared.attach(self)
            ConnectorsSync.shared.attach(self)
            MinorChats.shared.attach(self)
            // Off screen the list keeps following the engine's events; the keeper only needs to
            // hear what is running now and then.
            BackgroundKeeper.shared.attach { [weak self] in self?.reportRunning() }
            LiveActivityController.shared.attach(self)
            WidgetSnapshotWriter.shared.attach(self)
            ShareTargetsWriter.shared.attach(self)
            RemotePresence.shared.attach(self)
            WatchLink.shared.attach(self)
        } catch {
            lastError = error.localizedDescription
        }
    }

    /// Sessions of one workspace (nil: those in no workspace), as the web sidebar
    /// derives them: subagents and blank ones never, archived only
    /// when asked; pinned first, then most recently updated.
    func sessions(in workspace: Workspace?, includeArchived: Bool = false) -> [SessionSummary] {
        let members: [SessionSummary]
        if let workspace {
            members = workspace.sessionIds.compactMap { listed[$0] }
        } else {
            let grouped = Set(allWorkspaces.flatMap(\.sessionIds))
            members = listed.values.filter { !grouped.contains($0.id) }
        }
        // The Bot team's sessions (its Bots' chats, the groups and their members' hidden
        // sessions) live on the Bot pages.
        let team = botTeam.teamSessionIds
        return members
            .filter { includeArchived || !archived.contains($0.id) }
            .filter { !$0.isSubagent && !$0.blank && !team.contains($0.id) }
            .sorted { lhs, rhs in
                let lp = pinned.firstIndex(of: lhs.id), rp = pinned.firstIndex(of: rhs.id)
                if (lp != nil) != (rp != nil) { return lp != nil }
                if let lp, let rp { return lp < rp }
                return lhs.updatedAt > rhs.updatedAt
            }
    }

    func title(of id: String) -> String {
        if let title = control(id, "title")?.string, !title.isEmpty { return title }
        return sessions[id]?.displayTitle ?? String(localized: "新会话")
    }

    func isPinned(_ id: String) -> Bool { pinned.contains(id) }

    /// A completion reminder read elsewhere than the main view (the Bot pages).
    /// Only a real change is written: a write tells every reader of the set, changed or not.
    func clearUnread(_ id: String) {
        if completionUnread.contains(id) { completionUnread.remove(id) }
    }

    /// The reader's own mark that a conversation still needs a look.
    func markUnread(_ id: String) {
        if !completionUnread.contains(id) { completionUnread.insert(id) }
    }

    /// Waiting on the user: a tool approval or an open question.
    func isWaiting(_ id: String) -> Bool {
        !(approvals[id] ?? []).isEmpty || !(questionRequests[id] ?? []).isEmpty || control(id, "userQuestions")?["active"].array.isEmpty == false
    }

    /// When what is animating into a conversation (a message just sent, a Bot's reply) is in place.
    private var arrivalEnds: ContinuousClock.Instant?

    /// A message was sent and shows already (`PendingSubmission.showsBubble`): its bubble is rising.
    func bubbleRises() { arrives(for: .milliseconds(350)) }

    /// A Bot's reply, held back while it was written, fades into its chat (`AssistantTurnView`):
    /// the length of that animation and a little more, for it to settle.
    func replyArrives() { arrives(for: .milliseconds(350)) }

    private func arrives(for duration: Duration) {
        let end = ContinuousClock.now + duration
        if arrivalEnds.map({ $0 < end }) ?? true { arrivalEnds = end }
    }

    /// Returns once that is in place. The engine answers a send within the bubble's rise, and ends a
    /// turn as the reply fades in, with a burst of frames (the session's events, a projection for each,
    /// its status, the Bots' state), and every one of them redraws most of the app: the animation would
    /// stall on each. The streams wait here before a frame.
    func arrivalLanded() async {
        guard let arrivalEnds, arrivalEnds > .now else { return }
        try? await Task.sleep(until: arrivalEnds, clock: .continuous)
    }

    /// The live value of one projection key of a session; nil until the Host has sent it.
    func control(_ id: String, _ key: String) -> JSON? {
        if let held = controlValues[id]?[key] { return held.value }
        // Read before the Host sent it: the reader waits on this value, not on the others.
        let held = Tracked<JSON?>(nil)
        controlValues[id, default: [:]][key] = held
        return held.value
    }

    private func setControl(_ id: String, _ key: String, _ value: JSON?) {
        if let held = controlValues[id]?[key] { held.value = value } else { controlValues[id, default: [:]][key] = Tracked(value) }
    }

    private func eventCount(_ event: String) -> Tracked<Int> {
        if let held = eventCounts[event] { return held }
        let held = Tracked(0)
        eventCounts[event] = held
        return held
    }

    /// Changes whenever any of `events` is emitted or the connection is re-established:
    /// `.task(id: app.revision("schedule/changed")) { reload() }` re-reads on both.
    func revision(_ events: String...) -> Int {
        events.reduce(generation * 100_000) { $0 + eventCount($1).value }
    }

    /// Every `emit` from `$events`, for views that need the arguments (install logs…).
    /// Keep the token and pass it to `removeListener` when done.
    func addListener(_ handler: @escaping (String, [JSON]) -> Void) -> UUID {
        let id = UUID()
        listeners[id] = handler
        return id
    }

    func removeListener(_ id: UUID) { listeners[id] = nil }

    /// Show a toast; `action` adds a button (Undo…) that runs and dismisses it.
    func showToast(_ text: String, action: String? = nil, duration: Double? = nil, perform: (() -> Void)? = nil) {
        let actions = action.map { [Toast.Action(label: $0, perform: perform ?? {})] } ?? []
        showToast(text, tone: .plain, actions: actions, duration: duration)
    }

    /// 4 s, 6 s with a button; a button always gets at least 5 s to be reached.
    func showToast(_ text: String, tone: Toast.Tone, actions: [Toast.Action] = [], duration: Double? = nil) {
        let hold = duration ?? (actions.isEmpty ? 4 : 6)
        toast = Toast(text: text, tone: tone, actions: actions, duration: actions.isEmpty ? hold : max(hold, 5))
    }

    func dismissToast(_ id: UUID) { if toast?.id == id { toast = nil } }

    /// A turn finished well; `MainView` decides whether this is the moment to ask (`SupportPrompt`).
    func noteCompletedTurn() {
        if SupportPrompt.noteCompletedTurn() { supportMoment += 1 }
    }

    func workspace(of sessionId: String) -> Workspace? { workspaces.first { $0.sessionIds.contains(sessionId) } }
    func isArchived(_ id: String) -> Bool { archived.contains(id) }

    func reloadTheme() async {
        guard let value = try? await client.call("settings/describe") else { return }
        let theme = value["namespaces"].array.first { $0["ns"].string == "ui-theme" }
        UserDefaults.standard.set(theme?["value"]["preference"].string ?? "system", forKey: ThemePreference.key)
    }

    // MARK: Session list

    /// The list is read whole on connecting (and on reconnecting, or when a page asks), and between
    /// reads kept by the engine's events and by what this client does, change by change, as the web
    /// keeps it (`dsh-api-session-controller`'s session manager): reading it again after every turn
    /// read every session's file each time, on the engine's one thread, and held up whatever came next.
    func refreshSessions() async {
        if let listRead {
            listRereadPending = true
            await listRead.value
            return
        }
        let task = Task {
            repeat {
                listRereadPending = false
                await readSessionList()
            } while listRereadPending
        }
        listRead = task
        await task.value
        listRead = nil
    }

    private func readSessionList() async {
        changesDuringRead = []
        defer { changesDuringRead = nil }
        do {
            let value = try await client.call("session/list", ["_request": [:]])
            var next: [String: SessionSummary] = [:]
            for item in value["items"].array {
                var summary = SessionSummary(item)
                if let running = runningStatus[summary.id] { summary.running = running }
                next[summary.id] = summary
            }
            for change in changesDuringRead ?? [] { change.apply(to: &next) }
            for (id, summary) in next {
                if let old = sessions[id] { observeRunning(id, from: old.running, to: summary.running) }
            }
            // Assigned, not changed in place: an equal value assigned redraws nothing.
            completionUnread = completionUnread.intersection(next.keys)
            sessions = next
            if !sessionListRead { sessionListRead = true }
            sessionsChanged()
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
        } catch {
            // Session folders the engine found misplaced keep the list from reading; the app asks
            // about them (MisplacedSessionsSheet), so the engine's own words would only repeat it.
            if NodeEngine.shared.recovery?.misplacedSessions?.isEmpty ?? true {
                showToast(error.localizedDescription, tone: .warning)
            }
        }
        listSyncTask?.cancel()
        syncListed()
        await loadMissingTitles()
    }

    /// One change to the list, from an engine event or from this client.
    fileprivate enum ListChange {
        /// `api-session/added`: the engine's summary of a session it attached (a new one, one
        /// opened, its Agent coming or going).
        case upsert(SessionSummary)
        /// A session this client just made, before the engine says more of it.
        case placeholder(SessionSummary)
        case remove(String)
        case status(String, running: Bool, agentAvailable: Bool)
        /// A message from the person (`api-session/activity`): the list's order follows these.
        case activity(String, Date)
        /// Sent to, or found to be past blank: it shows in the list from now on.
        case engaged(String)
        case title(String, String)

        var sessionId: String {
            switch self {
            case .upsert(let summary), .placeholder(let summary): summary.id
            case .remove(let id), .status(let id, _, _), .activity(let id, _), .engaged(let id), .title(let id, _): id
            }
        }

        /// The web's `applyMutation`.
        func apply(to list: inout [String: SessionSummary]) {
            switch self {
            case .upsert(let summary), .placeholder(let summary):
                guard var existing = list[summary.id] else {
                    list[summary.id] = summary
                    return
                }
                // Blank only lowers: a late `added` from before the first send never hides the row again.
                existing.blank = existing.blank && summary.blank
                if case .upsert = self {
                    existing.agentAvailable = summary.agentAvailable
                    existing.running = summary.running
                    existing.migrationRequired = summary.migrationRequired
                    if summary.title?.isEmpty == false { existing.title = summary.title }
                    if !summary.projections.isNull { existing.projections = summary.projections }
                }
                if existing.cwd == nil { existing.cwd = summary.cwd }
                if existing.parentId == nil { existing.parentId = summary.parentId }
                if !existing.isSubagent { existing.isSubagent = summary.isSubagent }
                list[summary.id] = existing
            case .remove(let id):
                list[id] = nil
            case .status(let id, let running, let agentAvailable):
                guard var summary = list[id] else { return }
                summary.running = running
                summary.agentAvailable = agentAvailable
                // Running shows the row; it does not make it durable history.
                if running { summary.blank = false }
                list[id] = summary
            case .activity(let id, let time):
                if let summary = list[id], time > summary.updatedAt { list[id]?.updatedAt = time }
            case .engaged(let id):
                if list[id]?.blank == true { list[id]?.blank = false }
            case .title(let id, let title):
                list[id]?.title = title
            }
        }
    }

    /// Apply one change now, and keep it for the full read that is out, if one is.
    private func record(_ change: ListChange) {
        changesDuringRead?.append(change)
        var next = sessions
        change.apply(to: &next)
        guard next != sessions else { return }
        let id = change.sessionId
        if let old = sessions[id]?.running, let running = next[id]?.running, old != running {
            observeRunning(id, from: old, to: running)
        }
        if next[id] == nil { completionUnread.remove(id) }
        sessions = next
        sessionsChanged()
    }

    /// What is derived from `sessions` whenever it changes.
    private func sessionsChanged() {
        let children = Dictionary(grouping: sessions.values.filter { $0.isSubagent && $0.parentId != nil }, by: { $0.parentId ?? "" })
            .mapValues { $0.sorted { $0.updatedAt < $1.updatedAt }.map(\.id) }
        if children != childSessions { childSessions = children }
        reportRunning()
    }

    /// The lists hear of an event's change a moment later, once what is animating into the open
    /// conversation is in place: a session starting or stopping lands among a turn's first frames.
    private func scheduleListSync() {
        listSyncTask?.cancel()
        listSyncTask = Task {
            try? await Task.sleep(for: .milliseconds(400))
            await arrivalLanded()
            guard !Task.isCancelled else { return }
            syncListed()
        }
    }

    /// Not before the workspaces' baseline: without it the lists cannot leave out what is archived,
    /// put what is pinned first or group by workspace, and showed all of it for a moment (#599). It
    /// comes first as a rule (`connect`); an engine that cannot list its workspaces (misplaced
    /// session folders) cannot list its sessions either.
    private func syncListed() {
        guard workspacesRead else {
            LaunchTrace.log("session list held for the workspaces")
            return
        }
        if listed != sessions { listed = sessions }
    }

    // MARK: List changes from the engine and from this client

    /// Conversations deleted for good (`SessionDeletion`): their rows go now, with their
    /// subagents', whatever the engine says of them next, and so do their drafts.
    func forgetDeleted(_ ids: Set<String>) {
        guard !ids.isEmpty else { return }
        var gone = ids
        while true {
            let more = Set(sessions.values.filter { $0.isSubagent && gone.contains($0.parentId ?? "") }.map(\.id)).subtracting(gone)
            if more.isEmpty { break }
            gone.formUnion(more)
        }
        for id in gone {
            record(.remove(id))
            DraftStore.shared.write(nil, for: id)
        }
        localSessions.forget(gone)
        deleted.formUnion(gone)
        syncListed()
    }

    private func handleListEvent(_ event: String, _ args: [JSON]) {
        switch event {
        case "api-session/added":
            guard let summary = args.first, !summary.isNull, summary["sessionId"].string != nil else { return }
            var added = SessionSummary(summary)
            if let running = runningStatus[added.id] { added.running = running }
            record(.upsert(added))
        case "api-session/removed":
            guard let id = args.first?.string, let summary = sessions[id] else { return }
            // A subagent's session stays on as part of its parent's history. One still in a
            // workspace is still on disk: its Agent let go of it, which is no reason to drop the row.
            if summary.isSubagent || workspaces.contains(where: { $0.sessionIds.contains(id) }) {
                runningStatus[id] = false
                record(.status(id, running: false, agentAvailable: false))
            } else {
                record(.remove(id))
            }
        case "api-session/activity":
            guard let id = args.first?.string, let time = args.dropFirst().first?.double else { return }
            record(.activity(id, Date(timeIntervalSince1970: time / 1000)))
        default:
            return
        }
        scheduleListSync()
    }

    /// The first message went out from here: the row shows before the engine says so.
    func noteEngaged(_ id: String) {
        guard sessions[id]?.blank == true else { return }
        record(.engaged(id))
        scheduleListSync()
    }

    /// A session this client made (`session/create`, `session/fork`), in the list at once.
    func notePlaceholder(_ id: String, cwd: String? = nil, title: String? = nil) {
        guard !id.isEmpty else { return }
        var summary = SessionSummary(placeholder: id)
        summary.cwd = cwd
        record(.placeholder(summary))
        if let title { record(.title(id, title)) }
        syncListed()
    }

    /// `session/rename` succeeded: the title it settled on, without reading the list again.
    func noteRenamed(_ id: String, to title: String) {
        record(.title(id, title))
        setControl(id, "title", .string(title))
        syncListed()
    }

    /// `sessionListMetadata` from a session's projections says whether it is past blank; the list's
    /// own flag can be stale (the web lets the projection win the same way).
    private func noteListMetadata(_ id: String, _ metadata: JSON?) {
        guard let metadata, metadata["blank"].bool == false, sessions[id]?.blank == true else { return }
        record(.engaged(id))
        scheduleListSync()
    }

    /// Read one session's projections; no Agent is resumed.
    @discardableResult
    func refreshProjections(of id: String) async -> Bool {
        guard let value = try? await client.call("session/projections", ["request": ["sessionId": .string(id)]]) else { return false }
        projectionCache[id] = value["values"]
        return true
    }

    /// A turn that ends while its session is not open leaves a completion reminder (`ui-session`).
    /// A Bot's chat or a group on screen is open too: beside the Bot list, the reminder would
    /// show on the row of the chat being read.
    private func observeRunning(_ id: String, from old: Bool, to running: Bool) {
        if running { completionUnread.remove(id) }
        else if old && id != currentSession && id != botTeam.visibleSession { completionUnread.insert(id) }
    }

    /// One shared `schedule/catalog` read for the drawer and settings counts, the row clock
    /// marks and the header reminder button; re-read on `schedule/changed` and on every connection.
    private func followScheduleCatalog() {
        scheduleTask?.cancel()
        scheduleTask = Task {
            var seen = -1
            while !Task.isCancelled {
                let revision = revision("schedule/changed")
                if revision != seen {
                    if let value = try? await client.call("schedule/catalog") {
                        seen = revision
                        scheduleCatalog = value.array
                        scheduleCount = value.array.count
                        reportRunning()
                    } else {
                        try? await Task.sleep(for: .seconds(5))
                    }
                }
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
    }

    /// Every session's live background jobs (`/api/ios-jobs`, engine/plugins/ios-jobs): the
    /// engine answers when the set changes, so this loop hears a dev server start or stop
    /// even in a session nobody has open.
    private func followJobs() {
        jobsTask?.cancel()
        jobsTask = Task {
            var revision: Int?
            while !Task.isCancelled {
                var components = URLComponents(url: client.origin.appendingPathComponent("api/ios-jobs"), resolvingAgainstBaseURL: false)!
                if let revision { components.queryItems = [URLQueryItem(name: "after", value: String(revision))] }
                var request = client.request(components.url!)
                request.timeoutInterval = 60
                do {
                    let (data, _) = try await client.session.data(for: request)
                    let value = try JSONDecoder().decode(JSON.self, from: data)
                    revision = value["revision"].int
                    let jobs = value["jobs"].array.map(JobRow.init)
                    if jobs != liveJobs {
                        liveJobs = jobs
                        reportRunning()
                    }
                } catch {
                    if Task.isCancelled { return }
                    revision = nil
                    try? await Task.sleep(for: .seconds(5))
                }
            }
        }
    }

    /// A chat app connected, switched off or removed (Bot settings → 聊天软件) changes what keeps
    /// the app alive; the Bot team's state is followed for it.
    /// iOS 16：替代 withObservationTracking 的订阅句柄。
    private var chatAppsObservation: AnyCancellable?
    private var miniAppBackgroundObservation: AnyCancellable?

    private func followChatApps() {
        chatAppsObservation = dshWillChange { [weak self] in
            Task { @MainActor in self?.followChatApps() }
        }
        let ids = chatAppLinks.map(\.id)
        guard ids != chatAppIds else { return }
        chatAppIds = ids
        reportRunning()
    }

    /// A Mini App's background script started or stopped changes what keeps the app alive.
    private func followMiniAppBackground() {
        miniAppBackgroundObservation = MiniAppBackground.shared.dshWillChange { [weak self] in
            Task { @MainActor in
                self?.followMiniAppBackground()
                self?.reportRunning()
            }
        }
    }

    /// The work the 活动 tab lists changed: the background keeper hears it (BackgroundWork.swift).
    private func reportRunning() {
        let running = sessions.values.filter(\.running)
        // 我的应用: an app the agent changed is published once its turn is over.
        let busy = !running.isEmpty
        if MiniAppPublisher.agentBusy != busy {
            MiniAppPublisher.agentBusy = busy
            if !busy { MiniAppStore.shared.refreshInBackground() }
        }
        BackgroundKeeper.shared.update(running: runningWork.map(\.title), keepAlive: keepsAppAlive)
    }

    /// Rows without cached projections carry no title; read them once (no agent is resumed).
    private func loadMissingTitles() async {
        let missing = sessions.values.filter { $0.title == nil && !$0.blank && !$0.isSubagent && control($0.id, "title") == nil }.map(\.id)
        guard !missing.isEmpty else { return }
        let client = self.client
        let titles = await withTaskGroup(of: (String, String?).self) { group in
            for id in missing {
                group.addTask {
                    let value = try? await client.call("session/projections", ["request": ["sessionId": .string(id)]])
                    return (id, value?["values"]["title"].string)
                }
            }
            var result: [String: String] = [:]
            for await (id, title) in group { if let title { result[id] = title } }
            return result
        }
        for (id, title) in titles { sessions[id]?.title = title }
        syncListed()
    }

    /// A full read soon, for a session the events named that the list does not have; requests in a
    /// burst share one.
    private func scheduleRefresh() {
        refreshTask?.cancel()
        refreshTask = Task {
            try? await Task.sleep(for: .milliseconds(400))
            await arrivalLanded()
            guard !Task.isCancelled else { return }
            await refreshSessions()
        }
    }

    private func followWorkspaces() {
        workspaceTask?.cancel()
        workspaceTask = Task {
            while !Task.isCancelled {
                do {
                    for try await frame in mux.open("workspace/follow", [:]) {
                        apply(frame)
                    }
                } catch {
                    if Task.isCancelled { return }
                }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func apply(_ frame: JSON) {
        switch frame["type"].string {
        case "baseline", "replace":
            allWorkspaces = frame["value"]["items"].array.map(Workspace.init)
            let before = archived
            archived = Set(frame["value"]["archivedSessionIds"].array.compactMap(\.string))
            BrowserModel.releasePages(of: archived.subtracting(before))
            pinned = frame["value"]["pinnedSessionIds"].array.compactMap(\.string)
            if !workspacesRead {
                workspacesRead = true
                syncListed()
            }
        case "upsert":
            let workspace = Workspace(frame["workspace"])
            if let index = allWorkspaces.firstIndex(where: { $0.id == workspace.id }) { allWorkspaces[index] = workspace }
            else { allWorkspaces.append(workspace) }
        case "remove":
            allWorkspaces.removeAll { $0.id == frame["workspaceId"].string }
        case "order":
            let order = frame["workspaceIds"].array.compactMap(\.string)
            allWorkspaces.sort { (order.firstIndex(of: $0.id) ?? .max) < (order.firstIndex(of: $1.id) ?? .max) }
        case "archived":
            let before = archived
            archived = Set(frame["archivedSessionIds"].array.compactMap(\.string))
            // Wherever it was archived from (here, the web, an agent), its browser lets its pages go.
            BrowserModel.releasePages(of: archived.subtracting(before))
        case "pinned":
            pinned = frame["pinnedSessionIds"].array.compactMap(\.string)
        default:
            break
        }
    }

    /// Per-session projections for every visible session: a baseline, then the keys each event changed.
    private func followControl() {
        controlTask?.cancel()
        controlTask = Task {
            while !Task.isCancelled {
                do {
                    for try await frame in mux.open("session/control", [:]) {
                        await arrivalLanded()
                        switch frame["type"].string {
                        case "baseline":
                            let projections = frame["value"]["projections"].object.mapValues { $0["values"].object }
                            // What the baseline no longer has goes back to unknown.
                            for (id, held) in controlValues {
                                for key in held.keys where projections[id]?[key] == nil { setControl(id, key, nil) }
                            }
                            for (id, values) in projections {
                                for (key, value) in values { setControl(id, key, value) }
                                noteListMetadata(id, values["sessionListMetadata"])
                            }
                        case "projection":
                            // One frame per committed event, with every key it changed: `changes: [{key, val}]`.
                            if let id = frame["sessionId"].string {
                                for change in frame["changes"].array {
                                    guard let key = change["key"].string else { continue }
                                    setControl(id, key, change["val"])
                                    if key == "sessionListMetadata" { noteListMetadata(id, change["val"]) }
                                }
                            }
                        default:
                            break
                        }
                    }
                } catch {
                    if Task.isCancelled { return }
                }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    // MARK: Host → client interactions

    /// The engine asks connected clients to answer interactions (tool approval…)
    /// over `$events`; an interaction this client does not handle is passed on.
    private func followRemoteEvents() {
        eventsTask?.cancel()
        eventsTask = Task {
            var attempt = 0
            while !Task.isCancelled {
                do {
                    for try await frame in mux.open("$events", [:]) {
                        if frame["type"].string == "ready" { attempt = 0 }
                        await arrivalLanded()
                        await handleRemoteEvent(frame)
                    }
                } catch {
                    if Task.isCancelled { return }
                }
                eventsClientId = nil
                if connected { LaunchTrace.log("engine connection lost") }
                connected = false
                approvals = [:]
                questionRequests = [:]
                runningStatus = [:]
                // The web client's backoff: caps 0.5, 1, 2, 4, 8, 10 s, 50–100 % jitter.
                let cap = min(10, 0.5 * pow(2, Double(attempt)))
                attempt += 1
                try? await Task.sleep(for: .seconds(cap * Double.random(in: 0.5...1)))
            }
        }
    }

    private func handleRemoteEvent(_ frame: JSON) async {
        switch frame["type"].string {
        case "ready":
            let reconnect = eventsClientId == nil && generation > 0
            eventsClientId = frame["clientId"].string
            LaunchTrace.log("engine connected\(reconnect ? " again" : "")")
            connected = true
            generation += 1
            // Read before any page asks: a conversation opened now names its model in its first frame.
            Task { await ModelCatalog.shared.load(app: self) }
            // The engine learns whether to count what the agent does (a fresh one does not know yet).
            Task { await Telemetry.shared.engineConnected() }
            if reconnect { await refreshSessions() }
            await cordis.refresh(app: self)
        case "waterfall":
            guard let eventId = frame["eventId"].string else { return }
            let agentId = frame["agentId"].string ?? ""
            if frame["event"].string == "approval/request" {
                let request = frame["request"]
                let pending = PendingApproval(
                    id: eventId,
                    toolName: request["toolName"].string ?? "tool",
                    callId: request["callId"].string,
                    reason: localized(request["displayReason"]) ?? request["reason"].string
                )
                approvals[agentId, default: []].append(pending)
            } else if frame["event"].string == "user-questions/request" {
                questionRequests[agentId, default: []].append(QuestionRequest(eventId: eventId, request: frame["request"]))
            } else {
                await respond(eventId, outcome: ["kind": "next"])
            }
        case "emit" where frame["event"].string == "api-session/status":
            eventCount("api-session/status").value += 1
            let args = frame["args"].array
            guard let id = args.first?.string, let running = args.dropFirst().first?.bool else { return }
            runningStatus[id] = running
            if sessions[id] != nil {
                record(.status(id, running: running, agentAvailable: true))
                // The lists hear of it a moment later (`listed`).
                scheduleListSync()
            } else if unknownAsked.insert(id).inserted {
                scheduleRefresh()
            }
        case "emit" where frame["event"].string?.hasPrefix("api-session/") == true:
            let event = frame["event"].string ?? ""
            eventCount(event).value += 1
            let args = frame["args"].array
            handleListEvent(event, args)
            for listener in listeners.values { listener(event, args) }
        case "emit" where frame["event"].string?.hasPrefix("deepseek-account/") == true:
            account.handle(event: frame["event"].string ?? "")
        case "emit":
            let event = frame["event"].string ?? ""
            eventCount(event).value += 1
            let args = frame["args"].array
            for listener in listeners.values { listener(event, args) }
        case "cancel":
            let eventId = frame["eventId"].string
            for key in approvals.keys { approvals[key]?.removeAll { $0.id == eventId } }
            for key in questionRequests.keys { questionRequests[key]?.removeAll { $0.eventId == eventId } }
        default:
            break
        }
    }

    /// Answer a tool approval: `allowed-once` or `rejected`.
    func answerApproval(_ approval: PendingApproval, session: String, allow: Bool) async {
        approvals[session]?.removeAll { $0.id == approval.id }
        await respond(approval.id, outcome: ["kind": "result", "value": .string(allow ? "allowed-once" : "rejected")])
    }

    /// Settle a held question: `{kind:"result", value}`, `{kind:"rejected", error}` or `{kind:"next"}`.
    /// False when it did not arrive: the request stays held, so the answer can be sent again.
    @discardableResult
    func settleQuestion(_ eventId: String, session: String, outcome: JSON) async -> Bool {
        guard await respond(eventId, outcome: outcome, reportFailure: false) else { return false }
        questionRequests[session]?.removeAll { $0.eventId == eventId }
        return true
    }

    @discardableResult
    private func respond(_ eventId: String, outcome: JSON, reportFailure: Bool = true) async -> Bool {
        guard let clientId = eventsClientId else { return false }
        do {
            try await client.call("$events/result", ["clientId": .string(clientId), "eventId": .string(eventId), "outcome": outcome])
            return true
        } catch {
            if reportFailure { showToast(error.localizedDescription, tone: .warning) }
            return false
        }
    }

    // MARK: Session and workspace actions

    /// A new conversation in `workspace`; a blank session already there is reused
    /// (the engine hands it back while it is still blank), so opening "new" twice adds nothing.
    /// `agentPreset` binds the new session to a preset; only a blank session already on it is reused.
    /// Without one, a blank left on the chat mode (`ChatModeSwitch`) is not: the new one opens on Agent.
    ///
    /// As the web does, the new session goes into `sessions` as soon as the engine names it, and a
    /// second ask for the same workspace and preset while the first is out waits for it instead of
    /// making another (`connecting` in the web's navigation). A busy engine answers late or not at
    /// all; past `createDeadline` it is an error to show, not a tap that did nothing.
    func createSession(in workspace: Workspace, agentPreset: String? = nil) async throws -> String {
        if let pending = creating[workspace.id], pending.agentPreset == agentPreset {
            return try await pending.task.value
        }
        let token = UUID()
        let task = Task { try await makeSession(in: workspace, agentPreset: agentPreset) }
        creating[workspace.id] = (token, agentPreset, task)
        defer { if creating[workspace.id]?.token == token { creating[workspace.id] = nil } }
        return try await task.value
    }

    /// New conversations on their way, by workspace.
    private var creating: [String: (token: UUID, agentPreset: String?, task: Task<String, Error>)] = [:]

    private func makeSession(in workspace: Workspace, agentPreset: String?) async throws -> String {
        var request: [String: JSON] = ["workspaceId": .string(workspace.id)]
        // The web's choice of a blank one to hand the engine: in this workspace, at its folder, not
        // archived, and on the preset asked for when the list knows the one it is on.
        let reusable = workspace.sessionIds.first { id in
            guard let summary = sessions[id], summary.blank, !archived.contains(id),
                  (summary.cwd ?? workspace.path) == workspace.path else { return false }
            guard let agentPreset else { return presetId(of: id) != AgentPresetCatalog.chat }
            guard let listed = presetId(of: id) else { return true }
            return listed == agentPreset
        }
        if let reusable { request["sessionId"] = .string(reusable) }
        if let agentPreset { request["agentPreset"] = .string(agentPreset) }
        let client = self.client, arguments: JSON = ["request": .object(request)]
        let value = try await withThrowingTaskGroup(of: JSON.self) { group in
            group.addTask {
                #if DEBUG
                // `-dshCreateDelay 8`: the engine answers eight seconds late, to see the wait.
                let delay = UserDefaults.standard.double(forKey: "dshCreateDelay")
                if delay > 0 { try await Task.sleep(for: .seconds(delay)) }
                #endif
                return try await client.call("session/create", arguments)
            }
            group.addTask {
                try await Task.sleep(for: Self.createDeadline)
                throw EngineError(code: "TIMEOUT", message: String(localized: "引擎正忙，没有及时回应"), detail: .null)
            }
            defer { group.cancelAll() }
            return try await group.next()!
        }
        let id = value["sessionId"].string ?? ""
        notePlaceholder(id, cwd: workspace.path)
        // The engine would not take the blank one named: the list thought it blank, and it is not
        // (it has been written to since). Its projections say what it is now (the web's `createNamed`).
        if let reusable, reusable != id {
            Task {
                guard await refreshProjections(of: reusable) else { return }
                let values = projectionCache[reusable] ?? .null
                if let title = values["title"].string, !title.isEmpty { record(.title(reusable, title)) }
                noteListMetadata(reusable, values["sessionListMetadata"])
            }
        }
        return id
    }

    /// How long a new conversation waits for the engine. Long enough for one that is still
    /// loading its plugins after a restart, which is when it is slowest to answer.
    private static var createDeadline: Duration {
        #if DEBUG
        // `-dshCreateDeadline 5`: give up after five seconds, to see the failure.
        let seconds = UserDefaults.standard.double(forKey: "dshCreateDeadline")
        if seconds > 0 { return .seconds(seconds) }
        #endif
        return .seconds(30)
    }

    /// A `{en, zh?…}` display string in the reader's language (plain strings pass through).
    func localized(_ value: JSON) -> String? {
        if let string = value.string { return string }
        let object = value.object
        guard !object.isEmpty else { return nil }
        if AppLanguage.isChinese, let zh = AppLanguage.chinese(in: object) { return zh }
        return object[AppLanguage.primary]?.string ?? object["en"]?.string ?? object[""]?.string ?? object.values.first?.string
    }

    /// Run a small action; a failure is a warning toast with the engine's message
    /// (`lastError`, the alert, is for failures that leave the app unusable).
    @discardableResult
    func perform(_ action: @escaping () async throws -> JSON) async -> Bool {
        do { _ = try await action(); return true } catch {
            showToast(error.localizedDescription, tone: .warning)
            return false
        }
    }
}

/// A value observed by itself, for state that is kept per key: the views that read one key are
/// redrawn when it changes, and no others. Equatable, so that writing an equal value redraws
/// nothing (the observation macro compares before it notifies).
final class Tracked<Value: Equatable>: ObservableObject  {
    @Published var value: Value
    init(_ value: Value) { self.value = value }
}


// MARK: - iOS 16 环境兼容（@Environment(AppModel.self) 仅 iOS 17+）

private struct DshAppModelEnvironmentKey: EnvironmentKey {
    static let defaultValue: AppModel? = nil
}

extension EnvironmentValues {
    /// 可选地取当前 AppModel（未注入时为 nil），替代 iOS 17 的 `@Environment(AppModel.self)`。
    var dshAppModel: AppModel? {
        get { self[DshAppModelEnvironmentKey.self] }
        set { self[DshAppModelEnvironmentKey.self] = newValue }
    }
}

extension View {
    /// 注入 AppModel：同时写入 EnvironmentObject 与可选环境键。
    @ViewBuilder
    func dshAppEnvironment(_ app: AppModel?) -> some View {
        if let app {
            self.environmentObject(app).environment(\.dshAppModel, app)
        } else {
            self
        }
    }
}
