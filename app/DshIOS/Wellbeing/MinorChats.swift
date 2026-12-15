import Foundation

/// Minor mode pauses the chat apps a Bot is connected to (DS Bot's IM bridge, Bot 设置 → 聊天软件):
/// messages from them would reach a Bot past the day's limit and the night, past blocked Bots and
/// without the help card. Each connection on when minor mode comes on, or switched on while it is,
/// is turned off and remembered (`Wellbeing.Minor.pausedChats`); when minor mode ends, those are
/// turned back on. The page itself is behind the guardian's passcode (`GuardianLock`).
@MainActor
final class MinorChats {
    static let shared = MinorChats()

    private weak var app: AppModel?
    private var task: Task<Void, Never>?

    func attach(_ app: AppModel) {
        self.app = app
        settle()
    }

    /// In minor mode, turn off every chat app connection that is on. Called as minor mode comes on
    /// and whenever the Bot team's state changes.
    func settle() {
        guard Wellbeing.shared.minorOn, let team = app?.botTeam else { return }
        let on = team.team["im"]["connections"].array
            .filter { $0["enabled"].bool != false }
            .compactMap { $0["id"].string }
        guard !on.isEmpty, task == nil else { return }
        task = Task {
            var paused: [String] = []
            for id in on where await team.run("im-update", ["id": .string(id), "enabled": .bool(false)]) {
                paused.append(id)
            }
            Wellbeing.shared.notePausedChats(paused)
            task = nil
        }
    }

    /// Minor mode ended: the connections it paused come back on, those that are still there.
    func resume(_ ids: [String]) {
        guard !ids.isEmpty, let team = app?.botTeam else { return }
        let present = Set(team.team["im"]["connections"].array.compactMap { $0["id"].string })
        Task {
            for id in ids where present.contains(id) {
                _ = await team.run("im-update", ["id": .string(id), "enabled": .bool(true)])
            }
        }
    }
}
