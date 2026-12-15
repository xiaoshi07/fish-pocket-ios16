import Foundation

/// Whose a group's hidden Session is (#342). ds-bot runs each member of a group in a hidden Session
/// of its own there (one per member per group, and a fresh one each time the member's part there
/// moves on), and keeps which is whose to itself: its `state` lists them flat, under `rooms[].parts`.
/// A browser is its Session's (`BrowserOwnership`), so a group chat finds here whose each one is.
///
/// - ds-bot names the Session `名字 · 群名` when it makes it, with the member's name of the time. So
///   while that name is still the member's, the title says whose it is; the app keeps the answer, and
///   a member renamed later is still known (`GroupSessionOwners`).
/// - A Session the app first looks at after its member was renamed is told by who is speaking in the
///   group when it uses the browser (`room-progress`): it is at work then, so it is its member's
///   newest Session. A speaker with a Session there that already carries its present name has a newer
///   one than this, so it is not this one's; if one speaker is left, it is.
///
/// Kept free of the app's types, so the rules can be checked on their own
/// (`app/UnitTests/GroupMembersTests.swift`).
enum GroupMembers {
    struct Member: Equatable {
        let id: String
        let name: String
    }

    static let separator = " · "

    /// The member whose present name heads `title`. Nil when none does, or when two members share
    /// the name: then the title cannot tell them apart. A name may begin another's (`A`, `A · B`):
    /// the longest that fits is the one.
    static func member(titled title: String, among members: [Member]) -> Member? {
        let fitting = members.filter { !$0.name.isEmpty && title.hasPrefix($0.name + separator) }
        guard let longest = fitting.map(\.name.count).max() else { return nil }
        let found = fitting.filter { $0.name.count == longest }
        return found.count == 1 ? found[0] : nil
    }

    /// The name a title gives when no member has it any more: what comes before ` · 群名`.
    static func name(inTitle title: String, room: String) -> String? {
        var name = title
        if !room.isEmpty, name.hasSuffix(separator + room) {
            name.removeLast(room.count + separator.count)
        } else if let cut = name.range(of: separator) {
            name = String(name[..<cut.lowerBound])
        } else {
            return nil
        }
        return name.isEmpty ? nil : name
    }

    /// The member at work in a Session whose title no longer says whose it is: the one speaker that
    /// has no other Session in the group already carrying its present name. `others` are the titles
    /// of the group's other hidden Sessions.
    static func speaker(_ speaking: [String], others: [String], among members: [Member]) -> String? {
        let named = Set(others.compactMap { member(titled: $0, among: members)?.id })
        let left = Set(speaking).subtracting(named).filter { id in members.contains { $0.id == id } }
        return left.count == 1 ? left.first : nil
    }
}
