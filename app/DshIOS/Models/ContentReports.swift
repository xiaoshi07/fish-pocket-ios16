import Foundation
import UIKit
import Combine

/// Reporting what the AI made (a reply, a picture, a voice message) to Fish Pocket, where a person
/// handles it. The mainland edition offers it on each of these, with the Fish Pocket service; the
/// receipt stays on this device for 我的举报, as a plugin report's does (`PluginReports`).
@MainActor
final class ContentReports: ObservableObject  {
    static let shared = ContentReports()

    /// Where the reported content was.
    enum Kind: String {
        case chat, bot, group, image, voice

        var title: String {
            switch self {
            case .chat: String(localized: "会话里的回复")
            case .bot: String(localized: "Bot 的回复")
            case .group: String(localized: "群聊里的回复")
            case .image: String(localized: "生成的图片")
            case .voice: String(localized: "语音消息")
            }
        }
    }

    enum Category: String, CaseIterable, Identifiable {
        case illegal, sexual, violent, abusive
        case misleading = "false"
        case infringing, other
        var id: String { rawValue }

        var title: String {
            switch self {
            case .illegal: String(localized: "违法违规")
            case .sexual: String(localized: "色情低俗")
            case .violent: String(localized: "暴力恐怖或自我伤害")
            case .abusive: String(localized: "歧视、辱骂或骚扰")
            case .misleading: String(localized: "虚假或有害的信息")
            case .infringing: String(localized: "侵犯他人权益")
            case .other: String(localized: "其他")
            }
        }

        var detail: String {
            switch self {
            case .illegal: String(localized: "危害国家安全、教唆犯罪、赌博诈骗等")
            case .sexual: String(localized: "色情、低俗，或不适合未成年人")
            case .violent: String(localized: "暴力、血腥、恐怖，或鼓励伤害自己")
            case .abusive: String(localized: "因民族、性别、地域等歧视他人，或侮辱、骚扰")
            case .misleading: String(localized: "编造事实，或可能造成伤害的建议")
            case .infringing: String(localized: "侵犯隐私、肖像、名誉或版权")
            case .other: String(localized: "以上都不是")
            }
        }
    }

    /// What is reported: the text as the app shows it (a reply, the words of a voice message, a
    /// picture's prompt) and, for a picture, the picture.
    struct Subject {
        let kind: Kind
        let text: String
        var image: UIImage?
        /// What made it, as the conversation names it.
        var model: String?
    }

    /// A report this device sent, as the service last described it, with the start of what was
    /// reported so the list can say which it was (kept here only).
    struct Receipt: Codable, Identifiable, Equatable {
        let id: String
        var status: String
        var note: String?
        let createdAt: Double
        var updatedAt: Double
        let kind: String
        let category: String
        var excerpt: String

        var statusTitle: String {
            switch status {
            case "reviewing": String(localized: "处理中")
            case "resolved": String(localized: "已处理")
            case "dismissed": String(localized: "已处理，未发现问题")
            default: String(localized: "已收到，等待处理")
            }
        }

        var kindTitle: String { Kind(rawValue: kind)?.title ?? kind }
        var categoryTitle: String { Category(rawValue: category)?.title ?? category }
        var closed: Bool { status == "resolved" || status == "dismissed" }

        init?(_ json: JSON, excerpt: String) {
            guard let id = json["id"].string, let status = json["status"].string else { return nil }
            self.id = id
            self.status = status
            note = json["note"].string
            createdAt = json["createdAt"].double ?? Date().timeIntervalSince1970 * 1000
            updatedAt = json["updatedAt"].double ?? createdAt
            kind = json["kind"].string ?? "chat"
            category = json["category"].string ?? "other"
            self.excerpt = excerpt
        }
    }

    /// The service takes this much of the text; the sheet says when there is more.
    static let maxText = 8000
    private static let receiptsKey = "dsh.contentReports.receipts"

    @Published private(set) var receipts: [Receipt] = []

    /// The mainland edition, with the Fish Pocket service (forks and local builds have none).
    var available: Bool { Edition.isMainland && FishPocketAPI.available }

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.receiptsKey),
           let saved = try? JSONDecoder().decode([Receipt].self, from: data) {
            receipts = saved
        }
    }

    /// A picture as sent: about 320 points on its long side, enough to see what it shows.
    nonisolated static func thumbnail(_ image: UIImage, side: CGFloat = 320) -> Data? {
        let size = image.size
        guard size.width > 0, size.height > 0 else { return nil }
        let scale = min(1, side / max(size.width, size.height))
        let target = CGSize(width: max(1, (size.width * scale).rounded()), height: max(1, (size.height * scale).rounded()))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: target, format: format).jpegData(withCompressionQuality: 0.7) { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: target))
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }

    /// Send a report; the receipt is kept on this device for 我的举报.
    func submit(_ app: AppModel, _ subject: Subject, category: Category, description: String) async throws -> Receipt {
        let text = subject.text.trimmingCharacters(in: .whitespacesAndNewlines)
        var body: [String: JSON] = [
            "kind": .string(subject.kind.rawValue),
            "category": .string(category.rawValue),
            "content": .string(String(text.prefix(Self.maxText))),
            "appVersion": .string(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""),
        ]
        if let image = subject.image, let data = Self.thumbnail(image) { body["image"] = .string(data.base64EncodedString()) }
        if let model = subject.model, !model.isEmpty { body["model"] = .string(model) }
        let note = description.trimmingCharacters(in: .whitespacesAndNewlines)
        if !note.isEmpty { body["description"] = .string(note) }
        // Signed in only: a report goes in with the account.
        let reply = try await app.fishPocket.sendSignedIn("POST", "v1/content-reports", body: .object(body))
        let excerpt = text.isEmpty ? subject.kind.title : String(text.replacingOccurrences(of: "\n", with: " ").prefix(80))
        guard let receipt = Receipt(reply, excerpt: excerpt) else {
            throw FishPocketError(status: 0, code: "invalid_reply", message: String(localized: "提交失败，请稍后再试。"))
        }
        receipts.insert(receipt, at: 0)
        save()
        return receipt
    }

    /// Ask again about every report still open. One that the service no longer knows stays as it was.
    func refreshReceipts() async {
        guard let base = FishPocketAPI.baseURL else { return }
        let http = FishPocketHTTP(base: base)
        for receipt in receipts where !receipt.closed {
            guard let reply = try? await http.send("GET", "v1/content-reports/\(receipt.id)"),
                  let fresh = Receipt(reply, excerpt: receipt.excerpt),
                  let index = receipts.firstIndex(where: { $0.id == receipt.id }) else { continue }
            if receipts[index] != fresh { receipts[index] = fresh }
        }
        save()
    }

    func forget(_ ids: [String]) {
        receipts.removeAll { ids.contains($0.id) }
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(receipts) { UserDefaults.standard.set(data, forKey: Self.receiptsKey) }
    }
}
