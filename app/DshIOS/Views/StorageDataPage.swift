import SwiftUI

/// 存储空间 → 对话数据: what the conversation itself takes, by file or by conversation. Size only:
/// attachments are shared by every message that carries them and the engine cannot delete a
/// session, so nothing here is removed.
struct DataPage: View {
    @EnvironmentObject private var app: AppModel

    @State private var attachments: [StorageFootprint.StoredAttachment] = []
    @State private var conversations: [StoredConversation] = []
    @State private var loading = true

    /// What one conversation takes as the user sees it: a conversation with its subagents, a Bot's
    /// chat over all its sessions, or a group.
    struct StoredConversation: Identifiable {
        let id: String
        let title: String
        let size: Int64
    }

    private var attachmentsTotal: Int64 { attachments.reduce(0) { $0 + $1.size } }
    private var conversationsTotal: Int64 { conversations.reduce(0) { $0 + $1.size } }

    var body: some View {
        List {
            Section {
                NavigationLink {
                    AttachmentSizesPage(items: attachments)
                } label: {
                    row("按文件大小排序",
                        detail: loading ? String(localized: "正在统计…") : String(localized: "\(attachments.count) 个文件"),
                        size: attachmentsTotal)
                }
                NavigationLink {
                    ConversationSizesPage(rows: conversations)
                } label: {
                    row("按对话大小排序",
                        detail: loading ? String(localized: "正在统计…") : String(localized: "\(conversations.count) 个对话"),
                        size: conversationsTotal)
                }
            } footer: {
                Text("附件、会话记录和发出的动图是对话内容本身，这里只显示占用。")
            }
        }
        .navigationTitle("对话数据")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func row(_ title: LocalizedStringKey, detail: String, size: Int64) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundStyle(Palette.ink)
                Text(detail).font(.caption).foregroundStyle(Palette.secondary)
            }
            Spacer(minLength: 8)
            Text(StorageFootprint.text(size))
                .foregroundStyle(Palette.secondary)
                .monospacedDigit()
        }
    }

    private func load() async {
        attachments = await StorageFootprint.StoredAttachment.scan()
        let sessions = await StorageFootprint.sessionSizes()
        var sizes: [String: (title: String, size: Int64)] = [:]
        for session in sessions {
            let (key, title) = owner(of: session.id)
            sizes[key, default: (title, 0)].size += session.size
        }
        conversations = sizes.map { StoredConversation(id: $0.key, title: $0.value.title, size: $0.value.size) }
            .sorted { $0.size > $1.size }
        loading = false
    }

    /// The row a session's size goes to. Sessions the app does not list (deleted, or kept by a
    /// plugin) share one row.
    private func owner(of session: String) -> (key: String, title: String) {
        let place = app.place(of: session)
        if case .session(let id) = place, app.sessions[id] == nil {
            return ("other", String(localized: "其他对话"))
        }
        return ("\(place)", app.title(of: place))
    }
}

/// Every attachment on the phone, biggest first. A file shows the name it was sent under; a
/// picture has none, so it shows its type.
struct AttachmentSizesPage: View {
    let items: [StorageFootprint.StoredAttachment]

    var body: some View {
        List {
            if items.isEmpty {
                Section { Text("没有附件。").foregroundStyle(Palette.secondary) }
            } else {
                Section {
                    ForEach(items) { item in
                        HStack(spacing: 12) {
                            Image(systemName: item.kind.symbol)
                                .font(.callout)
                                .foregroundStyle(Palette.secondary)
                                .frame(width: 22)
                            VStack(alignment: .leading, spacing: 2) {
                                Group {
                                    if let name = item.name { Text(verbatim: name) } else { Text(item.kind.title) }
                                }
                                .foregroundStyle(Palette.ink)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                Text(item.stored, format: .dateTime.year().month().day())
                                    .font(.caption2)
                                    .foregroundStyle(Palette.faint)
                            }
                            Spacer(minLength: 8)
                            Text(StorageFootprint.text(item.size))
                                .foregroundStyle(Palette.secondary)
                                .monospacedDigit()
                        }
                    }
                } footer: {
                    Text("图片在库里不保留文件名，只显示类型。同一个文件发过多次只存一份。")
                }
            }
        }
        .navigationTitle("按文件大小排序")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Every conversation's records, biggest first. Attachments are counted on the other page.
struct ConversationSizesPage: View {
    let rows: [DataPage.StoredConversation]

    var body: some View {
        List {
            if rows.isEmpty {
                Section { Text("没有对话。").foregroundStyle(Palette.secondary) }
            } else {
                Section {
                    ForEach(rows) { row in
                        HStack(spacing: 8) {
                            Text(row.title)
                                .foregroundStyle(Palette.ink)
                                .lineLimit(1)
                            Spacer(minLength: 8)
                            Text(StorageFootprint.text(row.size))
                                .foregroundStyle(Palette.secondary)
                                .monospacedDigit()
                        }
                    }
                } footer: {
                    Text("只算对话记录，附件在「按文件大小排序」里。")
                }
            }
        }
        .navigationTitle("按对话大小排序")
        .navigationBarTitleDisplayMode(.inline)
    }
}
