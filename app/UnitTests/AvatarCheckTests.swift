import Foundation

/// `AvatarCheck`: only an answer that a photo cannot be used, or to wait, stops it; an error or no
/// answer lets it through. A photo being saved is asked about every time, per kind; its answer is kept by
/// a hash, and holds when the service cannot be asked.
@main
enum AvatarCheckTests {
    /// The service stand-in: what it answers for each picture, and every picture it was asked about.
    actor Service {
        var answers: [String: AvatarCheck.Answer]
        private(set) var asked: [String] = []
        private(set) var scenes: [ReviewScene] = []
        init(_ answers: [String: AvatarCheck.Answer]) { self.answers = answers }
        func set(_ picture: String, _ answer: AvatarCheck.Answer) { answers[picture] = answer }
        func ask(_ kind: AvatarCheck.Kind, _ picture: String, _ scene: ReviewScene) -> AvatarCheck.Answer {
            asked.append("\(kind.rawValue):\(picture)")
            scenes.append(scene)
            return answers[picture] ?? .usable(true)
        }
    }

    /// `precondition` takes no `await`: this does, and names the line that failed.
    static func expect(_ holds: Bool, line: Int = #line) {
        if !holds { fatalError("AvatarCheckTests: line \(line)") }
    }

    static func main() async {
        let folder = FileManager.default.temporaryDirectory.appending(path: "avatar-check-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "avatar-checks.json")
        let bad = "data:image/jpeg;base64,BAD", good = "data:image/jpeg;base64,GOOD"
        let service = Service([bad: .usable(false), "data:image/jpeg;base64,ERR": .failed, "data:image/jpeg;base64,NONE": .unavailable,
                               "data:image/jpeg;base64,MANY": .limited])
        func checker() -> AvatarCheck { AvatarCheck(file: file) { kind, picture, scene in await service.ask(kind, picture, scene) } }
        let check = checker()

        // Let through: an error, no answer (a service without the call), nothing to check.
        expect(await check.usable("data:image/jpeg;base64,ERR", kind: .bot, scene: .botAvatar))
        expect(await check.usable("data:image/jpeg;base64,NONE", kind: .group, scene: .groupAvatar))
        expect(await check.usable("", kind: .bot, scene: .botAvatar))
        // Not kept: asked again the next time.
        expect(await check.usable("data:image/jpeg;base64,ERR", kind: .bot, scene: .botAvatar))
        expect(await service.asked.filter { $0 == "bot:data:image/jpeg;base64,ERR" }.count == 2)

        // Asked to wait: not used, nothing kept, asked again the next time.
        expect(await !check.usable("data:image/jpeg;base64,MANY", kind: .bot, scene: .botAvatar))
        expect(await check.decide("data:image/jpeg;base64,MANY", kind: .miniapp, scene: .miniAppIcon) == .tooMany)
        expect(await check.decide("data:image/jpeg;base64,ERR", kind: .miniapp, scene: .miniAppIcon) == .unknown)

        // A plain no stops the photo. Saving asks every time, per kind.
        expect(await !check.usable(bad, kind: .bot, scene: .botAvatar))
        expect(await !check.usable(bad, kind: .bot, scene: .botAvatar))
        expect(await check.usable(good, kind: .group, scene: .groupAvatar))
        expect(await service.scenes.last == .groupAvatar)
        expect(await check.usable(good, kind: .group, scene: .groupAvatar))
        expect(await service.asked.filter { $0 == "bot:\(bad)" }.count == 2)
        expect(await service.asked.filter { $0 == "group:\(good)" }.count == 2)
        _ = await check.usable(bad, kind: .group, scene: .groupAvatar)
        expect(await service.asked.contains("group:\(bad)"))

        // Kept on this device by a hash only, and read back by a new checker: what the service said
        // holds when it cannot be asked.
        let stored = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        expect(!stored.isEmpty && !stored.contains("BAD") && !stored.contains("GOOD"))
        let reopened = checker()
        await service.set(bad, .failed)
        await service.set(good, .failed)
        expect(await !reopened.usable(bad, kind: .bot, scene: .botAvatar))
        expect(await reopened.usable(good, kind: .group, scene: .groupAvatar))
        // What it says now wins: a photo let through before (the review off) is stopped once it is on.
        await service.set(good, .usable(false))
        expect(await !reopened.usable(good, kind: .group, scene: .groupAvatar))
        // Asked to wait about a picture said no to before: still not used, and the no is kept.
        await service.set(bad, .limited)
        expect(await reopened.decide(bad, kind: .bot, scene: .botAvatar) == .tooMany)
        await service.set(bad, .failed)
        expect(await reopened.decide(bad, kind: .bot, scene: .botAvatar) == .usable(false))
        let kept = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        expect(!kept.contains("MANY"))

        print("let through, a plain no, asked to wait, asked on every save, kept by hash per kind passed")
    }
}
