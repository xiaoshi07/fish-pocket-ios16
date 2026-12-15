import Foundation
import UniformTypeIdentifiers
import Combine

extension UTType {
    /// What 「导出 Bot」 writes (`docs/export-format.md`): JSON, with its own extension so an app
    /// that reads it can offer itself for it.
    static let fishPocketExport = UTType(exportedAs: "com.wsw.fishpocket.export", conformingTo: .json)
}

/// 设置 → 导出 Bot: the Bots the user picks (persona, look, voices, memory, their chat) as one JSON
/// file to keep or to open in another app. The format is `docs/export-format.md`; everything is
/// read through the calls the app's own pages use.
@MainActor
final class DataExport: ObservableObject  {
    static let format = "fish-pocket-export"
    /// Bumped only when a field changes its meaning; added fields keep it.
    static let version = 1

    enum Phase: Equatable {
        case idle
        case working(String, Double)
        case finished(URL)
        case failed(String)
    }

    @Published private(set) var phase: Phase = .idle
    private unowned let app: AppModel
    private var task: Task<Void, Never>?

    init(app: AppModel) { self.app = app }

    var running: Bool {
        if case .working = phase { return true }
        return false
    }

    func start(bots: [String]) {
        task?.cancel()
        phase = .working(String(localized: "准备中…"), 0)
        task = Task { await run(bots: bots) }
    }

    func cancel() {
        task?.cancel()
        task = nil
        if running { phase = .idle }
    }

    /// The written file goes with the page that made it.
    func discard() {
        if case .finished(let url) = phase { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        phase = .idle
    }

    private func run(bots: [String]) async {
        let team = app.botTeam
        let total = Double(max(bots.count, 1))
        var done = 0.0
        var botRows: [JSON] = []
        var teamMemory: [JSON] = []
        var teamSeen = Set<String>()
        do {
            for id in bots {
                guard let bot = team.bot(id) else { continue }
                phase = .working(String(localized: "正在整理\(bot.name)…"), done / total)
                var own: [JSON] = []
                // The memory panel's list, without asking for its summary (that would run a model).
                let memory = try await team.call("memory-view", ["botId": .string(id)])
                for entry in memory["entries"].array {
                    guard let text = entry["text"].string, !text.isEmpty else { continue }
                    var row: [String: JSON] = ["text": .string(text), "topic": entry["topic"].string.map(JSON.string) ?? .null]
                    if let added = entry["added"].string { row["added"] = .string(added) }
                    if entry["scope"].string == "team" {
                        if teamSeen.insert(text).inserted { teamMemory.append(.object(row)) }
                    } else {
                        own.append(.object(row))
                    }
                }
                botRows.append(.object(try await row(of: bot, memory: own)))
                done += 1
                try Task.checkCancellation()
            }
            phase = .working(String(localized: "正在写入文件…"), 1)
            let info = Bundle.main.infoDictionary
            let document: JSON = [
                "format": .string(Self.format),
                "version": .number(Double(Self.version)),
                "exportedAt": .string(Self.time(Date())),
                "notice": .string(AIMark.words),
                "app": [
                    "name": "Fish Pocket",
                    "version": .string(info?["CFBundleShortVersionString"] as? String ?? ""),
                    "build": .string(info?["CFBundleVersion"] as? String ?? ""),
                ],
                "bots": .array(botRows),
                "teamMemory": .array(teamMemory),
            ]
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
            // The AI label is the mainland edition's: the global edition's file has no `notice`.
            let data = try encoder.encode(AIMark.applies ? document : .object(document.object.filter { $0.key != "notice" }))
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("export-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appendingPathComponent(String(localized: "Fish Pocket 导出 \(Self.day(Date()))") + ".fishpocket")
            try data.write(to: file, options: .atomic)
            Haptics.success()
            phase = .finished(file)
        } catch is CancellationError {
            phase = .idle
        } catch {
            guard !Task.isCancelled else { phase = .idle; return }
            Haptics.error()
            phase = .failed(String(localized: "导出失败：\(error.localizedDescription)"))
        }
    }

    // MARK: Bots

    private func row(of bot: BotInfo, memory: [JSON]) async throws -> [String: JSON] {
        let team = app.botTeam
        var row: [String: JSON] = [
            "id": .string(bot.id),
            "name": .string(bot.name),
            "role": .string(bot.role),
            "main": .bool(team.isMain(bot)),
            "instructions": .string(bot.instructions),
            "memory": .array(memory),
            "chat": .array(try await chat(of: bot)),
        ]
        if let color = bot.colorKey { row["color"] = .string(color) }
        if let image = bot.avatarImage {
            row["avatar"] = ["image": .string(image)]
        } else if let shape = bot.json["avatar"]["shape"].string {
            row["avatar"] = ["shape": .string(shape)]
        }
        var voices: [String: JSON] = [:]
        if let voice = VoiceChoices.shared.callVoice(of: .bot(bot.id)) { voices["call"] = .string(voice.id) }
        if let voice = VoiceChoices.shared.readingVoice(of: .bot(bot.id)) { voices["reading"] = .string(voice.rawValue) }
        if !voices.isEmpty { row["voices"] = .object(voices) }
        return row
    }

    /// Everything said in a Bot's own chat, oldest first: what the user and it wrote. `chat` pages
    /// back through every part of it (ds-bot moves a long chat to a fresh Session and keeps the
    /// old ones), so a page with no cursor left is the first part's start.
    private func chat(of bot: BotInfo) async throws -> [JSON] {
        var items: [JSON] = []
        var cursor: JSON = .null
        for _ in 0..<5_000 {
            var payload: [String: JSON] = ["botId": .string(bot.id)]
            if !cursor.isNull { payload["cursor"] = cursor }
            let page: JSON
            do {
                page = try await app.botTeam.call("chat", .object(payload))
            } catch let error as EngineError where cursor.isNull && error.detail["message"].string?.hasSuffix("not found") == true {
                // A Bot nobody has talked to yet (a fresh install's Main Bot) has no Session for
                // its chat until the first message: nothing to export, not a failed export.
                return []
            }
            items = page["items"].array + items
            cursor = page["cursor"]
            if cursor.isNull { break }
            try Task.checkCancellation()
        }
        return items.compactMap { item -> JSON? in
            guard let kind = item["kind"].string, kind == "user" || kind == "bot" else { return nil }
            var text = Self.masked(item["text"].string ?? "")
            let images = item["images"].int ?? 0
            if images > 0 { text += (text.isEmpty ? "" : "\n") + String(localized: "[图片 ×\(images)]") }
            guard !text.isEmpty else { return nil }
            var row: [String: JSON] = ["role": .string(kind), "text": .string(text)]
            if let time = item["time"].double { row["time"] = .string(Self.time(Date(timeIntervalSince1970: time / 1000))) }
            if images > 0 { row["images"] = .number(Double(images)) }
            return .object(row)
        }
    }

    // MARK: Text

    /// Keys and tokens drawn as dots, as a shared conversation shows them: a file that may travel
    /// does not carry them.
    private static func masked(_ text: String) -> String { SecretMask.masked(text) ?? text }

    static func time(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }

    static func day(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }
}
