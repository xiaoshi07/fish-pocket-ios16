import SwiftUI

/// What a chat conversation cannot do (a PDF, a command, the phone's apps), the model says in a
/// sentence and then calls `open_in_agent` (engine/plugins/ios-host/chat-preset.mjs), which ends
/// its turn. This is that call: a button under the reply that opens a new conversation in Agent
/// mode with the user's message and files already in its composer, nothing sent.
struct AgentHandoffCard: View {
    static let tool = "open_in_agent"
    let call: ToolCall
    @Environment(\.conversationActions) private var actions
    @State private var opening = false

    static func handles(_ call: ToolCall) -> Bool { call.displayName == tool && !call.isError }

    var body: some View {
        if let handOff = actions.handOff {
            Button {
                Haptics.tap()
                opening = true
                handOff(call.id)
                // The new conversation takes over the screen; this only keeps a second tap from opening two.
                Task {
                    try? await Task.sleep(for: .seconds(2))
                    opening = false
                }
            } label: {
                Label("用 Agent 新开一个会话", systemImage: "arrow.right")
                    .font(.subheadline)
                    .foregroundStyle(Palette.ink)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 36)
                    .overlay(Capsule().strokeBorder(Palette.control))
                    .contentShape(Capsule())
                    .hitTarget()
            }
            .buttonStyle(.plain)
            .disabled(opening || !call.finished)
            .accessibilityHint("带上你刚才的话和文件，在 Agent 模式里继续")
        }
    }
}

/// The request a chat hands over: the user's message the button answers, and its files.
enum AgentHandoff {
    /// The user's message before the turn that holds `callId`; the latest one if the call is not
    /// in the timeline yet.
    static func request(before callId: String, in items: [TimelineItem]) -> (text: String, attachments: [Attachment])? {
        var last: (text: String, attachments: [Attachment])?
        for item in items {
            switch item {
            case .user(_, let text, let attachments, _):
                last = (text, attachments)
            case .assistant(_, let blocks, _, _):
                let holds = blocks.contains { if case .tool(let call) = $0 { call.id == callId } else { false } }
                if holds { return last }
            default:
                break
            }
        }
        return last
    }

    /// The attachments as files for a new composer, in a folder of their own that the composer
    /// removes once it has them. Nil when there is nothing to carry.
    static func files(_ attachments: [Attachment], from model: SessionModel) async -> SharedFiles? {
        guard !attachments.isEmpty else { return nil }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("handoff-\(UUID().uuidString)", isDirectory: true)
        guard (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) != nil else { return nil }
        var urls: [URL] = []
        for (index, attachment) in attachments.enumerated() {
            let name = fileName(attachment, index: index)
            let target = uniqueURL(in: folder, name: name)
            if let stored = attachment.storedPath {
                if (try? FileManager.default.copyItem(at: EnginePaths.real(stored), to: target)) != nil { urls.append(target) }
            } else if let data = await model.original(attachment), (try? data.write(to: target)) != nil {
                urls.append(target)
            }
        }
        guard !urls.isEmpty else {
            try? FileManager.default.removeItem(at: folder)
            return nil
        }
        return SharedFiles(urls: urls, folder: folder)
    }

    /// The file's own name; a picture without one is named for its type.
    private static func fileName(_ attachment: Attachment, index: Int) -> String {
        if let name = attachment.name, !name.isEmpty, !name.contains("/") { return name }
        let ext = switch attachment.mediaType {
        case "image/png": "png"
        case "image/gif": "gif"
        case "image/webp": "webp"
        case "image/heic": "heic"
        default: "jpg"
        }
        return "image-\(index + 1).\(ext)"
    }

    /// Two files of one name in a message stay two files.
    private static func uniqueURL(in folder: URL, name: String) -> URL {
        var url = folder.appendingPathComponent(name)
        var copy = 2
        while FileManager.default.fileExists(atPath: url.path) {
            let base = (name as NSString).deletingPathExtension
            let ext = (name as NSString).pathExtension
            url = folder.appendingPathComponent(ext.isEmpty ? "\(base) \(copy)" : "\(base) \(copy).\(ext)")
            copy += 1
        }
        return url
    }
}
