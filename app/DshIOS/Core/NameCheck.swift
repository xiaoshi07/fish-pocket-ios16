import CryptoKit
import Foundation

/// Whether texts the user writes can be used, as the Fish Pocket service says: the name of a group or
/// a Bot, the other texts of one (its role, instructions, first brief; a group's notice, first
/// message and goal), and the other things the user writes outside chat (an automation's name and
/// task, a capability, the voice message rule, the names given to a desk pet and a custom voice).
/// Only where the user creates or changes one: nothing already saved is checked again. The texts of one save are asked about in one
/// call, `POST /v1/texts/check` with `{scene, items: [{kind, text}]}`, answered `200 {ok, refused: [kind]}`:
/// the service's review bills by the call. `scene` says where in the app the texts were written
/// (`ReviewScene`). Only the mainland edition asks.
///
/// Only a plain refusal stops a text. Anything else lets it through: no Fish Pocket account, a
/// service that does not know the call, an error, no answer within a few seconds. Nobody is held up
/// by it.
///
/// A text being saved is asked about every time: the service keeps its verdicts, so asking again
/// costs it nothing, and a review switched on or a rule changed there holds at once. The answers
/// are also kept on this device, by a hash of the kind and the text, for a save when the service
/// cannot be asked.
/// Where in the app a review was asked from: sent with every text and photo check as `scene`, so the
/// service can tell the places apart. A new place that asks for a review gets its own.
enum ReviewScene: String, Sendable, CaseIterable {
    /// A new Bot: its name, role, instructions, first task, photo.
    case botCreate = "bot_create"
    /// A Bot's name, role, instructions changed on its page; its photo.
    case botProfile = "bot_profile", botAvatar = "bot_avatar"
    /// A new group: its name, first message.
    case groupCreate = "group_create"
    /// A group's name, notice, goal changed on its page; its photo.
    case groupProfile = "group_profile", groupAvatar = "group_avatar"
    /// A new automation from a Bot's page; an automation changed.
    case botScheduleCreate = "bot_schedule_create", scheduleEdit = "schedule_edit"
    /// A capability in the team settings.
    case capability
    /// The rule for when to send voice messages.
    case voiceMessageRule = "voice_message_rule"
    /// A custom voice added, renamed; a desk pet renamed.
    case customVoiceAdd = "custom_voice_add", customVoiceRename = "custom_voice_rename", petRename = "pet_rename"
    /// A Mini App's icon the agent drew, new or changed (`MiniAppIconWork`).
    case miniAppIcon = "mini_app_icon"
}

actor NameCheck {
    enum Kind: String, Sendable, CaseIterable {
        /// Names.
        case group, bot
        /// A Bot's role, its instructions, the brief a new Bot starts from.
        case botRole = "bot_role", botInstructions = "bot_instructions", botBrief = "bot_brief"
        /// A group's notice, the first message of a new group, its goal.
        case groupNotice = "group_notice", groupBrief = "group_brief", groupGoal = "group_goal"
        /// An automation task's name and what it does.
        case scheduleTitle = "schedule_title", schedulePrompt = "schedule_prompt"
        /// A capability's description and skill; the rule for when to send voice messages.
        case capability, voiceRule = "voice_rule"
        /// Names the user gives a desk pet, a custom voice. (Not checked: a session's title, the AI's and
        /// reviewed with what it writes; the names of folders, terminals, connectors.)
        case petName = "pet_name", voiceName = "voice_name"

        var isName: Bool { self == .group || self == .bot }

        /// Something of a group.
        var ofGroup: Bool { self == .group || self == .groupNotice || self == .groupBrief || self == .groupGoal }

        /// Something of a Bot or a group.
        var ofTeam: Bool {
            switch self {
            case .group, .bot, .botRole, .botInstructions, .botBrief, .groupNotice, .groupBrief, .groupGoal: true
            default: false
            }
        }

        /// A name or a title, rather than a text.
        var isLabel: Bool {
            switch self {
            case .group, .bot, .scheduleTitle, .petName, .voiceName: true
            default: false
            }
        }
    }

    struct Item: Sendable, Equatable {
        var kind: Kind
        var text: String
    }

    /// What asking the service came to.
    enum Answer: Sendable, Equatable {
        /// The service answered: the kinds it turned down (none: all of them can be used).
        case refused(Set<Kind>)
        /// Nothing to ask: no account here, or not this edition.
        case unavailable
        /// The call failed or answered something else.
        case failed
    }

    typealias Ask = @Sendable ([Item], ReviewScene) async -> Answer

    private let ask: Ask
    private let file: URL?
    private var known: [String: Bool]

    init(file: URL?, ask: @escaping Ask) {
        self.ask = ask
        self.file = file
        let stored = file.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode(Stored.self, from: $0) }
        known = stored?.known ?? [:]
    }

    /// Before saving a text the user typed: false only when the service says it cannot be used, or
    /// cannot be asked now and said so before.
    func usable(_ text: String, kind: Kind, scene: ReviewScene) async -> Bool {
        await refused([(kind, text)], scene: scene).isEmpty
    }

    /// Before saving texts together: the kinds the service turns down, all asked about in one call.
    /// Empty texts are not asked about.
    func refused(_ texts: [(kind: Kind, text: String)], scene: ReviewScene) async -> Set<Kind> {
        let items = texts.map { Item(kind: $0.kind, text: Self.clean($0.text)) }.filter { !$0.text.isEmpty }
        guard !items.isEmpty else { return [] }
        switch await ask(items, scene) {
        case .refused(let kinds):
            remember(items.map { (Self.key($0.text, kind: $0.kind), !kinds.contains($0.kind)) })
            return kinds.intersection(items.map(\.kind))
        case .unavailable, .failed:
            return keptRefusals(items)
        }
    }

    /// When the service cannot be asked: those it turned down before.
    private func keptRefusals(_ items: [Item]) -> Set<Kind> {
        Set(items.filter { known[Self.key($0.text, kind: $0.kind)] == false }.map(\.kind))
    }

    // MARK: Kept on this device

    private struct Stored: Codable {
        var known: [String: Bool]
    }

    private func remember(_ answers: [(key: String, usable: Bool)]) {
        for answer in answers { known[answer.key] = answer.usable }
        guard let file, let data = try? JSONEncoder().encode(Stored(known: known)) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }

    static func clean(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The name is not kept, only this.
    static func key(_ name: String, kind: Kind) -> String {
        SHA256.hash(data: Data("\(kind.rawValue)\n\(name)".utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
