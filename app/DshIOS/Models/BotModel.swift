import Foundation
import SwiftUI
import Combine

/// One Bot of the team, as ds-bot's `state` lists it.
struct BotInfo: Identifiable, Hashable {
    let json: JSON
    var id: String { json["id"].string ?? "" }
    var name: String { json["name"].string ?? "" }
    var role: String { json["role"].string ?? "" }
    /// The Bot's own chat, current part.
    var sessionId: String { json["sessionId"].string ?? "" }
    /// Earlier parts of its own chat.
    var parts: [String] { json["parts"].array.compactMap(\.string) }
    /// Every Session of its own chat: the current part and the earlier ones. Parts a Bot opened
    /// while busy (ds-bot before 0.4) are earlier parts since ds-bot folded them in.
    var chatSessions: [String] { ([sessionId] + parts).filter { !$0.isEmpty } }
    /// The current part was started clean (no handoff): its earlier parts are not drawn above
    /// it but opened from the chat's menu, as ds-bot's web does (`followsCleanPart`).
    var followsCleanPart: Bool { BotInfo.followsCleanPart(parts: parts, clean: json["cleanParts"]) }
    var colorKey: String? { json["color"].string }
    /// Holds its greeting until the user picks a model (web: the model picker).
    var waiting: Bool { json["waiting"].bool ?? false }
    var instructions: String { json["instructions"].string ?? "" }
    /// The model it was given (`provider/model`); nil: none picked, it cannot run.
    var model: String? { json["model"].string }
    /// The model it last ran on, which differs while the chosen one is not served.
    var runningModel: String? { json["appliedModel"].string ?? model }
    /// Its thinking level; nil: the model's default.
    var effort: String? { json["effort"].string }
    /// Its permission preset; nil: DSH's default.
    var permission: String? { json["permission"].string }
    /// A picture of its own (a data URL), drawn instead of its initial.
    var avatarImage: String? { json["avatar"]["image"].string }
    /// Its last turn failed for a reason the user can fix (`{code, …}`).
    var blocked: JSON? { json["blocked"].nonNull }
    /// The failed last turn of its current part, as ds-bot recorded it (`{turn, code, message, …}`);
    /// gone once a turn there completes.
    var failure: JSON? { json["failures"][sessionId].nonNull }
    var pinned: Bool { json["pinned"].bool ?? false }
    var hidden: Bool { json["hidden"].bool ?? false }
    /// When the last line of its own chat landed, as `state` last listed it. A newer one rides
    /// on `live.botTails` without a new revision (`BotModel.activeAt`).
    var lastAt: Date? { BotInfo.date(json["lastAt"]) }
    /// Capabilities given to it always on (names from the team's library).
    var capabilities: [String] { json["capabilities"].array.compactMap(\.string) }
    /// Capabilities it has in its catalog: listed to the model, loaded when it asks (`use_pack`).
    var packs: [String] { json["packs"].array.compactMap(\.string) }
    /// Its own working folder; nil: the team workspace.
    var workDir: String? { json["workDir"].string }
    /// More folders it works in, as real paths: writes there by file tools are approved for it.
    var extraDirs: [String] { json["extraDirs"].array.compactMap(\.string) }
    /// The Agent preset its Sessions start from; nil: DS Bot's default.
    var agentPreset: String? { json["agentPreset"].string }
    /// It runs on a local agent CLI (desktop only), which has no preset or extra folders of its own.
    var onLocalAgent: Bool { json["engine"].string.map { !$0.isEmpty && $0 != "model" } ?? false }
    /// The Session of its current part is gone from DSH's store (`recover-session` makes a new one).
    var sessionMissing: Bool { json["sessionMissing"].string.map { !$0.isEmpty } ?? false }
    var isPrivate: Bool { json["private"].bool == true }

    /// A ds-bot time (epoch milliseconds); nil when absent or zero.
    static func date(_ value: JSON) -> Date? {
        guard let ms = value.double, ms > 0 else { return nil }
        return Date(timeIntervalSince1970: ms / 1000)
    }

    /// ds-bot lists in `cleanParts` the earlier parts a clean part followed; the current part
    /// is one when the part before it is listed.
    static func followsCleanPart(parts: [String], clean: JSON) -> Bool {
        guard let last = parts.last else { return false }
        return clean.array.contains { $0.string == last }
    }
}

/// One group chat.
/// A row of the Bot page's list: a Bot's chat or a group, listed together.
enum BotListEntry: Identifiable {
    case bot(BotInfo), room(RoomInfo)

    var id: String {
        switch self {
        case .bot(let bot): "bot:\(bot.id)"
        case .room(let room): "room:\(room.id)"
        }
    }
    var pinned: Bool {
        switch self {
        case .bot(let bot): bot.pinned
        case .room(let room): room.pinned
        }
    }
    var sessionId: String {
        switch self {
        case .bot(let bot): bot.sessionId
        case .room(let room): room.sessionId
        }
    }
    var lastAt: Date? {
        switch self {
        case .bot(let bot): bot.lastAt
        case .room(let room): room.lastAt
        }
    }
}

struct RoomInfo: Identifiable, Hashable {
    let json: JSON
    var id: String { json["id"].string ?? "" }
    var name: String { json["name"].string ?? "" }
    var members: [String] { json["members"].array.compactMap { $0.string ?? $0["id"].string } }
    /// The group's own Session, current part.
    var sessionId: String { json["sessionId"].string ?? "" }
    /// Every Session the group runs: its own earlier parts and the members' hidden ones.
    var sessions: [String] { json["parts"].array.compactMap(\.string) + json["ownParts"].array.compactMap(\.string) }
    /// Earlier parts of the group's own Session.
    var ownParts: [String] { json["ownParts"].array.compactMap(\.string) }
    /// As a Bot's (`BotInfo.followsCleanPart`).
    var followsCleanPart: Bool { BotInfo.followsCleanPart(parts: ownParts, clean: json["cleanParts"]) }
    /// The last line, `名字：内容` (the user's own lines bare).
    var preview: String? { json["preview"].string }
    /// When that last line landed.
    var lastAt: Date? { BotInfo.date(json["lastAt"]) }
    /// Its own name rather than one made from the members'.
    var named: Bool { json["named"].bool ?? false }
    /// The member who takes plain messages first; nil: none.
    var admin: String? { json["admin"].string }
    /// `admin`: plain messages go to the admin, who calls on others; `everyone`: every member replies in turn.
    var mode: String { admin == nil ? "everyone" : json["mode"].string ?? "admin" }
    /// What every member reads before it speaks.
    var notice: String { json["notice"].string ?? "" }
    /// A preset all members work with here, over their own.
    var permission: String? { json["permission"].string }
    var pinned: Bool { json["pinned"].bool ?? false }
    var hidden: Bool { json["hidden"].bool ?? false }
    /// A picture of its own (a data URL), drawn instead of its members.
    var avatarImage: String? { json["avatar"]["image"].string }
    /// Its own working folder; nil: each member works in its own.
    var workDir: String? { json["workDir"].string }
    /// More folders every member works in here.
    var extraDirs: [String] { json["extraDirs"].array.compactMap(\.string) }
}

/// What the session list needs of the Bot team: its workspace and every Session it runs (the Bots'
/// chats, the groups' and their members'). Kept across launches for the time before ds-bot answers
/// (`BotModel.awaitedTeam`), in a file of its own: writing UserDefaults would redraw every view
/// that reads it.
struct KnownTeam: Codable, Equatable {
    var workspaceId: String?
    var sessionIds: Set<String> = []

    /// Where ds-bot makes the team's workspace, unless the user moves it.
    static let defaultFolder = "/.dsh/bot/workspace"

    init(workspaceId: String? = nil, sessionIds: Set<String> = []) {
        self.workspaceId = workspaceId
        self.sessionIds = sessionIds
    }

    /// From ds-bot's `state`.
    init(_ team: JSON) {
        var ids = Set<String>()
        for bot in team["bots"].array.map(BotInfo.init) { ids.formUnion(bot.chatSessions) }
        for room in team["rooms"].array.map(RoomInfo.init) { ids.insert(room.sessionId); ids.formUnion(room.sessions) }
        ids.remove("")
        self.init(workspaceId: team["workspaceId"].string, sessionIds: ids)
    }

    private static let file = EnginePaths.data.appendingPathComponent("bot-team.json")
    private static let queue = DispatchQueue(label: "bot-team")

    static func load() -> KnownTeam? {
        (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(KnownTeam.self, from: $0) }
    }

    func save() {
        guard let data = try? JSONEncoder().encode(self) else { return }
        let file = Self.file
        Self.queue.async { try? data.write(to: file, options: .atomic) }
    }
}

/// The Bot feature: ds-bot's team behind native pages. The plugin's HTTP route
/// (`POST /api/bot` with `{endpoint, payload}`) answers `{ok, value}` or
/// `{ok:false, error}`; `GET /api/bot/feed` is a Server-Sent Events stream that says when
/// to read `state` again and carries each new entry of a Bot's own chat as it lands.
/// The app pins the plugin's version (`PluginPins`): these endpoints carry no version.
@MainActor
final class BotModel: ObservableObject  {
    static let package = "ds-bot"
    /// The open-source project behind the Bot feature, linked where it is credited.
    static let projectURL = URL(string: "https://github.com/Fei2411/DS-Bot")!
    /// DS Bot's website, linked from the line under each Bot's page.
    static let websiteURL = AppLinks.fromApp(URL(string: "https://dsbot.app/")!)

    enum Status: Equatable {
        /// Not known yet (the engine or the plugin list is still loading).
        case unknown
        case notInstalled
        /// Installed but switched off.
        case disabled
        /// Installed at a version the native pages were not built against.
        case wrongVersion(String)
        case ready
    }

    private unowned let app: AppModel
    /// The `state` view (bots, rooms, questions…), replaced on each new revision.
    @Published private(set) var team: JSON = .null
    /// What changes without a revision: `activity` (per Bot) and `work`.
    @Published private(set) var activity: [String: JSON] = [:]
    @Published private(set) var work: JSON = .null
    /// The other live fields: `connectors`, `capabilityStatuses`, `learning`, `imStatus`…
    @Published private(set) var live: [String: JSON] = [:]
    private static let liveKeys = ["connectors", "capabilityStatuses", "learning", "learningSettled", "memoryReviews", "imStatus", "imVia", "botTails", "inbox"]
    /// The route answered: the plugin is loaded in this engine.
    @Published private(set) var reachable = false
    /// The team has been read: which Sessions are the Bots' is known.
    var teamLoaded: Bool { reachable && !team.isNull }
    /// Replies being written, by Session: the text so far.
    @Published private(set) var writing: [String: String] = [:]
    /// Bumped whenever the feed (re)connects: what it missed is read again.
    @Published private(set) var feedGeneration = 0
    @Published private(set) var installing = false
    @Published var installError: String?
    /// The running rounds of the open group chat (`room-progress`): `{callId, replies, speaking}`.
    /// A round's call settles only once every member has spoken; these carry the replies so far.
    @Published private(set) var rounds: [JSON] = []
    /// The group whose rounds `rounds` follows.
    @Published private(set) var roundsRoom: String?
    /// The rows of group rounds read from the group's book (`group-rows`), by the round's call id:
    /// `{rows, open, active, speaking}`. `open` is the newest round, whose rows grow as the group
    /// goes on; `active` says its members are at work, `speaking` who is answering.
    @Published private(set) var relayRows: [String: JSON] = [:]
    /// The Fish Pocket service's refusals found in each group's member Sessions, by the group's id:
    /// when each came and what it said. A member's line in the group's book is one of them when it
    /// says the same at about the same time (the book keeps no more of the answer than its text).
    @Published private(set) var moderationMarks: [String: [ModerationMark]] = [:]
    /// Group rounds with a refused line, by the round's relay call id: their message from the user
    /// is hidden (`TimelineList`).
    @Published private(set) var moderatedRelays: Set<String> = []
    /// Open the scheduled tasks of the Bot or group whose chat asked (its ＋ tray).
    @Published var scheduleRequest: BotComposer?
    /// Open a side question on the Bot whose chat asked (its ＋ tray).
    @Published var sideChatRequest: String?
    /// Open the memory of the Bot whose chat asked (a "memory updated" line).
    @Published var memoryRequest: String?
    /// Show the Bot pages (the root view consumes it).
    @Published var openRequest: BotOpenRequest?
    /// Approvals already announced, so each rings once.
    private var announcedApprovals: Set<String> = []
    /// The chat on screen (a Bot's or a group's id), kept by the root view: what waits there
    /// needs no announcement.
    @Published var visibleChat: String?
    /// Its session: a turn that ends there is read as it lands.
    var visibleSession: String? {
        guard let visibleChat else { return nil }
        return bot(visibleChat)?.sessionId ?? room(visibleChat)?.sessionId
    }

    private var revision: Double?
    private var liveKey: String?
    private var followTask: Task<Void, Never>?
    private var refreshTask: Task<Void, Never>?
    private var listeners: [UUID: (String, JSON) -> Void] = [:]

    init(app: AppModel) {
        self.app = app
    }

    // MARK: Status

    var installedPackage: PluginPackage? {
        guard let package = app.plugins.package(Self.package), package.installed || package.availability != "missing" else { return nil }
        return package
    }

    var status: Status {
        if reachable {
            if let version = installedPackage?.version, let pinned = PluginPins.version(of: Self.package), version != pinned { return .wrongVersion(version) }
            return .ready
        }
        guard app.plugins.status == .ready else { return .unknown }
        guard let package = installedPackage else { return .notInstalled }
        if !package.enabled { return .disabled }
        if let version = package.version, let pinned = PluginPins.version(of: Self.package), version != pinned { return .wrongVersion(version) }
        // Enabled but not answering yet: loading, or restarting the engine.
        return .unknown
    }

    // MARK: Team

    var bots: [BotInfo] { team["bots"].array.map(BotInfo.init) }
    var rooms: [RoomInfo] { team["rooms"].array.map(RoomInfo.init) }
    var mainBotId: String? { team["mainBotId"].string }
    var mainBot: BotInfo? { bots.first { $0.id == mainBotId } ?? bots.first }
    func bot(_ id: String) -> BotInfo? { bots.first { $0.id == id } }
    /// The Bot whose own chat `sessionId` is, any part of it (`chatSessions`).
    func botOwning(_ sessionId: String) -> BotInfo? {
        guard !sessionId.isEmpty else { return nil }
        return bots.first { $0.chatSessions.contains(sessionId) }
    }

    /// Make a Bot's chat Session again when the engine has none under its id. DSH writes a new
    /// Session out with its first event; an engine stopped before then (the app killed just as the
    /// Bot was made) loses it, while ds-bot has saved the Bot already, and its chat then fails for
    /// good with `session/not-found`. It held nothing, so it is made again, empty, under the same id
    /// and where ds-bot makes it (the Bot's folder, or the team workspace), and ds-bot finds it as
    /// before. The name is its first event: that writes it out, so it does not go the same way.
    /// Unlike a lost blank conversation (SessionModel.replaceLostBlank) it cannot be another one in
    /// its place: the Bot's id is its chat's. Once a launch per Session. True when it is back.
    func restoreChat(_ sessionId: String) async -> Bool {
        guard let bot = botOwning(sessionId), restoredChats.insert(sessionId).inserted else { return false }
        var request: [String: JSON] = ["sessionId": .string(sessionId)]
        if let dir = bot.workDir {
            request["cwd"] = .string(dir)
        } else if let workspace = teamWorkspaceId {
            request["workspaceId"] = .string(workspace)
            // The workspace still lists the lost id and, taking it as checked already, would not take
            // the new Session in: its next write drops every member the engine has no Session for, the
            // new one with them, which then belongs to no workspace. Moving the id is such a write: the
            // workspace lets go of it, and takes the new Session in as a new member. Refused when it
            // has let go of it already, which does as well.
            _ = try? await app.client.call("workspace/insertSessionBefore", ["request": [
                "workspaceId": .string(workspace), "sessionId": .string(sessionId),
            ]])
        } else {
            return false
        }
        do {
            // ds-bot runs its Bots on the standard preset when there is one.
            let value: JSON
            do {
                value = try await app.client.call("session/create", ["request": .object(request.merging(["agentPreset": "standard"]) { $1 })])
            } catch let error as EngineError where error.code == "agent-preset/not-found" {
                value = try await app.client.call("session/create", ["request": .object(request)])
            }
            guard value["sessionId"].string == sessionId else { return false }
            _ = try? await app.client.call("session/rename", ["request": ["sessionId": .string(sessionId), "title": .string(bot.name)]])
            return true
        } catch {
            return false
        }
    }
    private var restoredChats: Set<String> = []
    /// The chat a Session of the team is shown in: its Bot's, or its group's (a member's Session
    /// there included). Nil for a Session the team does not run.
    func route(ofSession sessionId: String) -> BotRoute? {
        guard !sessionId.isEmpty else { return nil }
        if let bot = botOwning(sessionId) { return .bot(bot.id) }
        if let room = rooms.first(where: { $0.sessionId == sessionId || $0.sessions.contains(sessionId) }) { return .room(room.id) }
        return nil
    }
    /// The Bots that take the user's work first; the first is `mainBotId`.
    var mainBotIds: [String] { team["mainBotIds"].array.compactMap(\.string) }
    func isMain(_ bot: BotInfo) -> Bool { mainBotIds.contains(bot.id) }
    /// The group list's order: pinned first, then the most recently active.
    func listOrder(_ a: RoomInfo, _ b: RoomInfo) -> Bool { listOrder(.room(a), .room(b)) }
    /// The Bot list's order: pinned first, then the most recently active.
    func listOrder(_ a: BotInfo, _ b: BotInfo) -> Bool { listOrder(.bot(a), .bot(b)) }
    /// The Bot page's one list, Bots and groups together in the same order: pinned first, then
    /// the most recently active, whichever kind it is. A main Bot has no place of its own.
    func listOrder(_ a: BotListEntry, _ b: BotListEntry) -> Bool {
        if a.pinned != b.pinned { return a.pinned }
        return (activeAt(a) ?? .distantPast) > (activeAt(b) ?? .distantPast)
    }
    /// When a Bot's chat or a group last moved, as ds-bot's own list reckons it: the later of
    /// the current part's `updatedAt` (DSH's last prompt, which a reply after 重试 does not move)
    /// and the last line ds-bot recorded. A Bot's newest one is in `live.botTails`, which
    /// changes without a new revision of `state`.
    func activeAt(_ entry: BotListEntry) -> Date? {
        var saved = entry.lastAt
        if case .bot(let bot) = entry, let tail = BotInfo.date((live["botTails"] ?? .null)[bot.id]["lastAt"]) { saved = tail }
        return [app.sessions[entry.sessionId]?.updatedAt, saved].compactMap { $0 }.max()
    }
    /// The models this DSH serves: `{ref, name, providerName, needsKey?}`, the Fish Pocket ones
    /// first (as in a conversation's picker); the others keep the team's order.
    var models: [JSON] {
        let all = team["models"].array
        let prefix = FishPocketAPI.provider + "/"
        return all.filter { $0["ref"].string?.hasPrefix(prefix) == true } + all.filter { $0["ref"].string?.hasPrefix(prefix) != true }
    }
    func modelName(_ ref: String?) -> String? {
        guard let ref else { return nil }
        return models.first { $0["ref"].string == ref }?["name"].string ?? ref
    }
    /// The name of the Bot's thinking level, from its model's levels when the team lists them.
    func effortName(of bot: BotInfo) -> String? {
        guard let effort = bot.effort else { return nil }
        let model = models.first { $0["ref"].string == bot.runningModel }
        return model?["reasoning"]["efforts"].array.first { $0["id"].string == effort }?["name"].string ?? effort
    }
    /// DSH's permission presets: `{value, name, description?}`; empty when this DSH has none.
    var permissionOptions: [JSON] { team["permissions"]["options"].array }
    var defaultPermission: String? { team["permissions"]["defaultPreset"].string }
    func permissionName(_ value: String?) -> String? {
        guard let value = value ?? defaultPermission else { return nil }
        return SettingsView.permissionName(permissionOptions.first { $0["value"].string == value } ?? ["value": .string(value)])
    }
    // MARK: Capabilities, connectors, secrets

    /// The team's library: `{name, kind:'mcp'|'skill'|'pack', description, transport?, url?, command?, approved?, items?, content?}`.
    var capabilities: [JSON] { team["capabilities"].array }
    /// A capability's state on a Bot: `ready`, `connecting`, `needs-approval` or `error` (with `error`).
    func capabilityStatus(_ name: String, of bot: BotInfo) -> JSON { live["capabilityStatuses"]?[bot.id][name] ?? .null }
    /// The connectors view: `{connectors:[Row], mail:{accounts, google, allowedRecipients, noDraftFor, pending?}}`.
    var connectors: [JSON] { live["connectors"]?["connectors"].array ?? [] }
    /// The Sessions that are Bot chats (each with its earlier parts) and those of group chats (the
    /// group's own and its members'): where the engine leaves things to DS Bot.
    var chatSessions: (bots: Set<String>, groups: Set<String>) {
        var bots = Set<String>()
        var groups = Set<String>()
        for bot in self.bots { bots.insert(bot.sessionId); bots.formUnion(bot.parts) }
        for room in rooms { groups.insert(room.sessionId); groups.formUnion(room.sessions) }
        bots.remove("")
        groups.remove("")
        return (bots, groups)
    }
    var mail: JSON { live["connectors"]?["mail"] ?? .null }
    func connector(_ id: String) -> JSON? { connectors.first { $0["id"].string == id } }
    /// `{name, purpose, scope:'all'|[botId], requestedBy, createdAt, updatedAt}`; values never leave the engine.
    var secrets: [JSON] { team["secrets"].array }
    /// A Bot's pending cards in its own chat.
    func secretRequests(of bot: BotInfo) -> [JSON] { team["secretRequests"][bot.id].array.filter { $0["status"].string == "pending" } }
    func connectorRequests(of bot: BotInfo) -> [JSON] { team["connectorRequests"][bot.id].array.filter { $0["status"].string == "pending" } }
    func mailRequests(of bot: BotInfo) -> [JSON] { team["mailRequests"][bot.id].array.filter { $0["status"].string == "pending" } }

    /// The connectors view comes back from every connector call; it is live data, so it is kept at once.
    func applyConnectors(_ value: JSON) {
        if value["connectors"].array.isEmpty && value["mail"].isNull { return }
        if live["connectors"] != value {
            live["connectors"] = value
            ConnectorsSync.shared.sync()
        }
    }

    /// The plugin's colour names (`colors`).
    var colorKeys: [String] { team["colors"].array.compactMap(\.string) }
    func room(_ id: String) -> RoomInfo? { rooms.first { $0.id == id } }
    /// A group's name. One the user never named is the plugin's list of who is in it, in
    /// English (`You, A, B`); it is made here from the members instead.
    func name(of room: RoomInfo) -> String {
        guard !room.named else { return room.name }
        let members = room.members.compactMap { bot($0)?.name }
        guard !members.isEmpty else { return room.name }
        return ([String(localized: "你")] + members).joined(separator: String(localized: "、"))
    }

    /// The team's workspace: its sessions are the Bots' and the groups', shown here, not in the drawer.
    /// Until the plugin answers, the one it had before (`awaitedTeam`).
    var teamWorkspaceId: String? {
        if reachable { return team["workspaceId"].string }
        return awaitingTeam ? awaitedTeam.workspaceId : nil
    }

    /// Every Session the team runs; the drawer leaves them out. Until the plugin answers, those it
    /// ran before (`awaitedTeam`).
    var teamSessionIds: Set<String> {
        if reachable { return KnownTeam(team).sessionIds }
        return awaitingTeam ? awaitedTeam.sessionIds : []
    }

    /// The team as it was last read, kept across launches (`KnownTeam`). The engine lists the
    /// Sessions long before ds-bot answers (ten seconds and more after a cold launch, and again after
    /// an engine restart): meanwhile the team is taken to be what it was, so its Sessions do not show
    /// in the session list, nor count on the 会话 tab, as a folder of ordinary conversations that
    /// would open as such. With none kept yet (the first launch of a version that keeps it), ds-bot's
    /// own folder stands in: the workspace it makes for the team, and what that holds.
    private var awaitedTeam: KnownTeam {
        if let knownTeam { return knownTeam }
        guard let folder = app.workspaces.first(where: { $0.path.hasSuffix(KnownTeam.defaultFolder) }) else { return KnownTeam() }
        return KnownTeam(workspaceId: folder.id, sessionIds: Set(folder.sessionIds))
    }
    private var knownTeam = KnownTeam.load()

    /// ds-bot is expected to answer: the plugin list is still being read, or the plugin is on and
    /// starting. Not once it is uninstalled or switched off, nor when it has kept silent too long to
    /// be starting (a plugin that failed to load is still on): the team's Sessions then show as
    /// conversations, as they do without it.
    private var awaitingTeam: Bool {
        switch status {
        case .notInstalled, .disabled: false
        case .unknown, .wrongVersion, .ready: !waitedOut
        }
    }
    /// ds-bot has not answered for `teamWait` since the engine connected or since it last answered.
    @Published private(set) var waitedOut = false
    private var silentSince: ContinuousClock.Instant?
    /// Far longer than ds-bot takes to load on a phone.
    private static let teamWait: Duration = .seconds(90)

    private func noteSilence() {
        guard !reachable else {
            silentSince = nil
            if waitedOut { waitedOut = false }
            return
        }
        let since = silentSince ?? .now
        silentSince = since
        if !waitedOut, ContinuousClock.now - since > Self.teamWait { waitedOut = true }
    }

    /// Keeps what the session list needs of a team just read.
    private func rememberTeam() {
        let now = KnownTeam(team)
        guard now != knownTeam else { return }
        knownTeam = now
        now.save()
    }

    /// What a Bot is up to (`activity`): `working`, `thinking`, `alert` (it waits for the user
    /// to allow a tool), `waiting` (it handed work on and waits for it to come back).
    enum Doing: Equatable {
        case idle, working, approval
        /// The Bots and groups it waits on, by name.
        case waiting([String])
    }

    func doing(_ botId: String) -> Doing {
        switch activity[botId]?.string {
        case nil, "idle": return .idle
        case "alert": return .approval
        case "waiting":
            let entry = work["waiting"][botId]
            let names = entry["bots"].array.compactMap { $0.string.flatMap(bot)?.name }
                + entry["rooms"].array.compactMap { $0.string.flatMap(room).map(name(of:)) }
            return .waiting(names)
        default: return .working
        }
    }

    /// The Bot is working: in its own chat or in a group.
    func isWorking(_ botId: String) -> Bool { doing(botId) == .working }

    /// A line for what the Bot is up to; nil while it is idle.
    func doingText(_ botId: String) -> String? {
        switch doing(botId) {
        case .idle: nil
        case .working: workPhrase(botId) ?? String(localized: "在干活")
        case .approval: String(localized: "等你批准")
        case .waiting(let names): names.isEmpty ? String(localized: "在等别的 Bot 回复") : String(localized: "在等\(names.joined(separator: "、"))回复")
        }
    }

    /// What the running call does, in the Bot's own words (`work.bots[id]`), when it said so.
    func workPhrase(_ botId: String) -> String? {
        let entry = work["bots"][botId]
        let own = (entry["said"].string ?? entry["note"].string)?.trimmingCharacters(in: CharacterSet(charactersIn: " .。…\n"))
        return own?.isEmpty == false ? own : nil
    }

    /// What waits on the user for this Bot, anywhere: approvals, cards, a model to pick, a repair,
    /// work it handed on or was handed that ds-bot paused. Not ds-bot's inbox (`inbox`): that also
    /// lists asks the app has nowhere to answer (in a group member's or a background task's
    /// Session), and a count nothing can clear stays forever.
    func pendingCount(of bot: BotInfo) -> Int {
        var count = 0
        if bot.waiting { count += 1 } else if bot.blocked != nil { count += 1 }
        if question(of: bot) != nil { count += 1 }
        if pendingView(of: bot) != nil { count += 1 }
        count += secretRequests(of: bot).count + connectorRequests(of: bot).count + mailRequests(of: bot).count
        count += work["approvals"].array.filter { $0["botId"].string == bot.id }.count
        count += live["learning"]?[bot.id].array.count ?? 0
        count += pausedWork(of: bot).count
        return count
    }

    /// Work handed between Bots that ds-bot paused for the user (`work.paused`): `{id, ref?, from?,
    /// to?, kind, reason, goal, question?, roomId?, at}`. A Bot's chat has what it handed on or was
    /// handed there; work handed within a group is the group's pause (`roomPaused`).
    func pausedWork(of bot: BotInfo) -> [JSON] {
        work["paused"].array.filter { $0["roomId"].string == nil && ($0["from"].string == bot.id || $0["to"].string == bot.id) }
    }

    /// The group's members stopped for the user: work handed within it paused, or the relay limit
    /// the group keeps (`idlePaused`). `resume-room-pause` takes both up again.
    func roomPaused(_ room: RoomInfo) -> Bool {
        room.json["idlePaused"].nonNull != nil || work["paused"].array.contains { $0["roomId"].string == room.id }
    }

    /// How a Bot has a capability of the team's library: always on, in its catalog (listed to the
    /// model, loaded when it asks), or not at all (`bot-capability`).
    enum CapabilityMode: String, CaseIterable {
        case always, catalog, off
    }

    func capabilityMode(_ name: String, of bot: BotInfo) -> CapabilityMode {
        bot.capabilities.contains(name) ? .always : bot.packs.contains(name) ? .catalog : .off
    }

    /// The pack a capability comes with, where the Bot has the pack and not the capability on its
    /// own: the pack always on first, else one in its catalog.
    func inherited(_ name: String, of bot: BotInfo) -> (pack: String, mode: CapabilityMode)? {
        let packs = capabilities.filter { $0["kind"].string == "pack" && $0["items"].array.compactMap(\.string).contains(name) }
            .compactMap { $0["name"].string }
        if let pack = packs.first(where: bot.capabilities.contains) { return (pack, .always) }
        if let pack = packs.first(where: bot.packs.contains) { return (pack, .catalog) }
        return nil
    }

    /// DS Bot's own capabilities, and packs holding one, are only ever in a catalog: it refuses them always on.
    func catalogOnly(_ item: JSON) -> Bool {
        if item["builtin"].bool == true { return true }
        guard item["kind"].string == "pack" else { return false }
        let builtin = Set(capabilities.filter { $0["builtin"].bool == true }.compactMap { $0["name"].string })
        return item["items"].array.contains { $0.string.map(builtin.contains) ?? false }
    }

    /// What waits on the user across the team (ds-bot's `inbox`): to decide, then to fix, then
    /// suggestions, the longest waiting first in each. Only what the app can take the user to:
    /// not asks in a background task's Session, nor the computer's (no computer use here).
    var inbox: [JSON] {
        (live["inbox"]?["items"].array ?? []).filter { item in
            guard item["taskId"].string == nil, item["kind"].string != "computer", item["surface"].string != "computer" else { return false }
            return item["roomId"].string.flatMap(room) != nil || item["botId"].string.flatMap(bot) != nil
        }
    }

    /// Start a Bot's chat again where DSH lost the Session of its current part (`sessionMissing`): a
    /// new part in its folder, with its preset, model, tasks and unsent messages. What the lost
    /// part said cannot be read again. Back on its own: ds-bot only clears the mark.
    @discardableResult
    func recoverSession(_ bot: BotInfo) async -> Bool {
        await run("recover-session", ["botId": .string(bot.id)])
    }

    /// Another dsh holds the team: this one only reads it. The reason, in the plugin's words.
    var readOnly: String? { team["readOnly"].string }
    /// The window preferences ds-bot keeps for every client (`set-prefs`).
    var prefs: JSON { team["prefs"] }
    /// Reasoning shows in Bot chats only when the user asked for it (ds-bot's `thinking` preference).
    var showsThinking: Bool { prefs["thinking"].bool == true }
    /// Deleted private Bots whose folders stay closed to the others: `{id, name, workDir?}`.
    var privateArchives: [JSON] { team["privateArchives"].array }
    var workingCount: Int { bots.filter { isWorking($0.id) }.count }

    /// The turns of the Bot's own chat that answered another Bot: ds-bot's window leaves them out.
    func hiddenTurns(of bot: BotInfo) -> Set<Int> {
        Set(team["exchangeTurns"][bot.sessionId].array.compactMap(\.int))
    }

    /// The main Bot keeps the app's mascot while it has the plugin's default look (the whale).
    func usesAppMark(_ bot: BotInfo) -> Bool {
        let shape = bot.json["avatar"]["shape"].string
        return bot.id == mainBotId && (shape == nil || shape == "whale") && bot.json["avatar"]["image"].isNull
    }

    /// The Bot shows a picture (a photo the user gave it, or the app's own 大肥鱼), not one of the
    /// drawn characters.
    func showsPicture(_ bot: BotInfo) -> Bool {
        usesAppMark(bot) || bot.avatarImage.flatMap(BotPicture.image) != nil
    }

    /// The card a Bot is waiting on, in its own chat: `{id, question, detail?, options:[{label, description?}], multiSelect}`.
    func question(of bot: BotInfo) -> JSON? { team["questions"][bot.sessionId].nonNull }

    /// A form the Bot sent that waits for an answer (`show_view`): `{id, title, view}`.
    func pendingView(of bot: BotInfo) -> JSON? { team["views"][bot.sessionId].nonNull }

    /// The user's messages in the Bot's chat take the colour the Bot was given; with none, the plain bubble.
    func bubbleTint(of bot: BotInfo) -> BubbleTint? {
        guard let fill = BotInk.color(bot.colorKey), let text = BotInk.textOn(bot.colorKey) else { return nil }
        return BubbleTint(fill: fill, text: text)
    }

    /// The Bot's display colour: one of the plugin's colour names, or a hex; with neither, one its id picks.
    func color(of bot: BotInfo) -> Color {
        if let color = BotInk.color(bot.colorKey) { return color }
        let palette: [Color] = [Color(red: 0.18, green: 0.44, blue: 0.84), Color(red: 0.72, green: 0.38, blue: 0.04), Color(red: 0.48, green: 0.31, blue: 0.79), Color(red: 0.07, green: 0.55, blue: 0.40), Color(red: 0.80, green: 0.27, blue: 0.36)]
        let hash = bot.id.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xffff }
        return palette[hash % palette.count]
    }

    // MARK: Calls

    struct Unreachable: LocalizedError {
        var errorDescription: String? { String(localized: "Bot 插件没有响应") }
    }

    /// The calls that are something the user did (made, joined, connected or removed a thing, or
    /// answered the agent), each one in usage statistics; the rest (reading, refreshing) are not.
    private static let counted: Set<String> = [
        "create-bot", "create-room", "duplicate-bot", "delete-bot", "delete-room", "update-bot", "update-room",
        "set-main", "avatar-import", "schedule-create", "schedule-delete", "schedule-pause",
        "connector-add", "connector-connect", "connector-disconnect", "connector-remove",
        "im-add", "im-pair", "im-unpair", "im-remove", "mail-account-add", "capability-save", "capability-delete",
        "secret-set", "memory-forget", "approval-answer", "answer-question",
    ]

    /// One endpoint call; returns `value`, throws the plugin's error. `timeout` as in `EngineClient.call`.
    @discardableResult
    func call(_ endpoint: String, _ payload: JSON = [:], timeout: TimeInterval? = nil) async throws -> JSON {
        let client = app.client
        var request = client.request(client.origin.appendingPathComponent("api/bot"))
        if let timeout { request.timeoutInterval = timeout }
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = try JSONEncoder().encode(["endpoint": .string(endpoint), "payload": payload] as JSON)
        let data: Data, response: URLResponse
        do {
            (data, response) = try await client.session.data(for: request)
        } catch {
            EngineClient.noteUnanswered("bot \(endpoint)", error, timeout: timeout)
            throw error
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard let reply = try? JSON.parse(data), reply["ok"].bool != nil else {
            if status == 404 { throw Unreachable() }
            throw EngineError(code: "HTTP_\(status)", message: String(localized: "Bot 插件返回了无法解析的响应（HTTP \(status)）"), detail: .null)
        }
        // What the user set up or changed through these pages, by the action's name only (`Telemetry`).
        if Self.counted.contains(endpoint) {
            Telemetry.record(reply["ok"].bool == true ? "bot.\(endpoint)" : "bot.\(endpoint).failed")
        }
        if reply["ok"].bool == true { return reply["value"] }
        let error = reply["error"]
        throw EngineError(code: error["code"].string, message: error["message"].string.map(BotErrorText.text) ?? String(localized: "Bot 操作失败"), detail: error)
    }

    // MARK: Following

    /// Read the team and follow the feed for as long as the connection lives.
    func start() {
        guard followTask == nil else { return }
        followTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.app.plugins.refresh(revision: self.app.revision("plugin-manager/changed"))
                await self.refreshState()
                self.noteSilence()
                if self.reachable {
                    do { try await self.followFeed() } catch {}
                }
                if Task.isCancelled { return }
                try? await Task.sleep(for: .seconds(self.reachable ? 1 : 4))
            }
        }
    }

    /// Read `state` again now; calls in a burst share one read.
    func refresh() {
        guard refreshTask == nil else { return }
        refreshTask = Task {
            try? await Task.sleep(for: .milliseconds(120))
            refreshTask = nil
            await refreshState()
        }
    }

    func refreshState() async {
        var payload: [String: JSON] = ["locale": .string(AppLanguage.isChinese ? "zh-CN" : AppLanguage.primary)]
        if let revision { payload["since"] = .number(revision) }
        if let liveKey { payload["live"] = .string(liveKey) }
        // The model list changes without a revision (a key added in 设置): its key rides along.
        if let key = team["modelsKey"].string { payload["models"] = .string(key) }
        do {
            let value = try await call("state", .object(payload))
            // A reply fading into the chat on screen is not stalled by what its turn's end changed here.
            await app.arrivalLanded()
            // Each write tells every view that reads it, so only a change is written.
            if !reachable { reachable = true }
            if value["unchanged"].bool != true, team != value {
                let gone = value["bots"].isNull ? [] : Set(bots.map(\.id)).subtracting(value["bots"].array.compactMap { $0["id"].string })
                let roomsNow = value["rooms"].array.map(RoomInfo.init)
                let goneRooms: Set<String> = value["rooms"].isNull ? [] : Set(rooms.map(\.id)).subtracting(roomsNow.map(\.id))
                let goneGroupSessions: Set<String> = value["rooms"].isNull ? [] : GroupBrowsers.sessions(of: rooms).subtracting(GroupBrowsers.sessions(of: roomsNow))
                team = value
                rememberTeam()
                // A deleted Bot's browser goes with it, however it was deleted.
                for id in gone where !id.isEmpty { BrowserModel.forget(BrowserOwnership.key(bot: id)) }
                // So do a deleted group's, and those of members' Sessions no group lists any more.
                GroupBrowsers.forget(rooms: goneRooms, sessions: goneGroupSessions)
                // A member's new Session in a group still carries its name: whose it is, kept.
                GroupBrowsers.learn(in: app)
                // Which sessions are Bot chats and which belong to groups decides where voice messages
                // go, and where the `connectors` command leaves it to DS Bot.
                VoiceMessageSync.shared.sync()
                ConnectorsSync.shared.sync()
                // Minor mode keeps chat apps paused, however they were switched on.
                MinorChats.shared.settle()
            }
            if !value["activity"].isNull, activity != value["activity"].object { activity = value["activity"].object }
            if !value["work"].isNull, work != value["work"] { work = value["work"]; announceApprovals() }
            for key in Self.liveKeys where !value[key].isNull && live[key] != value[key] {
                live[key] = value[key]
                if key == "connectors" { ConnectorsSync.shared.sync() }
            }
            revision = value["revision"].double
            liveKey = value["liveKey"].string
        } catch is Unreachable {
            if reachable { reachable = false }
            revision = nil
            liveKey = nil
        } catch {
            // The engine is restarting or the connection dropped: the next pass reads again.
        }
    }

    /// `event: …` / `data: {…}` pairs until the stream ends. The data line follows its event line.
    private func followFeed() async throws {
        let client = app.client
        var request = client.request(client.origin.appendingPathComponent("api/bot/feed"))
        request.timeoutInterval = 120
        let (bytes, response) = try await client.session.bytes(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { return }
        var event = ""
        for try await line in bytes.lines {
            if line.hasPrefix("event:") {
                event = line.dropFirst(6).trimmingCharacters(in: .whitespaces)
            } else if line.hasPrefix("data:") {
                let data = Data(line.dropFirst(5).utf8)
                let value = (try? JSON.parse(data)) ?? .null
                handle(event, value)
                event = ""
            }
        }
    }

    private func handle(_ event: String, _ value: JSON) {
        switch event {
        case "hello":
            feedGeneration += 1
            writing = [:]
            refresh()
        case "revision", "live":
            refresh()
        case "message":
            guard let sessionId = value["sessionId"].string else { return }
            let item = value["item"]
            if item["kind"].string == "bot" { writing[sessionId] = nil }
            for listener in listeners.values { listener(sessionId, item) }
        case "stream":
            guard let sessionId = value["sessionId"].string else { return }
            switch value["phase"].string {
            case "start": writing[sessionId] = ""
            case "end": writing[sessionId] = nil
            default: if let text = value["text"].string { writing[sessionId, default: ""] += text }
            }
        default:
            break
        }
    }

    /// New entries of the Bots' own chats as the feed delivers them: `(sessionId, item)`.
    func addListener(_ handler: @escaping (String, JSON) -> Void) -> UUID {
        let id = UUID()
        listeners[id] = handler
        return id
    }

    func removeListener(_ id: UUID) { listeners[id] = nil }

    // MARK: Actions

    /// Send a message to a Bot's own chat.
    func send(_ text: String, to bot: BotInfo) async -> Bool {
        let sent = await app.perform { try await self.call("send", ["sessionId": .string(bot.sessionId), "text": .string(text)]) }
        if sent { ShareSuggestions.didSend(in: bot.sessionId, app: app) }
        return sent
    }

    /// Stop what the Bot does in its own chat.
    func stop(_ bot: BotInfo) async {
        Haptics.firm()
        await app.perform { try await self.app.client.call("session/cancel", ["request": ["sessionId": .string(bot.sessionId)]]) }
    }

    func answer(_ question: JSON, of bot: BotInfo, selected: [String], custom: String = "") async -> Bool {
        var answer: [String: JSON] = ["selected": .array(selected.map(JSON.string))]
        if !custom.isEmpty { answer["custom"] = .string(custom) }
        let done = await app.perform {
            try await self.call("answer-question", [
                "sessionId": .string(bot.sessionId),
                "questionId": question["id"],
                "answer": .object(answer),
            ])
        }
        if done { refresh() }
        return done
    }

    func dismiss(_ question: JSON, of bot: BotInfo) async {
        await app.perform { try await self.call("dismiss-question", ["sessionId": .string(bot.sessionId)]) }
        refresh()
    }

    /// Follow a group chat's rounds while it is open: every second while one runs.
    func followRounds(of roomId: String) async {
        roundsRoom = roomId
        defer {
            if !rounds.isEmpty { rounds = [] }
            if roundsRoom == roomId { roundsRoom = nil }
        }
        while !Task.isCancelled {
            if let value = try? await call("room-progress", ["roomId": .string(roomId)]), value.array != rounds { rounds = value.array }
            try? await Task.sleep(for: .seconds(rounds.isEmpty ? 3 : 1))
        }
    }

    /// What a group's members wait on the user to allow (`work.approvals`):
    /// `{id, botId, tool, reason, detail:{text?, code?}, answerable, alwaysAllow?, review?:{status}}`.
    func approvals(inRoom roomId: String) -> [JSON] {
        work["approvals"].array.filter { $0["roomId"].string == roomId && $0["answerable"].bool != false }
    }

    func answerApproval(_ approval: JSON, allow: Bool) async {
        await answerApproval(approval, choice: allow ? "allow" : "reject")
    }

    /// `allow`, `reject`, or `always`: allowed now and from then on for what the request's
    /// `alwaysAllow` names (`{kind:'extra-dir', dirs, scope:'bot'|'group'}`), offered only on some.
    func answerApproval(_ approval: JSON, choice: String) async {
        Haptics.tap()
        await run("approval-answer", ["id": approval["id"], "choice": .string(choice)])
    }

    func round(_ callId: String) -> JSON? { rounds.first { $0["callId"].string == callId } }

    struct ModerationMark: Hashable {
        let time: Double
        let text: String
    }

    /// Read the refusals in a group's member Sessions (`FishPocketModeration`): their latest
    /// snapshot each, the way a conversation opens.
    func loadModerationMarks(roomId: String) async {
        guard let room = rooms.first(where: { $0.id == roomId || $0.sessionId == roomId }) else { return }
        var marks: [ModerationMark] = []
        for sessionId in room.sessions where sessionId != room.sessionId {
            for event in await snapshotEvents(sessionId) where event["type"].string == "assistant/message" {
                let message = event["data"]["message"]
                guard FishPocketModeration.refused(message) else { continue }
                let text = message["content"].array.filter { $0["type"].string == "text" }.compactMap { $0["text"].string }.joined()
                marks.append(ModerationMark(time: event["time"].double ?? 0, text: text))
            }
        }
        if moderationMarks[room.id] != marks { moderationMarks[room.id] = marks }
    }

    private func snapshotEvents(_ sessionId: String) async -> [JSON] {
        let stream = app.mux.open("session/follow", ["request": [
            "address": ["kind": "session", "sessionId": .string(sessionId)],
            "maxMessages": 200,
            "turnWindow": ["minMessages": 20, "minTurns": 2],
        ]])
        do {
            for try await frame in stream where frame["type"].string == "snapshot" {
                return frame["records"].array.map { $0["event"] }
            }
        } catch {}
        return []
    }

    /// Whether a member's line in a group round is the Fish Pocket service's refusal.
    func refusedLine(_ reply: JSON, roomId: String) -> Bool {
        guard let text = reply["text"].string, let time = reply["time"].double,
              let room = rooms.first(where: { $0.id == roomId || $0.sessionId == roomId }) else { return false }
        return moderationMarks[room.id]?.contains { $0.text == text && abs($0.time - time) < 60_000 } ?? false
    }

    func markModerated(relay callId: String) {
        if !moderatedRelays.contains(callId) { moderatedRelays.insert(callId) }
    }

    /// Read a ranged round's rows from the group's book. `roomId` may be the group's Session.
    func loadRows(of relay: RoomRelay, roomId: String) async {
        guard var payload = relay.range else { return }
        payload["roomId"] = .string(roomId)
        guard let value = try? await call("group-rows", .object(payload)), value != relayRows[relay.call.id] else { return }
        relayRows[relay.call.id] = value
    }

    /// What a round shows: its rows from the book, or the replies an older result carries.
    func replies(of relay: RoomRelay) -> [JSON] {
        relay.range == nil ? relay.replies : relayRows[relay.call.id]?["rows"].array ?? []
    }

    /// How many rows the rounds read so far hold: it grows as members speak.
    var relayRowCount: Int { relayRows.values.reduce(0) { $0 + $1["rows"].array.count } }

    /// A ranged round is read and closed, and nobody spoke in it: there is nothing to draw.
    func rowsEmpty(_ relay: RoomRelay) -> Bool {
        guard relay.range != nil, let view = relayRows[relay.call.id] else { return false }
        return view["open"].bool == false && view["rows"].array.isEmpty
    }
    var speaking: [String] { rounds.flatMap { $0["speaking"].array.compactMap(\.string) } }

    /// The tool a member runs in the open group's round, and what it works on. Not the words
    /// it said: the group already shows them. Nothing when its work is elsewhere (ds-bot
    /// reports one turn per Bot, and its own chat wins over a group).
    func roundTool(_ botId: String) -> (name: String, target: String?)? {
        let entry = work["bots"][botId]
        guard let roundsRoom, entry["roomId"].string == roundsRoom, let name = entry["tool"].string else { return nil }
        let target = entry["target"].string?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (name, target?.isEmpty == false ? target : nil)
    }

    /// A tool call waits for the user where they are not looking: say so once.
    private func announceApprovals() {
        let pending = work["approvals"].array.filter { $0["answerable"].bool != false }
        let ids = Set(pending.compactMap { $0["id"].string })
        defer { announcedApprovals = ids }
        for approval in pending {
            guard let id = approval["id"].string, !announcedApprovals.contains(id), let botId = approval["botId"].string, let bot = bot(botId) else { continue }
            let roomId = approval["roomId"].string
            if visibleChat == (roomId ?? botId) { continue }
            let route: BotRoute = roomId.map { .room($0) } ?? .bot(botId)
            let place = roomId.flatMap(room).map(name(of:))
            let text = place.map { String(localized: "\(bot.name)在「\($0)」里等你批准") } ?? String(localized: "\(bot.name)等你批准")
            BotNotifier.announce(text, detail: approval["tool"].string ?? "", app: app) { [weak self] in
                self?.openRequest = BotOpenRequest(route: route)
            }
        }
    }

    /// Change the preferences ds-bot keeps for every window of the team.
    @discardableResult
    func setPrefs(_ patch: [String: JSON]) async -> Bool { await run("set-prefs", patch) }

    // MARK: Managing

    /// Change a Bot: only the given fields. The feed brings the new team; this reads it at once.
    @discardableResult
    func update(_ bot: BotInfo, _ patch: [String: JSON]) async -> Bool {
        var payload = patch
        payload["id"] = .string(bot.id)
        return await run("update-bot", payload, timeout: EngineClient.writeTimeout)
    }

    /// `timeout`, for a change the user waits on (`EngineClient.writeTimeout`); other actions can
    /// rightly take long (a sign-in, a summary) and keep the session's.
    @discardableResult
    func run(_ endpoint: String, _ payload: [String: JSON], timeout: TimeInterval? = nil) async -> Bool {
        do {
            let value = try await call(endpoint, .object(payload), timeout: timeout)
            if endpoint.hasPrefix("connector-") { applyConnectors(value) }
            await refreshState()
            return true
        } catch {
            app.showToast(EngineClient.unanswered(error) ? String(localized: "引擎没有响应，这次没有保存，请稍后再试") : error.localizedDescription, tone: .warning)
            return false
        }
    }

    /// The archived sessions ds-bot does not count as the team's: its own archive page's list.
    func archivedOutsideTeam() async throws -> [String] {
        try await call("engine-archived-list")["sessions"].array.compactMap { $0["id"].string }
    }

    /// Delete a Bot, then its chat for good (every earlier part too). Its memory and scheduled
    /// tasks go the way ds-bot deletes them: the memory folder is archived, not deleted. What it
    /// said in group chats stays there, as the group's. See `deleteForGood`.
    func deleteBot(_ bot: BotInfo) async -> Bool {
        await deleteForGood(name: bot.name, action: "delete-bot", id: bot.id, expect: Set(bot.chatSessions))
    }

    /// Delete a group chat, then its chat for good (every member's part and every earlier part).
    /// Its memory is archived by ds-bot, as for a Bot; the members' own chats and memories stay.
    func deleteRoom(_ room: RoomInfo) async -> Bool {
        await deleteForGood(name: name(of: room), action: "delete-room", id: room.id,
                            expect: Set(room.sessions + [room.sessionId]).subtracting([""]))
    }

    /// ds-bot deletes a Bot or a group by archiving it: its sessions are archived and no longer
    /// the team's, and its memory folder moves to `memory/archive/`. The sessions are what its
    /// archive list has after and did not before; `SessionDeletion` removes them, one still
    /// settling from the turn ds-bot just stopped a moment later. A group's member parts are
    /// archived without being waited for, so the list is read again, for a few seconds at most,
    /// until every session it had (`expect`) has come by.
    /// The memory is left as ds-bot archived it: the app does not touch ds-bot's memory files.
    /// What is left of the sessions (the plugin off, a failure) is said in a toast; they stay
    /// archived, in 设置 → 已归档会话, where they can be deleted.
    private func deleteForGood(name: String, action: String, id: String, expect: Set<String>) async -> Bool {
        let before: Set<String>
        do {
            before = Set(try await archivedOutsideTeam())
            try await call(action, ["id": .string(id)])
        } catch {
            app.showToast(error.localizedDescription, tone: .warning)
            return false
        }
        await refreshState()
        var pending = Set<String>()
        var done = Set<String>()
        var failed = 0
        var reason: String?
        do {
            let deletion = SessionDeletion(app: app)
            for attempt in 0..<4 {
                if attempt > 0 { try? await Task.sleep(for: .seconds(1)) }
                pending.formUnion(try await archivedOutsideTeam().filter { !before.contains($0) && !done.contains($0) })
                if pending.isEmpty && expect.isSubset(of: done) { break }
                let outcome = try await deletion.delete(Array(pending))
                done.formUnion(outcome.deleted)
                done.formUnion(outcome.failed.keys)
                failed += outcome.failed.count
                reason = outcome.failed.values.first ?? reason
                pending = pending.intersection(outcome.running)
            }
        } catch {
            reason = error.localizedDescription
            failed += max(pending.count, 1)
            pending = []
        }
        if failed + pending.count > 0 {
            app.showToast(String(localized: "\(name)已删除，但还有聊天记录没删掉，可以在「设置 → 已归档会话」里删除") + (reason.map { "（\($0)）" } ?? ""), tone: .warning)
        }
        return true
    }

    /// Copy a Bot (its role, instructions, look and model). The plugin names the copy in
    /// English (`X copy`); it is renamed in the app's words, the next free one.
    func duplicate(_ bot: BotInfo) async -> Bool {
        do {
            let copy = try await call("duplicate-bot", ["id": .string(bot.id)])
            guard let id = copy["id"].string else { return true }
            for index in 1...9 {
                let name = index == 1 ? String(localized: "\(bot.name)的副本") : String(localized: "\(bot.name)的副本 \(index)")
                if (try? await call("update-bot", ["id": .string(id), "name": .string(name)])) != nil { break }
            }
            await refreshState()
            return true
        } catch {
            app.showToast(error.localizedDescription, tone: .warning)
            return false
        }
    }

    /// Pin a Bot or group to the top of the list, or hide it from the list.
    func setFlags(_ id: String, pinned: Bool? = nil, hidden: Bool? = nil) async {
        Haptics.select()
        var payload: [String: JSON] = ["id": .string(id)]
        if let pinned { payload["pinned"] = .bool(pinned) }
        if let hidden { payload["hidden"] = .bool(hidden) }
        await run("set-flags", payload)
    }

    /// Change a group chat; the plugin answers with what changed.
    @discardableResult
    func update(_ room: RoomInfo, _ patch: [String: JSON]) async -> Bool {
        var payload = patch
        payload["id"] = .string(room.id)
        return await run("update-room", payload)
    }

    /// Answer a form a Bot sent (`show_view`): `action` is the id of the part used.
    func reply(to view: JSON, of bot: BotInfo, action: String, values: JSON) async -> Bool {
        let done = await app.perform {
            try await self.call("view-reply", ["sessionId": .string(bot.id), "viewId": view["id"], "action": .string(action), "values": values])
        }
        if done { refresh() }
        return done
    }

    func dismissView(of bot: BotInfo) async {
        await app.perform { try await self.call("dismiss-view", ["sessionId": .string(bot.sessionId)]) }
        refresh()
    }

    /// Install the pinned plugin, switched on. The engine restarts itself when the change needs it.
    func install() async {
        guard !installing else { return }
        installing = true
        installError = nil
        defer { installing = false }
        do {
            let result = try await app.client.call("pluginManager/installBundle", [
                "spec": .string(Self.package),
                "options": ["enabled": true, "saveExact": true, "requestId": .string(UUID().uuidString.lowercased())],
            ])
            if result["application"].string == "failed" || result["application"].string == "cancelled" {
                let code = result["error"]["code"].string
                installError = managementText(code: code, diagnostic: result["error"]["diagnostic"].string, incompatible: result["error"]["incompatible"].array, installing: true)
                return
            }
        } catch {
            installError = error.localizedDescription
            return
        }
        await app.plugins.load()
        // The plugin starts with the engine's next load: wait until it answers.
        for _ in 0..<60 where !reachable {
            await refreshState()
            if reachable { break }
            try? await Task.sleep(for: .seconds(2))
        }
    }

    /// Switch an installed, switched-off plugin back on.
    func enable() async {
        guard let package = installedPackage else { return }
        installing = true
        defer { installing = false }
        await app.perform { try await self.app.client.call("pluginManager/setBundleEnabled", ["name": .string(package.name), "enabled": true]) }
        await app.plugins.load()
        for _ in 0..<30 where !reachable {
            await refreshState()
            if reachable { break }
            try? await Task.sleep(for: .seconds(2))
        }
    }
}

extension AppModel {
    /// The Bot feature for this connection.
    var botTeam: BotModel { sharedModel(&SharedModelKey.bots) { BotModel(app: self) } }
}

extension Color {
    /// `#rrggbb`.
    init?(hex: String) {
        let digits = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return nil }
        self.init(red: Double((value >> 16) & 0xff) / 255, green: Double((value >> 8) & 0xff) / 255, blue: Double(value & 0xff) / 255)
    }
}
