import SafariServices
import SwiftUI
import WatchConnectivity

/// Settings: only what people come here for (插件, 自动化, 后台保活 (`KeepAliveSection`), 小组件), then
/// the rarely touched 外观, App 图标 and 语言. The accounts, models, voice, 生图 and the default
/// access mode are 模型设置, a page of their own (`ModelSettingsPage`). Developer pages sit behind 高级, versions and
/// engine status behind 关于, and 已归档会话 on its own below them. 本机能力 (under 连接器), 远程控制, 分享
/// Fish Pocket, Apple Watch and the rating, website, feedback and community links (`SupportLink`)
/// are on the 探索 tab, not here. A page of that tab, pushed by its gear: the tab's navigation stack
/// and back button, no ✕; the stack sets the settings look for it (`ExploreTabView`). The engine card
/// shows here only while the engine is not running. Every page reads the shared settings mirror, so
/// a write anywhere shows everywhere.
struct SettingsView: View {
    var body: some View { SettingsList().statsPage("settings") }
}

extension SettingsView {
    /// A permission preset in the words the app uses everywhere (`{value, name}`).
    static func permissionName(_ option: JSON) -> String {
        switch option["value"].string {
        case "read-only": String(localized: "仅可查看")
        case "workspace-write": String(localized: "工作区内修改")
        case "danger-full-access": String(localized: "完全权限")
        case "auto": String(localized: "自动审查")
        default: localized(option["name"]) ?? option["value"].string ?? ""
        }
    }
}

private struct SettingsList: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var engine: NodeEngine
    @Environment(\.openSession) private var openSession
    @State private var pluginCount: Int?
    @State private var engineVersion: String?
    @State private var languageChoice = AppLanguage.chosen ?? "system"
    @State private var languageChanged = false
    @AppStorage(WidgetSnapshotWriter.showTitlesKey) private var widgetTitles = true
    @State private var telemetryOn = Telemetry.enabled

    private var mirror: SettingsMirror { app.settings }

    private var engineRunning: Bool {
        if case .running = engine.phase { return true }
        return false
    }

    var body: some View {
        List {
            if !engineRunning {
                Section { EngineCard() }
            }

            Section {
                NavigationLink { PluginsView() } label: {
                    row("插件", "puzzlepiece.extension", pluginCount.map { String(localized: "\($0) 个") } ?? "")
                }
                NavigationLink { SchedulesView(openSession: openSession.map { open in { open($0) } }) } label: {
                    row("自动化", "clock.arrow.2.circlepath", app.scheduleCount.map { String(localized: "\($0) 个") } ?? "")
                }
            }

            KeepAliveSection()

            Section {
                Toggle(isOn: $widgetTitles) { Label("显示会话标题", systemImage: "eye") }
            } header: {
                Text("小组件")
            } footer: {
                Text("关掉后，主屏幕和锁屏小组件只显示数量和状态。设备锁定时，标题总会被打码。")
            }
            .dshOnChangeValue(of: widgetTitles) { _ in WidgetSnapshotWriter.shared.refresh() }

            Section {
                if let theme = mirror.namespace("ui-theme") {
                    Picker(selection: Binding(get: { theme["value"]["preference"].string ?? "system" }, set: { value in
                        Task { await write("ui-theme", ["preference"], .string(value)) }
                    })) {
                        Text("跟随系统").tag("system")
                        Text("浅色").tag("light")
                        Text("深色").tag("dark")
                    } label: {
                        Label("外观", systemImage: "circle.lefthalf.filled")
                    }
                    .pickerValueTint()
                }
                if AppIconChoice.available {
                    NavigationLink { AppIconPage() } label: { AppIconRow() }
                }
                // iOS shows the per-app language in its Settings only to readers with several system
                // languages; this picker writes the same preference, applied at the next launch.
                Picker(selection: $languageChoice) {
                    Text("跟随系统").tag("system")
                    ForEach(AppLanguage.choices, id: \.code) { Text(verbatim: $0.name).tag($0.code) }
                } label: {
                    Label("语言", systemImage: "globe")
                }
                .pickerValueTint()
                .dshOnChangeValue(of: languageChoice) { value in
                    AppLanguage.chosen = value == "system" ? nil : value
                    languageChanged = true
                }
            }

            // Bots, minor mode and the help lines (`Wellbeing`), and what the user can do about their
            // personal information, in the mainland edition.
            if Wellbeing.applies || PrivacyConsent.applies {
                Section {
                    if Wellbeing.applies {
                        NavigationLink { WellbeingPage() } label: { row("安全使用", "checkmark.shield", Wellbeing.shared.minorOn ? String(localized: "未成年人模式") : "") }
                    }
                    if PrivacyConsent.applies {
                        NavigationLink { PersonalInfoPage() } label: { row("个人信息与权利", "person.text.rectangle") }
                    }
                }
            }

            // Usage statistics (`Telemetry`): only in builds that can send them.
            if Telemetry.available {
                Section {
                    Toggle(isOn: $telemetryOn) { Label("使用统计", systemImage: "chart.bar") }
                        .dshOnChangeValue(of: telemetryOn) { on in Telemetry.setEnabled(on) }
                } footer: {
                    Text("默认关闭。打开后发送功能的使用和出错情况，用来改进 App 和排查问题，不包含聊天记录、文件和你写的任何内容。登录 Fish Pocket 账号时，统计会和你的账号对应。")
                }
                .onAppear { telemetryOn = Telemetry.enabled }
            }

            Section {
                NavigationLink { AdvancedSettingsPage() } label: { row("高级", "wrench.and.screwdriver") }
                NavigationLink { AboutPage(engineVersion: engineVersion) } label: { row("关于", "info.circle", aboutValue) }
            }

            // What the app keeps, and the sessions taken out of the list: both are about the data
            // on this phone rather than about running the agent.
            Section {
                NavigationLink { StoragePage() } label: { row("存储空间", "internaldrive") }
                NavigationLink { DrawerView.archive() } label: {
                    let count = DrawerView.archivedCount(app)
                    row("已归档会话", "archivebox", count > 0 ? "\(count)" : "")
                }
                NavigationLink { DataExportPage() } label: { row("导出 Bot", "square.and.arrow.up") }
            }


        }
        .navigationTitle("设置")
        .navigationBarTitleDisplayMode(.inline)
        .alert("重启 App 后生效", isPresented: $languageChanged) {
            Button("好", role: .cancel) {}
        } message: {
            Text("退出 Fish Pocket 再重新打开，界面就会换成新的语言。")
        }
        .followSettings()
        .task { await load() }
    }

    private var aboutValue: String {
        if case .available = UpdateChecker.shared.status { return String(localized: "有新版本") }
        return ""
    }

    private func row(_ title: LocalizedStringKey, _ icon: String, _ value: String = "") -> some View {
        LabeledContent {
            Text(value).lineLimit(1)
        } label: {
            Label(title, systemImage: icon)
        }
    }

    private func load() async {
        if let value = try? await app.client.call("pluginManager/listBundles") {
            let bundles = value.array
            pluginCount = bundles.filter { $0["enabled"].bool == true && !PluginManagerModel.builtInProfileBundles.contains($0["name"].string ?? "") }.count
            engineVersion = bundles.first { $0["name"].string == "@deepseek-ai/dsh-base" }?["version"].string
        }
    }

    private func write(_ ns: String, _ path: [String], _ value: JSON) async {
        do {
            try await mirror.set(ns, path, value)
            if ns == "ui-theme" { await app.reloadTheme() }
        } catch {
            Haptics.error()
            app.showToast(describeFailure(error), duration: 5)
        }
    }
}

/// 设置 → 高级: the pages for people who look under the hood.
private struct AdvancedSettingsPage: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var engine: NodeEngine
    @State private var showWeb = false
    @State private var showCordis = false

    var body: some View { statsBody.statsPage("advanced") }

    @ViewBuilder private var statsBody: some View {
        List {
            Section {
                NavigationLink("内置插件") { PluginInventoryPage() }
                if !app.cordis.rows.isEmpty {
                    Button("Cordis 插件") { showCordis = true }
                }
                NavigationLink("Agent 预设") { AgentPresetsPage() }
                NavigationLink("全部设置") { AllSettingsPage() }
            }

            Section {
                if app.settings.hasDocument {
                    NavigationLink("配置文件") { ConfigDocumentView() }
                }
                NavigationLink("引擎日志") { EngineLogView(file: engine.logFile) }
                Button("DeepSeek 官方网页") { showWeb = true }
            } footer: {
                Text("DeepSeek 官方网页用于只有网页界面的插件，设置与这里共用同一份配置。")
            }
        }
        .sheet(isPresented: $showCordis) { CordisPanelView(currentSession: nil) }
        .navigationTitle("高级")
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(isPresented: $showWeb) { WebFallbackView().guardianLocked("未成年人模式下，打开 DeepSeek 官方网页要监护人输入密码。") { showWeb = false } }
    }
}

/// 设置 → 关于: the way to a newer version, or a manual check for one.
private struct UpdateRow: View {
    @Environment(\.openURL) private var openURL
    @StateObject private var checker = UpdateChecker.shared

    var body: some View {
        switch checker.status {
        case .available(let update):
            Button("更新到 \(update.version)") { openURL(update.url) }
        case .checking:
            LabeledContent("检查更新") { ProgressView() }
        case .idle, .upToDate, .failed:
            Button { Task { await checker.check() } } label: {
                LabeledContent("检查更新", value: note)
            }
        }
    }

    private var note: String {
        switch checker.status {
        case .upToDate: String(localized: "已是最新版本")
        case .failed: String(localized: "检查失败")
        default: ""
        }
    }
}

/// 设置 → 关于: versions, storage and how the engine is doing.
private struct AboutPage: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var engine: NodeEngine
    let engineVersion: String?

    var body: some View { statsBody.statsPage("about") }

    @ViewBuilder private var statsBody: some View {
        List {
            Section { EngineCard() }
            Section {
                Link(destination: AppLinks.harness) {
                    LabeledContent("引擎", value: "DeepSeek Harness")
                }
                .foregroundStyle(Palette.ink)
                if let engineVersion { LabeledContent("引擎版本", value: engineVersion) }
                if let bot = app.botTeam.installedPackage {
                    Link(destination: BotModel.projectURL) {
                        LabeledContent("Bot 插件", value: "DS Bot \(bot.version ?? "")")
                    }
                    .foregroundStyle(Palette.ink)
                }
                LabeledContent("App 版本", value: Self.appVersion)
                if let release = WhatsNew.current {
                    NavigationLink("新功能") { WhatsNewPage(release: release) }
                }
                UpdateRow()
                LabeledContent("系统", value: ProcessInfo.processInfo.operatingSystemVersionString)
            } footer: {
                if app.botTeam.installedPackage != nil {
                    Text("Bot 功能的后台是开源项目 DS Bot（Apache-2.0），感谢 Fei2411 和社区贡献者。")
                }
            }
            Section {
                LabeledContent("连接状态", value: app.connected ? String(localized: "已连接") : String(localized: "重新连接中"))
            }
            if Edition.isMainland { MainlandAboutSections() }
        }
        .navigationTitle("关于")
        .navigationBarTitleDisplayMode(.inline)
        .task { await app.fishPocket.loadAppOptions() }
    }

    private static var appVersion: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "—"
        let build = info?["CFBundleVersion"] as? String
        return build.map { "\(version) (\($0))" } ?? version
    }

}

/// 关于 in the mainland edition: the filing details the service sends, where to report and complain,
/// and the user agreement and privacy policy.
private struct MainlandAboutSections: View {
    @EnvironmentObject private var app: AppModel

    var body: some View {
        if let filings = app.fishPocket.filings {
            Section("备案信息") {
                ForEach(filings.items, id: \.self) { item in
                    if let url = item.url {
                        Link(destination: url) {
                            LabeledContent { Text(verbatim: item.value) } label: { Text(verbatim: item.title) }
                        }
                        .foregroundStyle(Palette.ink)
                    } else {
                        LabeledContent { Text(verbatim: item.value).textSelection(.enabled) } label: { Text(verbatim: item.title) }
                    }
                }
            }
        }
        if ContentReports.shared.available || app.fishPocket.complaints != nil {
            Section {
                NavigationLink("我的举报") { ReportsList() }
                if let email = app.fishPocket.complaints?.email, let url = URL(string: "mailto:\(email)") {
                    Link(destination: url) {
                        LabeledContent { Text(verbatim: email) } label: { Text("投诉举报邮箱") }
                    }
                    .foregroundStyle(Palette.ink)
                }
            } header: {
                Text("投诉举报")
            } footer: {
                Text("长按 AI 的回复、生成的图片或语音消息可以举报。违法和不良信息 24 小时内处理，其他投诉 3 个工作日内给出结果。")
            }
        }
        Section {
            outbound("用户服务协议", AppLinks.userAgreement)
            outbound("隐私政策", AppLinks.privacyPolicy)
        }
    }

    private func outbound(_ title: LocalizedStringKey, _ url: URL) -> some View {
        Link(destination: url) {
            LabeledContent {
                Image(systemName: "arrow.up.right").font(.caption).foregroundStyle(.tertiary)
            } label: {
                Text(title)
            }
        }
        .foregroundStyle(Palette.ink)
    }
}

/// 全部设置: every settings namespace, by topic.
private struct AllSettingsPage: View {
    @EnvironmentObject private var app: AppModel

    private var mirror: SettingsMirror { app.settings }

    var body: some View {
        List {
            Section {
                ForEach(grouped, id: \.title) { group in
                    NavigationLink(group.title) {
                        List {
                            Section {
                                ForEach(group.items, id: \.self) { ns in
                                    let name = ns["ns"].string ?? ""
                                    let title = namespaceTitle(name, app)
                                    NavigationLink(title) { NamespaceFormView(title: title, ns: name) }
                                }
                            }
                        }
                        .navigationTitle(group.title)
                    }
                }
            } footer: {
                Text("这些设置和 DeepSeek 官方网页、桌面版共用同一份配置。")
            }
        }
        .navigationTitle("全部设置")
        .navigationBarTitleDisplayMode(.inline)
        // The plugin titles the rows of unnamed namespaces fall back to.
        .task(id: app.revision("plugin-manager/changed")) { await app.plugins.refresh(revision: app.revision("plugin-manager/changed")) }
    }

    private var grouped: [(title: String, items: [JSON])] {
        let groups: [(String, (String) -> Bool)] = [
            (String(localized: "通用"), { ["ui-settings-general", "locale", "ui-theme", "ui-conversation", "ui-chat", "permission", "ui-settings", "ui-settings-account"].contains($0) }),
            (String(localized: "模型"), { $0.hasPrefix("llm-") || $0.contains("model") }),
            (String(localized: "智能体与工具"), { ["agent-loop", "subagent", "bash-sandbox", "web", "agent-preset-registry", "session-log-deepseek"].contains($0) || $0.hasPrefix("web-") }),
        ]
        // The default model has no form of its own, as on the web: picking a model in a
        // session saves it, so a typed-in provider or model id never reaches it.
        var used: Set<String> = ["agent-default-model"]
        var result: [(String, [JSON])] = []
        for (title, match) in groups {
            let items = namespaces.filter { match($0["ns"].string ?? "") && !used.contains($0["ns"].string ?? "") }
            items.forEach { used.insert($0["ns"].string ?? "") }
            if !items.isEmpty { result.append((title, items)) }
        }
        let rest = namespaces.filter { !used.contains($0["ns"].string ?? "") }
        if !rest.isEmpty { result.append((String(localized: "插件"), rest)) }
        return result
    }

    /// The forms shown (`Edition.showsForm`).
    private var namespaces: [JSON] { mirror.namespaces.filter { Edition.showsForm($0["ns"].string ?? "") } }
}

/// What a settings namespace reads as: its known name, the plugin that owns it, its schema's
/// short description, and last its key humanized; the raw namespace never shows.
@MainActor
func namespaceTitle(_ ns: String, _ app: AppModel) -> String {
    let names = [
        "ui-settings-general": String(localized: "通用"), "ui-settings": String(localized: "代码工具"), "ui-settings-account": String(localized: "账号"),
        "locale": String(localized: "语言"), "ui-theme": String(localized: "外观"), "ui-conversation": String(localized: "对话"), "ui-chat": String(localized: "输入框"),
        "permission": String(localized: "权限"), "agent-default-model": String(localized: "默认模型"), "agent-loop": String(localized: "Agent 循环"),
        "subagent": String(localized: "子智能体"), "subagent-model-selection-settings": String(localized: "子智能体模型"),
        "bash-sandbox": String(localized: "终端"), "web": String(localized: "网页工具"), "agent-preset-registry": String(localized: "Agent 预设"),
        "llm-deepseek": String(localized: "DeepSeek API"), "llm-deepseek-account": String(localized: "DeepSeek 账号模型"), "llm-pi-ai": String(localized: "其他模型服务"),
        "web-search-deepseek": String(localized: "DeepSeek 搜索"), "web-deepseek-api": String(localized: "DeepSeek 搜索 API"),
    ]
    if let name = names[ns] { return name }
    let owner = app.plugins.packages.first { package in
        package.name == ns || package.name.components(separatedBy: "/").last == ns || package.rows.contains { $0.entryId == ns || $0.rowId == ns }
    }
    if let owner { return owner.title }
    if let root = app.settings.graph(ns)?.root, let text = schemaText(root.meta["description"]), text.count <= 20, !text.contains("\n") { return text }
    return humanize(ns.replacingOccurrences(of: #"^(dsh-|ui-settings-|ui-)"#, with: "", options: .regularExpression))
}

/// Web pages in an in-app Safari, presented from UIKit over whatever is on
/// screen. Not a SwiftUI sheet: Safari's Done dismisses the controller itself,
/// and a sheet binding reset after that dismisses the sheet underneath instead.
@MainActor
enum InAppSafari {
    private final class Delegate: NSObject, SFSafariViewControllerDelegate {
        let onFinish: (() -> Void)?
        init(onFinish: (() -> Void)?) { self.onFinish = onFinish }
        func safariViewControllerDidFinish(_ controller: SFSafariViewController) {
            MainActor.assumeIsolated {
                InAppSafari.delegates[ObjectIdentifier(controller)] = nil
                onFinish?()
            }
        }
    }

    /// The controller's delegate is weak; keep each one until its page closes.
    private static var delegates: [ObjectIdentifier: Delegate] = [:]

    /// Open `url`; `onFinish` runs when the user closes it with Done.
    @discardableResult
    static func open(_ url: URL, onFinish: (() -> Void)? = nil) -> SFSafariViewController? {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive }
            ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        guard var top = scene?.keyWindow?.rootViewController else { return nil }
        while let presented = top.presentedViewController, !presented.isBeingDismissed { top = presented }
        let controller = SFSafariViewController(url: url)
        // A card, as a SwiftUI sheet would be: what is under it stays on screen.
        controller.modalPresentationStyle = .pageSheet
        let delegate = Delegate(onFinish: onFinish)
        delegates[ObjectIdentifier(controller)] = delegate
        controller.delegate = delegate
        top.present(controller, animated: true)
        return controller
    }

    /// Close a page from code (sign-in settled); no `onFinish` for it.
    static func close(_ controller: SFSafariViewController?) {
        guard let controller else { return }
        delegates[ObjectIdentifier(controller)] = nil
        if controller.presentingViewController != nil, !controller.isBeingDismissed { controller.dismiss(animated: true) }
    }
}

/// Status dot, uptime and memory of the in-process engine.
private struct EngineCard: View {
    @EnvironmentObject private var engine: NodeEngine

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            HStack(spacing: 14) {
                if case .running = engine.phase { StatusDot(state: .running, size: 8, halo: true) }
                else { Circle().fill(Palette.faint).frame(width: 8, height: 8) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.callout.weight(.semibold))
                    Text(detail(now: context.date)).font(.footnote).foregroundStyle(Palette.secondary)
                }
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
        }
    }

    private var title: String {
        switch engine.phase {
        case .starting: String(localized: "引擎启动中")
        case .running: String(localized: "引擎运行中")
        case .exited(let code): String(localized: "引擎已退出（\(code)）")
        case .unsupported: String(localized: "这台设备运行不了引擎")
        }
    }

    private func detail(now: Date) -> String {
        var parts: [String] = []
        if case .running = engine.phase, let since = engine.runningSince {
            let uptime = Duration.seconds(max(60, now.timeIntervalSince(since)))
            parts.append(String(localized: "已运行 \(uptime.formatted(.units(allowed: [.days, .hours, .minutes], width: .narrow, maximumUnitCount: 2)))"))
        }
        if let memory = Self.memoryFootprint() {
            parts.append(String(localized: "内存 \(ByteCountFormatter.string(fromByteCount: Int64(memory), countStyle: .memory))"))
        }
        return parts.joined(separator: " · ")
    }

    /// The app's physical footprint: Node runs in this process.
    private static func memoryFootprint() -> UInt64? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return result == KERN_SUCCESS ? info.phys_footprint : nil
    }
}

/// The tail of the engine's console log.
private struct EngineLogView: View {
    let file: URL
    @State private var text = ""

    var body: some View {
        ScrollView {
            Text(text.isEmpty ? String(localized: "（日志为空）") : text)
                .font(.caption2.monospaced())
                .foregroundStyle(Palette.ink)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
        }
        .background(Palette.grouped)
        .safeAreaInset(edge: .top, spacing: 0) {
            LogPrivacyNote()
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.bar)
        }
        .navigationTitle("引擎日志")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                Button { load() } label: { Image(systemName: "arrow.clockwise") }.accessibilityLabel("刷新")
                Button { presentShareSheet([file]) } label: { Label("分享", systemImage: "square.and.arrow.up") }
            }
        }
        .onAppear { load() }
    }

    private func load() {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        try? handle.seek(toOffset: size > 96_000 ? size - 96_000 : 0)
        text = String(decoding: handle.readDataToEndOfFile(), as: UTF8.self)
    }
}

/// The way into 「分享 Fish Pocket」 at the top of 设置: the app's icon, so it reads as the app itself.
private struct ShareAppRow: View {
    var body: some View {
        HStack(spacing: 12) {
            AppIconMark(size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text("分享 Fish Pocket")
                Text("海报、二维码或链接").font(.footnote).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
    }
}

/// The rating, website, feedback and community links that close the 探索 tab, drawn there as its
/// other rows are (`ExploreTabView`). Each opens in the browser.
struct SupportLink: Identifiable {
    let title: LocalizedStringKey
    let glyph: ExploreGlyph.Kind
    /// The line under the name.
    let detail: Text
    let url: URL
    /// The App Store page: opening it settles the rating ask (`SupportPrompt`).
    var rates = false

    var id: URL { url }

    static var all: [SupportLink] {
        let site = AppLinks.site.host() ?? ""
        var links = [
            // The App Store page, from any install: rating it there is what helps most now.
            SupportLink(title: "给个评分", glyph: .rate,
                        detail: Text("在 App Store 打分、写评价"), url: AppLinks.appStore, rates: true),
            SupportLink(title: "官网", glyph: .site,
                        detail: Text(verbatim: site), url: AppLinks.site),
            SupportLink(title: "问题反馈", glyph: .feedback,
                        detail: Text("在 GitHub Issues 提问题和建议"), url: AppLinks.repository.appending(path: "issues")),
            SupportLink(title: "关注我们", glyph: .follow,
                        detail: Text(verbatim: "imsai.cc"), url: URL(string: "https://imsai.cc")!),
        ]
        // One community per edition: the WeChat group in the mainland edition, Discord in the global one.
        if Edition.isMainland {
            // The site's picture is swapped in place when the 7-day code expires: always the current one.
            links.insert(SupportLink(title: "微信交流群", glyph: .wechat, detail: Text("扫码加群"),
                                     url: AppLinks.wechatGroupCode), at: 3)
        } else {
            links.insert(SupportLink(title: "Discord 社区", glyph: .discord,
                                     detail: Text(verbatim: "discord.gg"), url: AppLinks.discord), at: 3)
        }
        return links
    }

    static let footer = Text("觉得好用的话，去 App Store 给个评分 ⭐️，这是对项目最大的支持。")
}

extension View {
    /// Opening the App Store page from a rating link settles the rating ask.
    @ViewBuilder func settlesRating(_ rates: Bool) -> some View {
        if rates {
            environment(\.openURL, OpenURLAction { _ in SupportPrompt.settle(); return .systemAction })
        } else {
            self
        }
    }
}
