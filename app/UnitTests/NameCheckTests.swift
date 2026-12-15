import Foundation

/// `NameCheck`: only a plain answer that a text cannot be used stops it; no account, an error or no
/// answer lets it through. A text being saved is asked about every time; its answer is kept by a
/// hash, and holds when the service cannot be asked. Every call says where it was asked from.
@main
enum NameCheckTests {
    /// The service stand-in: what it answers for each text, every text it was asked about, and how
    /// many calls. A call fails or has no account when any of its texts does.
    enum Reply: Sendable { case ok, no, unavailable, failed }
    actor Service {
        var answers: [String: Reply]
        private(set) var asked: [String] = []
        private(set) var calls = 0
        private(set) var scenes: [ReviewScene] = []
        init(_ answers: [String: Reply]) { self.answers = answers }
        func ask(_ items: [NameCheck.Item], _ scene: ReviewScene) -> NameCheck.Answer {
            calls += 1
            scenes.append(scene)
            asked += items.map { "\($0.kind.rawValue):\($0.text)" }
            let replies = items.map { answers[$0.text] ?? .ok }
            if replies.contains(.failed) { return .failed }
            if replies.contains(.unavailable) { return .unavailable }
            return .refused(Set(zip(items, replies).filter { $0.1 == .no }.map(\.0.kind)))
        }
        func set(_ text: String, _ reply: Reply) { answers[text] = reply }
    }

    /// `precondition` takes no `await`: this does, and names the line that failed.
    static func expect(_ holds: Bool, line: Int = #line) {
        if !holds { fatalError("NameCheckTests: line \(line)") }
    }

    static func main() async {
        let folder = FileManager.default.temporaryDirectory.appending(path: "name-check-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "name-checks.json")
        let service = Service([
            "坏名字": .no,
            "没账号": .unavailable,
            "出错了": .failed,
        ])
        func checker() -> NameCheck {
            NameCheck(file: file) { items, scene in await service.ask(items, scene) }
        }
        let check = checker()

        // Let through: no account, a failed call, an empty name (not asked at all).
        expect(await check.usable("没账号", kind: .group, scene: .botProfile))
        expect(await check.usable("出错了", kind: .group, scene: .botProfile))
        expect(await check.usable("  ", kind: .group, scene: .botProfile))
        expect(await service.asked == ["group:没账号", "group:出错了"])
        // What was not answered is asked again the next time.
        expect(await check.usable("出错了", kind: .group, scene: .botProfile))
        expect(await service.asked.filter { $0 == "group:出错了" }.count == 2)

        // A plain no stops the name. Saving asks every time.
        expect(await !check.usable("坏名字", kind: .group, scene: .botProfile))
        expect(await !check.usable(" 坏名字\n", kind: .group, scene: .botProfile))
        expect(await check.usable("好名字", kind: .bot, scene: .botProfile))
        expect(await check.usable("好名字", kind: .bot, scene: .botProfile))
        expect(await service.asked.filter { $0 == "group:坏名字" }.count == 2)
        expect(await service.asked.filter { $0 == "bot:好名字" }.count == 2)
        // A group's answer is not a Bot's.
        _ = await check.usable("坏名字", kind: .bot, scene: .botProfile)
        expect(await service.asked.contains("bot:坏名字"))
        // The other texts are asked about by their own kind.
        expect(await !check.usable("坏名字", kind: .botInstructions, scene: .botProfile))
        expect(await service.asked.contains("bot_instructions:坏名字"))
        // Scene codes: lowercase snake_case, one per place.
        let codes = ReviewScene.allCases.map(\.rawValue)
        expect(Set(codes).count == codes.count && codes.allSatisfy { $0.range(of: "^[a-z]+(_[a-z]+)*$", options: .regularExpression) != nil })
        expect(NameCheck.Kind.bot.isName && NameCheck.Kind.group.isName && !NameCheck.Kind.groupNotice.isName)
        expect(NameCheck.Kind.groupBrief.ofTeam && !NameCheck.Kind.petName.ofTeam && NameCheck.Kind.petName.isLabel)

        // Texts saved together: one call; the answer names the kinds turned down, and each is kept.
        let calls = await service.calls
        let refused = await check.refused([(.bot, "研究员"), (.botRole, "坏名字"), (.botInstructions, "  "), (.botBrief, "整理新闻")], scene: .botCreate)
        expect(refused == [.botRole])
        expect(await service.calls == calls + 1)
        expect(await Array(service.asked.suffix(3)) == ["bot:研究员", "bot_role:坏名字", "bot_brief:整理新闻"])
        // Each call says where it was asked from.
        expect(await service.scenes.last == .botCreate)
        expect(await check.refused([(.groupNotice, " "), (.schedulePrompt, "")], scene: .botCreate).isEmpty)
        expect(await service.calls == calls + 1)

        // Kept on this device by a hash only, and read back by a new checker: what the service said
        // holds when it cannot be asked.
        let stored = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        expect(!stored.isEmpty && !stored.contains("坏名字") && !stored.contains("好名字"))
        let offline = checker()
        await service.set("坏名字", .failed)
        await service.set("好名字", .unavailable)
        // When the service cannot be asked, what it said before about each text holds.
        expect(await offline.refused([(.bot, "研究员"), (.botRole, "坏名字")], scene: .botCreate) == [.botRole])
        expect(await !offline.usable("坏名字", kind: .group, scene: .botProfile))
        expect(await offline.usable("好名字", kind: .bot, scene: .botProfile))
        await service.set("坏名字", .no)
        // What it says now wins: a review switched on there holds at once.
        let reopened = checker()
        await service.set("好名字", .no)
        expect(await !reopened.usable("好名字", kind: .bot, scene: .botProfile))
        await service.set("好名字", .ok)
        expect(await reopened.usable("好名字", kind: .bot, scene: .botProfile))

        print("let through, a plain no, texts saved together in one call, asked on every save, kept by hash passed")
    }
}
