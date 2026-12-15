import Foundation

/// A conversation with an agent at work in it: one per place the user would open (a conversation,
/// a Bot's chat, a group), however many of its sessions run. The 活动 tab does not list them (the
/// conversation list and the Bot tab do); they count toward keeping the app alive, and its top row
/// says how many there are.
struct RunningWork: Identifiable, Hashable {
    enum Place: Hashable {
        case session(String)
        case bot(String)
        case room(String)
    }

    let place: Place
    let title: String
    let updatedAt: Date
    var id: Place { place }
}

/// A switched-on chat-app connection (Bot settings → 聊天软件, ds-bot's IM bridge): the bridge
/// runs in this engine, so the Bot hears that app's messages only while the app runs.
struct ChatAppLink: Identifiable, Hashable {
    let id: String
    /// The chat app's name (微信, Telegram …).
    let app: String
    /// The Bot it hands the messages to.
    let bot: String?
}

/// What the 活动 tab shows and what keeps the app running off screen: the two read the same
/// lists, so the page says exactly why the app is (or is not) kept alive. Only work that needs
/// this phone's engine counts: a session on a computer goes on without the phone.
extension AppModel {
    /// This engine's running sessions, folded into the place each belongs to.
    var runningWork: [RunningWork] {
        let running = sessions.values.filter(\.running)
        guard !running.isEmpty else { return [] }
        var found: [RunningWork.Place: Date] = [:]
        for session in running {
            let root = rootSession(of: session.id)
            let place = place(of: session.id)
            let updatedAt = sessions[root]?.updatedAt ?? session.updatedAt
            found[place] = max(found[place] ?? updatedAt, updatedAt)
        }
        return found.map { place, updatedAt in RunningWork(place: place, title: title(of: place), updatedAt: updatedAt) }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    /// Where a session's work is seen: the conversation (a subagent's is the one that started it),
    /// the Bot's chat, or the group.
    func place(of session: String) -> RunningWork.Place {
        let root = rootSession(of: session)
        let team = botTeam
        if let bot = team.bots.first(where: { $0.sessionId == root || $0.parts.contains(root) }) { return .bot(bot.id) }
        if let room = team.rooms.first(where: { $0.sessionId == root || $0.sessions.contains(root) }) { return .room(room.id) }
        return .session(root)
    }

    /// What the user calls a place.
    func title(of place: RunningWork.Place) -> String {
        switch place {
        case .session(let id): title(of: id)
        case .bot(let id): botTeam.bot(id)?.name ?? "Bot"
        case .room(let id): botTeam.room(id)?.name ?? String(localized: "群聊")
        }
    }

    /// Browsers with a page open, the one the agent works in first. Not work that needs the engine:
    /// listed on the 活动 tab, not counted toward keeping the app alive.
    var openBrowsers: [BrowserModel] {
        BrowserModel.registry.models.values.filter(\.hasPages)
            .sorted { ($0.agentBusy ? 0 : 1, $0.owner) < ($1.agentBusy ? 0 : 1, $1.owner) }
    }

    /// Where a browser's owner (`BrowserOwnership`) is seen.
    func place(ofBrowser owner: String) -> RunningWork.Place {
        if let bot = BrowserOwnership.bot(ofKey: owner) { return .bot(bot) }
        return place(of: owner)
    }

    /// Switched-on automations, the next to run first: each needs the engine at its time.
    var armedSchedules: [JSON] {
        scheduleCatalog.filter(ScheduleRule.isArmed).sorted { ($0["scheduledAt"].string ?? "~") < ($1["scheduledAt"].string ?? "~") }
    }

    /// Switched-on chat-app connections, in the Bot settings' order.
    var chatAppLinks: [ChatAppLink] {
        let team = botTeam
        return team.team["im"]["connections"].array
            .filter { $0["enabled"].bool ?? true }
            .map { ChatAppLink(id: $0["id"].string ?? "", app: IMPlatform.name($0["platform"].string), bot: $0["botId"].string.flatMap(team.bot)?.name) }
    }

    /// Something on the 活动 tab needs the engine to keep running while the app is away.
    var keepsAppAlive: Bool {
        sessions.values.contains(where: \.running) || !liveJobs.isEmpty || scheduleCatalog.contains(where: ScheduleRule.isArmed)
            || !chatAppLinks.isEmpty || MiniAppBackground.shared.keepsAppAlive
    }

    /// Beside the 保持运行 switch while chat apps are connected: what the switch means for them.
    func chatAppsNote(keepingAlive: Bool) -> String? {
        guard let names = chatAppNames else { return nil }
        return keepingAlive
            ? String(localized: "已连接\(names)：离开 App 后也会保持运行，收得到消息。")
            : String(localized: "已连接\(names)：离开 App 后可能收不到消息。")
    }

    /// Added to the question before the switch goes off, while chat apps are connected.
    var chatAppsOffWarning: String? {
        chatAppNames.map { String(localized: "你连接的\($0)可能会收不到消息。") }
    }

    /// The connected chat apps' names, each once ("微信和 Telegram"); nil when there is none.
    private var chatAppNames: String? {
        var seen: Set<String> = []
        let names = chatAppLinks.map(\.app).filter { seen.insert($0).inserted }
        return names.isEmpty ? nil : names.formatted(.list(type: .and))
    }

    /// A subagent's top session (subagents can nest).
    func rootSession(of id: String) -> String {
        var current = id
        var seen: Set<String> = []
        while let session = sessions[current], session.isSubagent, let parent = session.parentId, seen.insert(current).inserted {
            current = parent
        }
        return current
    }
}
