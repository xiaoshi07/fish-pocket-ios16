import PhotosUI
import SwiftUI

/// The Agent preset a Bot's Sessions start from: ds-bot lists them (`presets`) and keeps the
/// Bot's as `agentPreset` (`update-bot`, null for DS Bot's default). A preset DS Bot cannot run a
/// Bot on, one that replaces the Bot's own prompt, is listed greyed with the reason. A part keeps
/// the preset it was made with: on a change ds-bot moves each of the Bot's chats, its groups too,
/// on to a fresh part at its next idle moment. With no Bot, the preset new Bots start from
/// (`prefs.defaultBotPreset`, 0.4.7): a create that names none takes it, and one that has since
/// gone or broken is skipped for DS Bot's default.
struct BotPresetPage: View {
    @EnvironmentObject private var app: AppModel
    /// nil: the preset for new Bots.
    var botId: String?
    @State private var answer: JSON = .null
    @State private var failure: String?
    @State private var saving = false

    var body: some View {
        let saved = botId.map { app.botTeam.bot($0)?.agentPreset } ?? app.botTeam.prefs["defaultBotPreset"].string
        let presets = answer["presets"].array
        List {
            Section {
                if let failure {
                    Text(failure).font(.footnote).foregroundStyle(Palette.removed)
                } else if answer.isNull {
                    ProgressView().frame(maxWidth: .infinity)
                } else {
                    row(id: nil, name: defaultName, detail: defaultDetail(presets), usable: true, picked: saved == nil)
                    ForEach(presets, id: \.["id"]) { preset in
                        let id = preset["id"].string ?? ""
                        let broken = Self.broken(preset)
                        row(id: id, name: presetDisplayName(preset), detail: broken ?? Self.description(preset), usable: broken == nil, picked: saved == id)
                    }
                    if let saved, !presets.contains(where: { $0["id"].string == saved }) {
                        row(id: saved, name: String(localized: "找不到这个预设"), detail: String(localized: "换一个，它才能接着干活。"), usable: false, picked: true)
                    }
                }
            } footer: {
                if botId == nil {
                    Text("新建的 Bot 用这个预设干活，之后在它自己的资料页里还能换。已有的 Bot 不变。")
                } else {
                    Text("预设决定它用哪些工具和提示词干活。改了之后，它一空下来就换一段新的对话，群聊里也一样，之前的对话还能往前翻。")
                }
            }
            .groupedRow()
        }
        .groupedList()
        .disabled(saving)
        .navigationTitle(botId == nil ? "新 Bot 的 Agent 预设" : "Agent 预设")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
    }

    /// The preset a Bot's page names: its own, or 默认.
    static func name(of saved: String?) -> String {
        guard let saved else { return String(localized: "默认") }
        return presetDisplayName(["id": .string(saved)])
    }

    /// ds-bot's default, DSH's standard preset unless the profile has none.
    private var defaultName: String {
        let id = answer["dsBotDefault"]["id"].string ?? "standard"
        let name = id == "standard" ? presetDisplayName(["id": "standard"]) : answer["dsBotDefault"]["name"].string ?? id
        return String(localized: "DS Bot 默认（\(name)）")
    }

    /// What the default comes to here: the standard preset, another one in its place, or none a Bot can use.
    private func defaultDetail(_ presets: [JSON]) -> String? {
        let meta = answer["dsBotDefault"]
        guard !meta.isNull else { return Self.description(["id": "standard"]) }
        let effective = meta["effective"]
        if effective.isNull { return String(localized: "标准模式用不了，由 DSH 选一个预设。") }
        if effective["usable"].bool != true { return String(localized: "默认的预设不能用在 Bot 上，换一个。") }
        let id = effective["id"].string ?? ""
        if id != (meta["id"].string ?? "standard") {
            let name = presets.first { $0["id"].string == id }.map(presetDisplayName) ?? effective["name"].string ?? id
            return String(localized: "标准模式用不了，现在改用\(name)。")
        }
        return Self.description(["id": .string(id)])
    }

    private static func description(_ preset: JSON) -> String? {
        if let own = AgentPresetCatalog.ownCopy(preset["id"].string ?? "") { return own.description }
        if let text = localized(preset["description"]), !text.isEmpty { return text }
        return AgentPresetCatalog.shippedCopy(preset["id"].string ?? "")?.description
    }

    /// Why DS Bot will not run a Bot on this preset; nil when it will.
    private static func broken(_ preset: JSON) -> String? {
        let value = preset["broken"]
        if value.isNull || value.bool == false { return nil }
        if value.string == "DS Bot needs the Bot's own prompt, which this preset replaces" {
            return String(localized: "这个预设会换掉 Bot 自己的身份和说明，不能用在 Bot 上。")
        }
        return String(localized: "这个预设启动不了。")
    }

    private func row(id: String?, name: String, detail: String?, usable: Bool, picked: Bool) -> some View {
        Button { pick(id, usable: usable) } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).foregroundStyle(usable ? Palette.ink : Palette.faint)
                    if let detail { Text(detail).font(.caption).foregroundStyle(Palette.secondary) }
                }
                Spacer()
                if picked { Image(systemName: "checkmark").foregroundStyle(Palette.ink) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func pick(_ id: String?, usable: Bool) {
        guard usable else { return }
        let value = id.map(JSON.string) ?? .null
        if let botId {
            guard let bot = app.botTeam.bot(botId), bot.agentPreset != id else { return }
            Haptics.select()
            saving = true
            Task {
                await app.botTeam.update(bot, ["agentPreset": value])
                saving = false
            }
        } else {
            guard app.botTeam.prefs["defaultBotPreset"].string != id else { return }
            Haptics.select()
            saving = true
            Task {
                _ = await app.botTeam.setPrefs(["defaultBotPreset": value])
                saving = false
            }
        }
    }

    private func load() async {
        do {
            answer = try await app.botTeam.call("presets")
            failure = nil
        } catch {
            failure = error.localizedDescription
        }
    }
}

/// More folders a Bot, or every member of a group, works in besides its working folder
/// (`extraDirs`). ds-bot approves a file tool's writes there itself; a shell command still asks,
/// as it cannot tell where a command writes. Picked from the folders the working folder is
/// picked from; a private Bot has none.
struct BotExtraFoldersSection: View {
    @EnvironmentObject private var app: AppModel
    let target: BotScheduleTarget
    /// ds-bot's `folders`: `{team, folders: [{path, title}], picker}`.
    let folders: JSON
    @State private var browsing = false

    /// As many as ds-bot keeps.
    static let limit = 8

    var body: some View {
        let extras = current
        Section {
            ForEach(extras, id: \.self) { path in
                VStack(alignment: .leading, spacing: 2) {
                    Text((path as NSString).lastPathComponent).foregroundStyle(Palette.ink)
                    Text(EnginePaths.display(path)).font(.caption).foregroundStyle(Palette.secondary).lineLimit(1).truncationMode(.head)
                }
                .swipeActions {
                    Button("移除", role: .destructive) { save(extras.filter { $0 != path }) }
                        .tint(Palette.swipe)
                }
                .contextMenu {
                    Button("移除", systemImage: "minus.circle", role: .destructive) { save(extras.filter { $0 != path }) }
                }
            }
            if extras.count < Self.limit {
                Menu {
                    ForEach(candidates(besides: extras), id: \.path) { folder in
                        Button(folder.title) { save(extras + [folder.path]) }
                    }
                    if folders["picker"].string == "browse" {
                        Button("浏览文件夹…", systemImage: "folder.badge.gearshape") { browsing = true }
                    }
                } label: {
                    Label("添加文件夹", systemImage: "plus")
                }
            }
        } header: {
            Text("额外文件夹")
        } footer: {
            switch target {
            case .bot:
                Text("它用文件工具往这些文件夹里写东西时不再先问你，跑命令照样会问。最多 \(Self.limit) 个，左滑移除。")
            case .room:
                Text("群里每个成员都能这样往这些文件夹里写东西，不再先问你，跑命令照样会问。群有自己的工作文件夹时，成员只用群的这些文件夹。最多 \(Self.limit) 个，左滑移除。")
            }
        }
        .groupedRow()
        .sheet(isPresented: $browsing) {
            NavigationStack {
                BotFolderBrowser(path: nil, close: { browsing = false }) { path in
                    if !extras.contains(path) { save(extras + [path]) }
                }
            }
        }
    }

    private var current: [String] {
        switch target {
        case .bot(let id): app.botTeam.bot(id)?.extraDirs ?? []
        case .room(let id): app.botTeam.room(id)?.extraDirs ?? []
        }
    }

    /// The team workspace and the known folders, but for the working folder and those already in.
    /// A Bot without a folder of its own works in the team workspace; a group without one leaves
    /// each member in its own.
    private func candidates(besides extras: [String]) -> [(path: String, title: String)] {
        let team = folders["team"].string
        let workDir: String? = switch target {
        case .bot(let id): app.botTeam.bot(id)?.workDir ?? team
        case .room(let id): app.botTeam.room(id)?.workDir
        }
        var list: [(path: String, title: String)] = []
        if let team { list.append((team, String(localized: "团队工作区"))) }
        for folder in folders["folders"].array {
            guard let path = folder["path"].string else { continue }
            list.append((path, folder["title"].string ?? (path as NSString).lastPathComponent))
        }
        return list.filter { $0.path != workDir && !extras.contains($0.path) }
    }

    private func save(_ paths: [String]) {
        Haptics.select()
        let value = JSON.array(paths.map(JSON.string))
        Task {
            switch target {
            case .bot(let id): if let bot = app.botTeam.bot(id) { await app.botTeam.update(bot, ["extraDirs": value]) }
            case .room(let id): if let room = app.botTeam.room(id) { await app.botTeam.update(room, ["extraDirs": value]) }
            }
        }
    }
}

/// A group's picture of its own, drawn instead of its members (`avatar.image`): a photo, or one
/// from the team's library of photos used before. Without one the group shows its members.
struct RoomAvatarSheet: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    let roomId: String
    @State private var photo: PhotosPickerItem?
    @State private var saving = false
    /// Photos used before (ds-bot's avatar library): `{id, name, image}`, newest first.
    @State private var library: [JSON] = []

    var body: some View {
        let team = app.botTeam
        NavigationStack {
            if let room = team.room(roomId) {
                List {
                    Section {
                        HStack {
                            Spacer()
                            RoomAvatar(room: room, size: 96)
                            Spacer()
                        }
                        .listRowBackground(Color.clear)
                    }
                    Section {
                        PhotosPicker(selection: $photo, matching: .images) { Label("选一张照片", systemImage: "photo") }
                        if room.avatarImage != nil {
                            Button("移除照片，显示成员", role: .destructive) { save(room, avatar: .null) }
                        }
                    } footer: {
                        Text("不设照片时，群头像由成员的头像拼成。")
                    }
                    .groupedRow()
                    if !library.isEmpty {
                        Section("用过的照片") {
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 5), spacing: 10) {
                                ForEach(library, id: \.["id"]) { item in
                                    if let url = item["image"].string, let image = BotPicture.image(url) {
                                        Button { usePhoto(room, url) } label: {
                                            Image(uiImage: image).resizable().scaledToFill()
                                                .frame(width: 52, height: 52).clipShape(Circle())
                                                .overlay(Circle().stroke(Palette.ink, lineWidth: room.avatarImage == url ? 2.5 : 0).padding(-3))
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                            .padding(.vertical, 6)
                        }
                        .groupedRow()
                    }
                }
                .groupedList()
                .disabled(saving)
                .navigationTitle("群头像")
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
                        guard await AvatarCheck.approve(url, kind: .group, scene: .groupAvatar, app: app) else { return }
                        // Kept in the library too, as a Bot's photo is.
                        _ = try? await team.call("avatar-import", ["items": [["name": "photo", "image": .string(url)]]])
                        save(room, avatar: ["image": .string(url)])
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

    /// A photo from the library: signed in and checked first, as a new one is.
    private func usePhoto(_ room: RoomInfo, _ url: String) {
        Task {
            guard await AvatarCheck.approve(url, kind: .group, scene: .groupAvatar, app: app) else { return }
            save(room, avatar: ["image": .string(url)])
        }
    }

    private func save(_ room: RoomInfo, avatar: JSON) {
        saving = true
        Task {
            await app.botTeam.update(room, ["avatar": avatar])
            saving = false
        }
    }
}
