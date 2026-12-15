import Foundation

// Whose a group's hidden Session is (`app/DshIOS/Browser/GroupMembers.swift`).
// Run with `scripts/test-swift-units.sh`.

@main
enum GroupMembersTests {
    static func main() {
        var failures = 0
        func expect<T: Equatable>(_ value: T, _ wanted: T, _ what: String) {
            if value == wanted { print("ok   \(what)") } else { failures += 1; print("FAIL \(what): \(value) ≠ \(wanted)") }
        }

        let a = GroupMembers.Member(id: "a", name: "大肥鱼")
        let b = GroupMembers.Member(id: "b", name: "小助手")
        let long = GroupMembers.Member(id: "l", name: "大肥鱼 · 二号")
        let members = [a, b]

        expect(GroupMembers.member(titled: "大肥鱼 · 周末计划", among: members)?.id, "a", "a member by the name ds-bot gave its Session")
        expect(GroupMembers.member(titled: "小助手 · 大肥鱼 · 群", among: members)?.id, "b", "a group named after another member")
        expect(GroupMembers.member(titled: "老名字 · 周末计划", among: members)?.id, nil, "a member renamed since")
        expect(GroupMembers.member(titled: "大肥鱼", among: members)?.id, nil, "a title without the group's name")
        expect(GroupMembers.member(titled: "大肥鱼 · 二号 · 群", among: members + [long])?.id, "l", "the longest name that fits")
        expect(GroupMembers.member(titled: "大肥鱼 · 群", among: members + [long])?.id, "a", "a shorter name still fits its own")
        let twin = GroupMembers.Member(id: "t", name: "大肥鱼")
        expect(GroupMembers.member(titled: "大肥鱼 · 群", among: members + [twin])?.id, nil, "two members of one name: no telling")
        expect(GroupMembers.member(titled: " · 群", among: [GroupMembers.Member(id: "e", name: "")])?.id, nil, "no empty name")

        expect(GroupMembers.name(inTitle: "老名字 · 周末计划", room: "周末计划"), "老名字", "the old name, before the group's")
        expect(GroupMembers.name(inTitle: "老 · 名字 · 周末计划", room: "周末计划"), "老 · 名字", "an old name with the separator in it")
        expect(GroupMembers.name(inTitle: "老名字 · 旧群名", room: "新群名"), "老名字", "a group renamed since")
        expect(GroupMembers.name(inTitle: "新会话", room: "群"), nil, "no name in a plain title")
        expect(GroupMembers.name(inTitle: " · 群", room: "群"), nil, "an empty name")

        expect(GroupMembers.speaker(["a"], others: [], among: members), "a", "the one speaking")
        expect(GroupMembers.speaker(["a", "b"], others: [], among: members), nil, "two speaking: no telling")
        expect(GroupMembers.speaker(["a", "b"], others: ["大肥鱼 · 群"], among: members), "b",
               "a speaker with a Session under its present name is not the renamed one's")
        expect(GroupMembers.speaker(["a", "b"], others: ["大肥鱼 · 群", "小助手 · 群"], among: members), nil, "none left")
        expect(GroupMembers.speaker(["gone"], others: [], among: members), nil, "not a member any more")
        expect(GroupMembers.speaker([], others: [], among: members), nil, "nobody speaking")

        if failures > 0 {
            print("\(failures) failed")
            exit(1)
        }
        print("all passed")
    }
}
