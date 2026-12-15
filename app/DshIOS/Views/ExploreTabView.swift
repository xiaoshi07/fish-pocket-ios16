import SwiftUI
import WatchConnectivity

/// The 探索 tab: 模型设置 first (设置 is the button at the top right), then Mini Apps, then what the agent can be given beyond a
/// conversation of its own — plugins, connectors (with this device's capabilities), phone control,
/// the computers of remote control — then Apple Watch, Shortcuts, the web version, sharing the
/// app and (in Chinese, when the service turns it on) the shop, and last the rating, website, feedback and community links.
struct ExploreTabView: View {
    enum Route: Hashable { case modelSettings, deskPet, miniApps, plugins, connectors, phoneControl, remote, watch, shortcuts, share, settings }

    @EnvironmentObject private var app: AppModel
    @Environment(\.scenePhase) private var scenePhase
    @Binding var path: [Route]
    /// Set from outside (the drawer's 设置) to have 设置 pushed here, as the gear pushes it: the look
    /// first, the page after (`open`). Put back to false once taken.
    @Binding var settingsRequest: Bool
    var onReviseDeskPet: ((StoredDeskPet.CreationOrigin) -> Void)?
    @StateObject private var phoneControl = PhoneControlService()
    @State private var watch = WatchPairing.current
    @StateObject private var miniApps = MiniAppStore.shared
    /// 设置, 模型设置 and the pages pushed from them wear the settings look, which a page takes from the stack
    /// it is in: put on just before 设置 is pushed, taken off once the stack is back at this page,
    /// which the look does not change. Never in the same update as a push: before iOS 26 the stack,
    /// shown again just after another tab, pushed 设置 a second time when its look changed with it.
    @State private var settingsLook = false

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    // A button, not a link: the look goes on first and the page is pushed after it
                    // (`open`), so the chevron is drawn here as a link's would be.
                    Button { open(.modelSettings) } label: {
                        label(Text("模型设置"), .models, Text("账号、模型、语音、生图和访问模式")) {
                            Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                        }
                    }
                    .foregroundStyle(Palette.ink)
                    row(.deskPet, Text("桌宠"), .deskPet, "更换外观、添加宠物、调整大小")
                } header: {
                    Text("通用")
                }
                Section {
                    row(.miniApps, Text(MiniAppsPage.tabTitle), .miniApps, "与 AI 共创",
                        status: miniApps.mine.isEmpty ? nil : String(localized: "\(miniApps.mine.count) 个 Mini App"))
                } header: {
                    Text("创作")
                }
                Section {
                    row(.plugins, Text("插件"), .plugins, "安装和管理插件")
                    row(.connectors, Text("连接器"), .connectors, "GitHub、Notion 等服务和本机能力", status: connectorStatus)
                    if app.fishPocket.phoneControlEntry {
                        row(.phoneControl, Text("操控手机"), .phoneControl, "让智能体点按其他 App", status: phoneControl.state == .running ? String(localized: "运行中") : nil,
                            live: phoneControl.state == .running)
                    }
                    row(.remote, Text("远程控制"), .remote, "在手机上管电脑里的智能体", status: remoteStatus,
                        warns: app.remote.expired)
                } header: {
                    Text("扩展智能体")
                }
                Section {
                    if WCSession.isSupported() {
                        row(.watch, Text("Apple Watch"), .watch, "在手腕上看会话、做确认",
                            status: watch == .installed ? String(localized: "已安装") : nil)
                    }
                    row(.shortcuts, Text("快捷指令"), .shortcuts, "用 Siri 和自动化打开 Bot、Mini App")
                    // Opens over everything: the mark of the links that leave the page.
                    Button { Haptics.tap(); app.webRequest = UUID() } label: {
                        label(Text("DeepSeek 官方网页"), .web, Text("插件自带的界面在这里打开")) { leavesArrow }
                    }
                    .foregroundStyle(Palette.ink)
                    row(.share, Text("分享 Fish Pocket"), .share, "海报、二维码或链接")
                    // The mainland edition, always: the edition for outside mainland China.
                    if GlobalEditionOffer.listed, let page = AppStoreApp.globalPage {
                        Link(destination: page) {
                            label(Text("国际版"), .global, Text("Fish Pocket Global，面向中国大陆以外的用户")) { leavesArrow }
                        }
                        .foregroundStyle(Palette.ink)
                    }
                    // Shown when the service says so, and in Chinese only: the goods are sold in
                    // mainland China and the page is in Chinese, so the words are not translated.
                    if app.fishPocket.shopEntry && AppLinks.shopsHere {
                        Link(destination: AppLinks.shop) {
                            label(Text(verbatim: "实物小店"), .shop, Text(verbatim: "一碰就打开 App 的 NFC 卡片和挂件")) { leavesArrow }
                        }
                        .foregroundStyle(Palette.ink)
                    }
                } header: {
                    Text("其他")
                }
                // Minor mode: the links out to web pages ask the guardian first.
                .guardsWebLinks()
                Section {
                    ForEach(SupportLink.all) { link in
                        Link(destination: link.url) {
                            label(Text(link.title), link.glyph, link.detail) { leavesArrow }
                        }
                        .foregroundStyle(Palette.ink)
                        .settlesRating(link.rates)
                    }
                } header: {
                    Text("反馈与社区")
                } footer: {
                    SupportLink.footer
                }
                .guardsWebLinks()
            }
            .tabEdgesSoftened()
            .navigationTitle("探索")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { open(.settings) } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel("设置")
                }
            }
            .modifier(TabDrawerButton())
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .modelSettings: ModelSettingsPage()
                // The settings look, as 模型设置 wears it (the page sets it again on what it pushes).
                case .deskPet: DeskPetSettingsPage(onRevise: onReviseDeskPet).settingsStyle()
                case .miniApps: MiniAppsPage()
                case .plugins: PluginStoreView()
                case .connectors: BotConnectorsPage().settingsStyle()
                case .phoneControl: PhoneControlView().environment(\.systemLists, true)
                case .remote: RemoteControlPage().environment(\.systemLists, true)
                case .watch: WatchSetupPage()
                case .shortcuts: ShortcutsGuidePage()
                case .share: ShareAppPage()
                case .settings: SettingsView()
                }
            }
            // The rows say whether iCTRL runs and whether the watch has the app; both change while
            // the user is in another app.
            .task { await phoneControl.refresh() }
            .task { await app.fishPocket.loadAppOptions() }
            // The connector list, read ahead so 连接器 opens on the current one.
            .task { await ConnectorCatalog.shared.refresh() }
            .onAppear { watch = WatchPairing.current; miniApps.loadIfNeeded() }
            .dshOnChangeValue(of: scenePhase) { phase in
                guard phase == .active else { return }
                watch = WatchPairing.current
                Task { await phoneControl.refresh() }
                Task { await app.fishPocket.loadAppOptions() }
                Task { await ConnectorCatalog.shared.refresh() }
            }
        }
        .environment(\.systemLists, settingsLook)
        .dshOnChangeValue(of: path.isEmpty) { root in if root { settingsLook = false } }
        // Also as the tab first shows, asked for before it was made. A moment later: the stack was
        // just sent back to this page, and the look comes off as it gets there.
        .dshOnChangeInitial(of: settingsRequest) { asked in
            guard asked else { return }
            settingsRequest = false
            DispatchQueue.main.async { open(.settings) }
        }
        .inkTint()
    }

    /// The look first, 设置 or 模型设置 in the next update (`settingsLook`).
    private func open(_ route: Route) {
        settingsLook = true
        // A second tap before it shows pushes nothing more.
        DispatchQueue.main.async { if path.isEmpty { path.append(route) } }
    }

    /// Once signed in: computers online, offline, or the sign-in to renew. Before, the line under
    /// the name already says what it is for.
    private var remoteStatus: String? {
        let remote = app.remote
        return remote.signedIn || remote.expired ? DrawerView.remoteControlNote(remote) : nil
    }

    private var connectorStatus: String? {
        let team = app.botTeam
        let connected = team.status == .ready ? team.connectors.filter { $0["state"].string == "ready" }.count : 0
        return connected > 0 ? String(localized: "\(connected) 个已连接") : nil
    }

    private func row(_ route: Route, _ title: Text, _ icon: ExploreGlyph.Kind, _ detail: LocalizedStringKey,
                     status: String? = nil, warns: Bool = false, live: Bool = false) -> some View {
        NavigationLink(value: route) {
            label(title, icon, Text(detail)) {
                if let status {
                    HStack(spacing: 5) {
                        if live { Circle().fill(.green).frame(width: 7, height: 7) }
                        Text(status)
                    }
                    .font(.footnote)
                    .foregroundStyle(warns ? Palette.waiting : Palette.secondary)
                    .lineLimit(1)
                }
            }
        }
    }

    /// The mark of the rows that leave the page: the web version and the links at the foot.
    private var leavesArrow: some View {
        Image(systemName: "arrow.up.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
    }

    /// The entry's drawn icon, the name and a line on what it is for, and what it says on the right.
    private func label(_ title: Text, _ icon: ExploreGlyph.Kind, _ detail: Text,
                       @ViewBuilder trailing: () -> some View) -> some View {
        HStack(spacing: 14) {
            ExploreGlyph(kind: icon)
            VStack(alignment: .leading, spacing: 3) {
                title.font(.body).foregroundStyle(Palette.ink)
                detail.font(.footnote).foregroundStyle(Palette.secondary).lineLimit(2)
            }
            Spacer(minLength: 8)
            // The status whole first: cut short it says nothing ("1…" for one service connected),
            // and the line under the name has a second row to go to.
            trailing().layoutPriority(1)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}
