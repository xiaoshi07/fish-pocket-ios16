import PhotosUI
import SwiftUI

/// One text of a Bot or a group, edited on its own page: 保存 in the bar, the keyboard up.
struct BotTextPage: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    let title: LocalizedStringKey
    let value: String
    var limit: Int?
    var multiline = false
    var placeholder: LocalizedStringKey = ""
    /// Empty is a value of its own (cleared), not a missing one.
    var optional = false
    var note: LocalizedStringKey?
    /// Checked before it is saved (`NameCheck`), signed in first, and kept off when it cannot be used.
    var checked: NameCheck.Kind?
    let save: (String) async -> Bool

    @State private var text = ""
    @State private var saving = false
    /// The service said the text typed cannot be used.
    @State private var refused = false
    @FocusState private var focused: Bool

    var body: some View {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let over = limit.map { trimmed.count > $0 } ?? false
        Form {
            Section {
                if multiline {
                    TextField(placeholder, text: $text, axis: .vertical)
                        .lineLimit(6...)
                        .focused($focused)
                } else {
                    TextField(placeholder, text: $text)
                        .focused($focused)
                        .submitLabel(.done)
                        .onSubmit { if canSave(trimmed, over: over) { commit(trimmed) } }
                }
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    if let note { Text(note) }
                    if let limit, over { Text("最多 \(limit) 个字").foregroundStyle(Palette.removed) }
                    if refused, let checked { Text(checked.refusalText).foregroundStyle(Palette.removed) }
                }
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .saveToolbar(canSave: canSave(trimmed, over: over), saving: saving) { commit(trimmed) }
        .onAppear { text = value; focused = true }
        .dshOnChangeValue(of: text) { _ in refused = false }
    }

    private func canSave(_ trimmed: String, over: Bool) -> Bool {
        !over && trimmed != value && (optional || !trimmed.isEmpty)
    }

    private func commit(_ trimmed: String) {
        saving = true
        Task {
            // A text of its own is checked, signed in first (mainland edition); cleared is not.
            if let checked {
                guard let turnedDown = await NameCheck.review([(checked, trimmed)], scene: checked.ofGroup ? .groupProfile : .botProfile, app: app) else {
                    saving = false
                    return
                }
                if !turnedDown.isEmpty {
                    saving = false
                    refused = true
                    Haptics.warning()
                    return
                }
            }
            let done = await save(trimmed)
            saving = false
            if done { Haptics.success(); dismiss() }
        }
    }
}

/// What the Bot may do without asking: DSH's permission presets.
struct BotPermissionPage: View {
    @EnvironmentObject private var app: AppModel
    let botId: String
    @State private var saving: String?
    @State private var confirmingFullAccess = false

    var body: some View {
        let team = app.botTeam
        let bot = team.bot(botId)
        let current = bot?.permission ?? team.defaultPermission
        List {
            Section {
                ForEach(team.permissionOptions, id: \.["value"]) { option in
                    let value = option["value"].string ?? ""
                    Button {
                        guard bot != nil, value != current else { return }
                        if value == "danger-full-access" { confirmingFullAccess = true } else { choose(value) }
                    } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(SettingsView.permissionName(option)).foregroundStyle(Palette.ink)
                                if let detail = option["description"].string { Text(detail).font(.caption).foregroundStyle(Palette.secondary) }
                            }
                            Spacer()
                            if saving == value { ProgressView() } else if current == value { Image(systemName: "checkmark").foregroundStyle(Palette.ink) }
                        }
                    }
                    .disabled(saving != nil)
                }
            } footer: {
                Text("在它自己的私聊和群聊里都按这个权限工作；群聊另设了权限的，按群聊的。")
            }
            .groupedRow()
        }
        .groupedList()
        .navigationTitle("权限")
        .navigationBarTitleDisplayMode(.inline)
        .alert("给\(bot?.name ?? "")完全权限？", isPresented: $confirmingFullAccess) {
            Button("取消", role: .cancel) {}
            Button("启用", role: .destructive) { choose("danger-full-access") }
        } message: {
            Text("它改文件、跑命令都不再先问你，包括定时任务到点时。只在信任它要做的事时使用。")
        }
    }

    private func choose(_ value: String) {
        guard let bot = app.botTeam.bot(botId) else { return }
        saving = value
        // Alone: the plugin checks a preset after the other fields of the same call.
        Task { await app.botTeam.update(bot, ["permission": .string(value)]); saving = nil }
    }
}

/// A Bot's look: a photo of its own, or its colour behind its initial.
struct BotAppearanceSheet: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    let botId: String
    @State private var photo: PhotosPickerItem?
    @State private var saving = false
    /// Photos used before (ds-bot's avatar library): `{id, name, image}`, newest first.
    @State private var library: [JSON] = []

    var body: some View {
        let team = app.botTeam
        NavigationStack {
            if let bot = team.bot(botId) {
                List {
                    Section {
                        HStack {
                            Spacer()
                            BotAvatar(bot: bot, size: 96, live: true)
                            Spacer()
                        }
                        .listRowBackground(Color.clear)
                    }
                    Section {
                        PhotosPicker(selection: $photo, matching: .images) { Label("选一张照片", systemImage: "photo") }
                        if bot.avatarImage != nil || (team.isMain(bot) && !team.usesAppMark(bot)) {
                            Button(team.isMain(bot) && bot.id == team.mainBotId ? "恢复默认形象" : "移除照片", role: .destructive) {
                                save(bot, avatar: team.isMain(bot) && bot.id == team.mainBotId ? ["shape": "whale"] : .null)
                            }
                        }
                    }
                    .groupedRow()
                    if !library.isEmpty {
                        Section("用过的照片") {
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 5), spacing: 10) {
                                ForEach(library, id: \.["id"]) { item in
                                    if let url = item["image"].string, let image = BotPicture.image(url) {
                                        Button { usePhoto(bot, url) } label: {
                                            Image(uiImage: image).resizable().scaledToFill()
                                                .frame(width: 52, height: 52).clipShape(Circle())
                                                .overlay(Circle().stroke(Palette.ink, lineWidth: bot.avatarImage == url ? 2.5 : 0).padding(-3))
                                        }
                                        .buttonStyle(.plain)
                                        .contextMenu {
                                            Button("从照片库移除", systemImage: "trash", role: .destructive) { Task { await remove(item) } }
                                        }
                                    }
                                }
                            }
                            .padding(.vertical, 6)
                        }
                        .groupedRow()
                    }
                    Section {
                        BotLookPicker(shape: Binding(get: {
                            // A photo, or the main Bot's mascot, is none of these looks.
                            bot.avatarImage != nil || team.usesAppMark(bot) ? nil : team.character(of: bot).id
                        }, set: { shape in
                            if let shape { save(bot, avatar: ["shape": .string(shape)]) }
                        }), color: Binding(get: { bot.colorKey }, set: { key in if let key { colour(bot, key) } }))
                    } header: { Text("内置形象") } footer: { Text("选一个形状，再配一个颜色。") }
                    .groupedRow()
                }
                .groupedList()
                .disabled(saving)
                .navigationTitle("头像")
                .navigationBarTitleDisplayMode(.inline)
                .closeButton(dismiss)
                .dshOnChangeValue(of: photo) { item in
                    guard let item else { return }
                    Task {
                        defer { photo = nil }
                        guard let data = try? await item.loadTransferable(type: Data.self), let url = BotPicture.dataURL(from: data) else {
                            app.showToast(String(localized: "这张照片读不出来"), tone: .warning)
                            return
                        }
                        // Signed in and checked first (mainland edition): a photo turned down is not kept.
                        guard await AvatarCheck.approve(url, kind: .bot, scene: .botAvatar, app: app) else { return }
                        // Kept in the library too, for the team's other Bots.
                        _ = try? await team.call("avatar-import", ["items": [["name": "photo", "image": .string(url)]]])
                        save(bot, avatar: ["image": .string(url)])
                        await loadLibrary()
                    }
                }
                .task { await loadLibrary() }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func loadLibrary() async {
        if let value = try? await app.botTeam.call("avatar-library", ["limit": 48]) { library = value["items"].array }
    }

    private func remove(_ item: JSON) async {
        _ = try? await app.botTeam.call("avatar-delete", ["id": item["id"]])
        await loadLibrary()
    }

    private func colour(_ bot: BotInfo, _ key: String) {
        guard key != bot.colorKey else { return }
        Haptics.select()
        Task { await app.botTeam.update(bot, ["color": .string(key)]) }
    }

    /// A photo from the library: signed in and checked first, as a new one is.
    private func usePhoto(_ bot: BotInfo, _ url: String) {
        Task {
            guard await AvatarCheck.approve(url, kind: .bot, scene: .botAvatar, app: app) else { return }
            save(bot, avatar: ["image": .string(url)])
        }
    }

    private func save(_ bot: BotInfo, avatar: JSON) {
        saving = true
        Task {
            await app.botTeam.update(bot, ["avatar": avatar])
            saving = false
        }
    }
}
