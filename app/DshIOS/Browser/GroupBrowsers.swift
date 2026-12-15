import Foundation
import Combine

/// One of the browsers a group chat shows (#342): the group's own, where links tapped in the chat
/// open, or a member's. A member speaks in a group from a hidden Session of its own there, and a
/// Session's browser is its own (`BrowserOwnership`: no Bot is known for it), so each member has one
/// per group, apart from its own chat's.
struct GroupBrowser: Identifiable {
    enum Owner: Equatable {
        case group
        /// `bot` nil: no member is known to be the Session's (`GroupMembers`), and `name` is the
        /// one its title gives.
        case member(bot: String?, name: String)
    }

    let model: BrowserModel
    let owner: Owner
    var id: ObjectIdentifier { ObjectIdentifier(model) }
    /// The agent is at work in it, or a page is loading.
    @MainActor var busy: Bool { model.agentBusy || model.selected?.page?.loading == true }
}

@MainActor
enum GroupBrowsers {
    /// The group's browsers that have a page: its own first, then the members' in the group's order,
    /// so the row of them does not move about while they work. A member whose part there moved on
    /// has a browser for each of its Sessions: the one used last stands for it, and so for the
    /// group's own parts.
    static func list(roomId: String, in app: AppModel) -> [GroupBrowser] {
        let team = app.botTeam
        guard let room = team.room(roomId) else { return [] }
        let own = [room.sessionId] + ownParts(of: room)
        var found: [GroupBrowser] = []
        if let front = latest(own.compactMap(browser)) { found.append(GroupBrowser(model: front, owner: .group)) }
        let members = room.members.compactMap(team.bot)
        var byMember: [String: BrowserModel] = [:]
        // Unknown ones go by the name their titles give, so a former member's parts make one; with no
        // name to go by, each is its own.
        var strays: [String: (model: BrowserModel, owner: GroupBrowser.Owner)] = [:]
        var strayOrder: [String] = []
        for id in memberSessions(of: room) {
            guard let model = browser(id) else { continue }
            let whose = owner(of: id, room: room, in: app)
            switch whose {
            case .member(let bot?, _):
                if let kept = byMember[bot], used(kept) >= used(model) { continue }
                byMember[bot] = model
            case .member(.none, _):
                let key = titleName(of: id, room: room, in: app) ?? id
                if let kept = strays[key] {
                    if used(kept.model) >= used(model) { continue }
                } else {
                    strayOrder.append(key)
                }
                strays[key] = (model, whose)
            case .group:
                continue
            }
        }
        found += members.compactMap { bot in byMember[bot.id].map { GroupBrowser(model: $0, owner: .member(bot: bot.id, name: bot.name)) } }
        // A Bot no longer in the group whose Session is still listed, then the unknown ones.
        found += byMember.filter { id, _ in !members.contains { $0.id == id } }.sorted { $0.key < $1.key }.compactMap { id, model in
            team.bot(id).map { GroupBrowser(model: model, owner: .member(bot: id, name: $0.name)) }
        }
        found += strayOrder.compactMap { key in strays[key].map { GroupBrowser(model: $0.model, owner: $0.owner) } }
        return found
    }

    /// The one to show in front: used last.
    static func latest(_ browsers: [GroupBrowser]) -> GroupBrowser? {
        browsers.max { used($0.model) < used($1.model) }
    }

    /// Whose a member's Session in `room` is: as learnt, else as its title says (`GroupMembers`).
    static func owner(of session: String, room: RoomInfo, in app: AppModel) -> GroupBrowser.Owner {
        let team = app.botTeam
        if let id = GroupSessionOwners.shared.bot(of: session), let bot = team.bot(id) {
            return .member(bot: id, name: bot.name)
        }
        let title = Self.title(of: session, in: app) ?? ""
        if let member = GroupMembers.member(titled: title, among: members(of: room, in: app)) {
            return .member(bot: member.id, name: member.name)
        }
        return .member(bot: nil, name: titleName(of: session, room: room, in: app) ?? String(localized: "Bot"))
    }

    /// The member's name a Session's title gives, whoever that is now.
    private static func titleName(of session: String, room: RoomInfo, in app: AppModel) -> String? {
        title(of: session, in: app).flatMap { GroupMembers.name(inTitle: $0, room: room.name) }
    }

    /// A Session's title: as the list has it, or as read for it here. ds-bot makes a member's Session
    /// in a group while the app runs, and the engine announces it before its title is set; the app's
    /// list has no title for it until it is read again.
    private static func title(of session: String, in app: AppModel) -> String? {
        if let title = app.sessions[session]?.title, !title.isEmpty { return title }
        return GroupSessionOwners.shared.title(of: session)
    }

    // MARK: Whose each Session is

    /// Learns whose the groups' hidden Sessions are from their titles, while these still carry their
    /// members' present names: each time the team is read, and when a Session uses the browser.
    static func learn(in app: AppModel) {
        let owners = GroupSessionOwners.shared
        for room in app.botTeam.rooms {
            let members = members(of: room, in: app)
            for id in memberSessions(of: room) where owners.bot(of: id) == nil {
                guard let title = Self.title(of: id, in: app) else {
                    Task { await readTitle(of: id, in: app) }
                    continue
                }
                guard let member = GroupMembers.member(titled: title, among: members) else { continue }
                owners.learn(id, bot: member.id)
            }
        }
    }

    /// Sessions whose titles are being read, so each is read once at a time.
    private static var reading: Set<String> = []

    /// Reads the title of a Session the app's list has none for (no Agent is resumed), and learns from it.
    private static func readTitle(of session: String, in app: AppModel) async {
        guard Self.title(of: session, in: app) == nil, reading.insert(session).inserted else { return }
        defer { reading.remove(session) }
        guard let value = try? await app.client.call("session/projections", ["request": ["sessionId": .string(session)]]) else { return }
        // One without a title is read once too.
        let title = value["values"]["title"]["title"].string ?? value["values"]["title"].string ?? ""
        GroupSessionOwners.shared.note(title, of: session)
        guard !title.isEmpty, GroupSessionOwners.shared.bot(of: session) == nil,
              let room = app.botTeam.rooms.first(where: { memberSessions(of: $0).contains(session) }),
              let member = GroupMembers.member(titled: title, among: members(of: room, in: app)) else { return }
        GroupSessionOwners.shared.learn(session, bot: member.id)
    }

    /// When a Session was last asked who was speaking, so a busy browser does not ask at every step.
    private static var asked: [String: Date] = [:]

    /// `session` uses the browser. If it is a member's in a group, and its title no longer says whose,
    /// whoever is speaking in the group now does (`GroupMembers.speaker`).
    static func identify(_ session: String, in app: AppModel) async {
        let owners = GroupSessionOwners.shared
        guard owners.bot(of: session) == nil,
              let room = app.botTeam.rooms.first(where: { memberSessions(of: $0).contains(session) }) else { return }
        await readTitle(of: session, in: app)
        learn(in: app)
        guard owners.bot(of: session) == nil else { return }
        let now = Date()
        if let last = asked[session], now.timeIntervalSince(last) < 10 { return }
        asked[session] = now
        guard let rounds = try? await app.botTeam.call("room-progress", ["roomId": .string(room.id)]) else { return }
        let speaking = rounds.array.flatMap { $0["speaking"].array.compactMap(\.string) }
        let others = memberSessions(of: room).filter { $0 != session }.compactMap { title(of: $0, in: app) }
        guard let bot = GroupMembers.speaker(speaking, others: others, among: members(of: room, in: app)) else { return }
        owners.learn(session, bot: bot)
    }

    // MARK: Groups and members gone

    /// Every Session the groups run, their own and their members'.
    static func sessions(of rooms: [RoomInfo]) -> Set<String> {
        Set(rooms.flatMap { [$0.sessionId] + $0.sessions }).subtracting([""])
    }

    /// Groups deleted, and Sessions no group lists any more (a member left, or a Bot was deleted):
    /// their browsers' pages close, and what was kept for them goes.
    static func forget(rooms: Set<String>, sessions: Set<String>) {
        for id in sessions { BrowserModel.forget(id) }
        GroupSessionOwners.shared.forget(sessions)
        for id in rooms { GroupPreviews.shared.forget(id) }
    }

    // MARK: Parts

    /// A group's browsers are its Sessions' own (`BrowserOwnership`), found by Session id.
    private static func browser(_ session: String) -> BrowserModel? {
        guard let model = BrowserModel.existing(session), model.hasPages else { return nil }
        return model
    }

    private static func latest(_ models: [BrowserModel]) -> BrowserModel? {
        models.max { used($0) < used($1) }
    }

    private static func used(_ model: BrowserModel) -> Date { model.lastUsed ?? .distantPast }

    /// The group's own earlier parts.
    private static func ownParts(of room: RoomInfo) -> [String] {
        room.json["ownParts"].array.compactMap(\.string)
    }

    /// The members' hidden Sessions, earlier parts among them: `parts` holds the group's own earlier
    /// parts too.
    private static func memberSessions(of room: RoomInfo) -> [String] {
        let own = Set(ownParts(of: room) + [room.sessionId])
        return room.json["parts"].array.compactMap(\.string).filter { !own.contains($0) }
    }

    private static func members(of room: RoomInfo, in app: AppModel) -> [GroupMembers.Member] {
        room.members.compactMap(app.botTeam.bot).map { GroupMembers.Member(id: $0.id, name: $0.name) }
    }
}

/// Which member each of the groups' hidden Sessions is, as learnt (`GroupBrowsers.learn`, `identify`).
/// Kept across launches: once known, a member renamed later is still known.
@MainActor
final class GroupSessionOwners: ObservableObject  {
    static let shared = GroupSessionOwners()

    @Published private(set) var bots: [String: String]
    private let defaults: UserDefaults
    private static let key = "dsh.browser.groupSessionBots"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        bots = defaults.dictionary(forKey: Self.key) as? [String: String] ?? [:]
    }

    /// Titles read for Sessions the app's list has none for (`GroupBrowsers`): for this run only.
    @Published private var titles: [String: String] = [:]

    func bot(of session: String) -> String? { bots[session] }

    func title(of session: String) -> String? { titles[session] }

    func note(_ title: String, of session: String) {
        if titles[session] != title { titles[session] = title }
    }

    func learn(_ session: String, bot: String) {
        guard bots[session] != bot else { return }
        bots[session] = bot
        defaults.set(bots, forKey: Self.key)
    }

    func forget(_ sessions: Set<String>) {
        for id in sessions where titles[id] != nil { titles.removeValue(forKey: id) }
        guard sessions.contains(where: { bots[$0] != nil }) else { return }
        for id in sessions { bots.removeValue(forKey: id) }
        defaults.set(bots, forKey: Self.key)
    }
}

/// Whether a group chat shows its picture of the group's browsers: one switch for the whole group, as
/// a conversation has one (`BrowserPreviewSetting`, #389). Its ✕ turns it off for good; only the
/// switch in the browser's own menu turns it on again. Keyed by the group, not by its own Session,
/// which changes as the group moves on to a new part.
@MainActor
final class GroupPreviews: ObservableObject  {
    static let shared = GroupPreviews()

    /// Read by `isShown`, so a view follows a change made elsewhere.
    @Published private var changes = 0

    private static func key(_ roomId: String) -> String { "room:\(roomId)" }

    func isShown(_ roomId: String) -> Bool {
        _ = changes
        return BrowserPreviewSetting().isShown(Self.key(roomId))
    }

    func show(_ shown: Bool, room roomId: String) {
        BrowserPreviewSetting().setShown(shown, for: Self.key(roomId))
        changes += 1
    }

    func forget(_ roomId: String) {
        BrowserPreviewSetting().forget(Self.key(roomId))
    }
}
