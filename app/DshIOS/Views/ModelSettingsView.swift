import SwiftUI

/// 模型设置: the ways to reach a model and what is done with them, out of 设置 into a page of its
/// own on the 探索 tab (and in a sheet from the drawer's corner button on an iPhone).
/// The ways each on its own: Fish Pocket credits (when this build has the service), the DeepSeek
/// account, an API key. Then the models new sessions and new Bots start on, 模型 (every provider),
/// the voice pages (语音输入, 朗读和语音消息, 语音通话), 生图 (dsh-image-gen) and the access mode new
/// sessions start with.
struct ModelSettingsPage: View {
    @EnvironmentObject private var app: AppModel
    @State private var defaultModel: String?
    @State private var permissionOptions: [JSON] = []
    /// What new sessions start with until the user picks: the setting's value is empty then.
    @State private var catalogDefaultPermission = ""
    @State private var confirmingFullAccess = false

    private var mirror: SettingsMirror { app.settings }

    var body: some View { statsBody.statsPage("model-settings") }

    @ViewBuilder private var statsBody: some View {
        List {
            Section {
                if app.fishPocket.available {
                    NavigationLink { FishPocketPage() } label: { fishPocketRow }
                    // Signed in and not everything on it yet: the switch, right under the account.
                    if app.fishPocket.signedIn, !FishPocketEverywhere.applied(app) { FishPocketEverywhereRow() }
                }
                NavigationLink { AccountPage() } label: {
                    row("DeepSeek 账号", "person.crop.circle", app.account.signedIn ? (app.account.displayName ?? String(localized: "已登录")) : String(localized: "未登录"))
                }
                DeepSeekKeyRow()
            } header: {
                Text("连接方式")
            } footer: {
                Text("几种方式相互独立，配置任意一种就能开始对话。")
            }

            // Not on the web, which only remembers the last pick: one place to see and set both.
            if mirror.serves(FishPocketEverywhere.modelNamespace) || app.botTeam.status == .ready {
                Section {
                    if mirror.serves(FishPocketEverywhere.modelNamespace) {
                        NavigationLink { CatalogModelPage(target: .newSessions) } label: {
                            LabeledContent { Text(defaultModel ?? "").lineLimit(1) } label: { Label { Text("会话") } icon: { Image("fp.message") } }
                        }
                    }
                    if app.botTeam.status == .ready {
                        NavigationLink { DefaultBotModelPage() } label: {
                            LabeledContent {
                                Text(app.botTeam.prefs["defaultBotModel"].string.flatMap(app.botTeam.modelName) ?? String(localized: "跟随会话")).lineLimit(1)
                            } label: { Label { Text(verbatim: "Bot") } icon: { Image("fp.bot") } }
                        }
                    }
                } header: {
                    Text("默认模型")
                } footer: {
                    Text("新建会话和 Bot 时用的模型。在会话里换了模型，会话的默认也会跟着变；已有的会话和 Bot 不受影响。")
                }
            }

            Section {
                NavigationLink { ModelProvidersPage() } label: { row("模型", "cpu") }
                NavigationLink { VoiceInputSettingsPage() } label: {
                    row("语音输入", "mic", VoicePreferences.shared.source == .volcengine && !VolcSpeech.shared.configured ? String(localized: "未设置") : VoiceService.current(VoicePreferences.shared.source).title)
                }
                NavigationLink { ReadAloudSettingsPage() } label: {
                    row("朗读和语音消息", "speaker.wave.2", readingSummary)
                }
                NavigationLink { VoiceCallSettingsPage() } label: {
                    row("语音通话", "waveform", VolcSpeech.shared.configured ? CallVoice.chosen.name : String(localized: "未设置"))
                }
                // dsh-image-gen, built into the engine: shown once the engine serves its settings.
                if mirror.serves(ImageGenModel.namespace) {
                    NavigationLink { ImageGenSettingsPage() } label: {
                        let value = mirror.namespace(ImageGenModel.namespace)?["value"] ?? .null
                        row("生图", "photo.badge.plus", FishPocketImageGen.isChosen(value) ? FishPocketImageGen.title : (ImageGenProvider(rawValue: value["provider"].string ?? "") ?? .google).title)
                    }
                }
                if mirror.serves("permission") { permissionPicker }
            }
        }
        .navigationTitle("模型设置")
        .navigationBarTitleDisplayMode(.inline)
        .alert("启用完全权限？", isPresented: $confirmingFullAccess) {
            Button("取消", role: .cancel) {}
            Button("启用", role: .destructive) { Task { await write("permission", ["defaultPreset"], "danger-full-access") } }
        } message: {
            Text("新会话将减少确认步骤，可以直接改文件、跑命令。仅在信任后续任务时使用。")
        }
        .followSettings()
        .task { await app.account.refresh() }
        .task(id: app.settingsRevision) { await loadDefaultModel() }
        // The Bot row's value and its page read the team's preferences and model list.
        .task { if app.botTeam.status == .ready { await app.botTeam.refreshState() } }
        .task(id: app.revision("permission-presets/catalog-changed")) { await loadPermissions() }
    }

    /// The account, with what it does for the defaults: signed out, that one tap puts them all on
    /// it once signed in; signed in, whether they are.
    private var fishPocketRow: some View {
        let account = app.fishPocket
        // Not LabeledContent: with the note under the name it moves the status to a line of its own.
        return HStack(spacing: 8) {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Fish Pocket 账号")
                    if !account.signedIn {
                        Text("登录后，模型、语音、生图一键都用积分").font(.footnote).foregroundStyle(.secondary)
                    } else if FishPocketEverywhere.applied(app) {
                        Text("模型、语音、生图都用积分").font(.footnote).foregroundStyle(.secondary)
                    }
                }
            } icon: {
                Image(systemName: "sparkles")
            }
            Spacer(minLength: 8)
            Text(account.signedIn ? (account.balance.map { String(localized: "\($0) 积分") } ?? String(localized: "已登录")) : String(localized: "未登录"))
                .lineLimit(1)
                .foregroundStyle(.secondary)
                .layoutPriority(1)
        }
    }

    private func row(_ title: LocalizedStringKey, _ icon: String, _ value: String = "") -> some View {
        LabeledContent {
            Text(value).lineLimit(1)
        } label: {
            Label(title, systemImage: icon)
        }
    }

    /// 朗读's value: the voice, Volcengine's being the call's, or 未设置 until it can be reached.
    private var readingSummary: String {
        switch VoicePreferences.shared.readingSource {
        case .deepseek: VoicePreferences.shared.readingVoice.title
        case .volcengine: VolcSpeech.shared.configured ? CallVoice.chosen.name : String(localized: "未设置")
        }
    }

    /// G-01: the permission new sessions start with; full access asks first.
    private var permissionPicker: some View {
        let current = mirror.namespace("permission")?["value"]["defaultPreset"].string ?? catalogDefaultPermission
        return Picker(selection: Binding(get: { current }, set: { value in
            if value == "danger-full-access" { confirmingFullAccess = true }
            else { Task { await write("permission", ["defaultPreset"], .string(value)) } }
        })) {
            ForEach(permissionOptions, id: \.self) { option in
                Text(SettingsView.permissionName(option)).tag(option["value"].string ?? "")
            }
            if !permissionOptions.contains(where: { $0["value"].string == current }) {
                Text(current).tag(current)
            }
        } label: {
            Label("默认访问模式", systemImage: "lock.shield")
        }
        .pickerValueTint()
    }

    /// The name of the model new sessions start with.
    private func loadDefaultModel() async {
        if let value = try? await app.client.call("session/modelCatalog") {
            let provider = value["default"]["provider"].string, model = value["default"]["model"].string
            let group = value["groups"].array.first { $0["id"].string == provider }
            defaultModel = group?["models"].array.first { $0["id"].string == model }?["name"].string ?? model
        }
    }

    private func loadPermissions() async {
        if let value = try? await app.client.call("permissionPresets/catalog") {
            permissionOptions = value["defaultOptions"].array.isEmpty ? value["options"].array : value["defaultOptions"].array
            catalogDefaultPermission = value["defaultPreset"].string ?? ""
        }
    }

    private func write(_ ns: String, _ path: [String], _ value: JSON) async {
        do {
            try await app.settings.set(ns, path, value)
        } catch {
            Haptics.error()
            app.showToast(describeFailure(error), duration: 5)
        }
    }
}
