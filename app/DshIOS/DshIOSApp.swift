import SwiftUI
import Combine

@main
struct DshIOSApp: App {
    /// The one kind of window; its value says which session it opens on, if any.
    static let window = "conversation"

    @StateObject private var engine = NodeEngine.shared
    @Environment(\.scenePhase) private var scenePhase

    init() {
        UIAlertController.useInk()
        WhatsNew.noteLaunch()
        // Siri, Shortcuts and the Control Center button: the window in front follows the link.
        DshIntentBridge.open = { link in
            Telemetry.record("open.shortcut.\(Telemetry.linkName(link))")
            LinkInbox.shared.request = LinkRequest(link: link)
        }
        // The phrases that name a Bot or a Mini App, from the lists the app last wrote.
        DshShortcuts.updateAppShortcutParameters()
        WatchLink.shared.activate()
        // 我的应用: the compiler is ready before the first app opens.
        MiniAppCompiler.shared.warmUp()
        // 正在播放: what an agent or a Mini App put on in the Music app.
        NowPlaying.shared.start()
        // Mini Apps' background scripts that ran before go on.
        MiniAppBackground.shared.resume()
        // Usage statistics: the launch, and what an earlier run left unsent.
        Telemetry.shared.launched()
    }

    var body: some Scene {
        WindowGroup(id: Self.window, for: SessionWindow.self) { $window in
            RootView(session: window?.session)
                .environmentObject(engine)
                .toggleStyle(.appSwitch)
                // The mainland edition starts nothing that goes online before the user agrees to
                // its agreements (`PrivacyConsent`); `RootView` starts the engine then.
                .onAppear { if !PrivacyConsent.shared.needed { engine.start() } }
        }
        .commands { ShellCommands() }
        .onChange(of: scenePhase, perform: { phase in
            // Shared from another app, but the link did not bring the app up: it is taken now.
            if phase == .active, let id = ShareInbox.waiting().first {
                LinkInbox.shared.request = LinkRequest(link: .share(id))
            }
            BackgroundKeeper.shared.scenePhaseChanged(to: phase)
            LiveActivityController.shared.scenePhaseChanged(to: phase)
            WatchLink.shared.scenePhaseChanged(to: phase)
            PhoneRecorder.shared.scenePhaseChanged(to: phase)
            Wellbeing.shared.scene(active: phase == .active)
            Telemetry.shared.scene(phase)
        })
    }
}

/// A `fishpocket://` (or old `dsh://`) link a window received; the token tells a repeat of the same link apart.
struct LinkRequest: Equatable {
    let link: DshLink
    /// Files for the composer a `new` link opens, from inside the app (a link from outside has none):
    /// a chat that hands the user's request over to Agent mode (`AgentHandoffCard`).
    var files: SharedFiles? = nil
    let token = UUID()
}

/// A link from an App Intent, which has no window of its own: the first window to see it takes it.
@MainActor
final class LinkInbox: ObservableObject  {
    static let shared = LinkInbox()
    @Published var request: LinkRequest?
}

/// A window opened on a session. It moves on to other sessions from there, so the token keeps
/// the system from taking a later request for the same session as one for this window.
struct SessionWindow: Codable, Hashable {
    var session: String
    var token = UUID()
}

/// The app's connection to the engine, one however many windows are open: they show
/// the same sessions, and the Live Activity and background work follow one model.
/// Each engine generation (a new listening URL after a restart) gets a fresh one.
@MainActor
final class EngineConnection: ObservableObject  {
    static let shared = EngineConnection()

    @Published private(set) var app: AppModel?
    /// The generation being connected or connected; windows that arrive during it just wait.
    private var generation: Int?

    func connect(to url: URL, generation current: Int) async {
        guard current != generation else { return }
        generation = current
        let model = AppModel(launchURL: url)
        await model.connect()
        if current == generation { app = model }
    }
}

/// Engine start-up, then the native interface.
struct RootView: View {
    /// The session this window opened on.
    let session: String?
    @EnvironmentObject private var engine: NodeEngine
    @AppStorage(ThemePreference.key) private var themePreference = ThemePreference.system
    /// A `fishpocket://` link, held here because a widget can launch the app: the main view
    /// is not up until the engine is, and follows it then.
    @State private var link: LinkRequest?
    @State private var petFile: URL?
    /// A link that came before the agreements were agreed to: followed once they are.
    @State private var held: LinkRequest?
    @StateObject private var connection = EngineConnection.shared
    @StateObject private var inbox = LinkInbox.shared
    @StateObject private var consent = PrivacyConsent.shared

    var body: some View {
        content
            .background(WindowAppearance(style: ThemePreference.style(themePreference)))
            .onOpenURL { url in
                if url.isFileURL, KuroWorkshop.Kind(rawValue: url.pathExtension.lowercased()) != nil {
                    petFile = url
                    return
                }
                // Usage statistics: what a link from outside (a widget, a home-screen icon, an NFC tag,
                // a Live Activity) opened, never the link itself.
                if let link = DshLink(url: url) { Telemetry.record("open.link.\(Telemetry.linkName(link))") }
                // The call's own link brings its screen back over whatever is open.
                if DshLink(url: url) == .call { CallCenter.shared.expand(); return }
                if let parsed = DshLink(url: url) { follow(LinkRequest(link: parsed)) }
            }
            .dshOnChangeInitial(of: inbox.request?.token) { _ in
                guard let request = inbox.request else { return }
                inbox.request = nil
                follow(request)
            }
            .dshOnChangeValue(of: consent.needed) { needed in
                guard !needed else { return }
                engine.start()
                if let request = held {
                    held = nil
                    follow(request)
                }
            }
            // The Mini Apps, read once for the widget and Shortcuts as much as for the pages; an
            // agent's turn ending reads them again (AppModel.reportRunning).
            .task { MiniAppStore.shared.loadIfNeeded() }
            // A `fishpocket://` link, or an old `dsh://` one, goes to a window that is already open. Any
            // window may also take a plain launch: unless one allows it, iPadOS opens another window on
            // every tap of the app's icon. `preferring` stays narrow, so `openWindow` still gets its new window.
            .handlesExternalEvents(preferring: Set(DshLink.schemes.map { "\($0)://" }), allowing: ["*"])
    }

    /// An app of 我的应用 opens at once, over whatever is up: it needs no engine. The rest
    /// waits for the main view.
    private func follow(_ request: LinkRequest) {
        if consent.needed {
            held = request
            return
        }
        if case .app(let id) = request.link {
            MiniAppPresenter.open(id)
        } else if case .share(let id) = request.link, MiniAppTransfer.available,
                  ShareInbox.target(of: id) == .miniApp, let shared = ShareInbox.take(id) {
            // Mini App files to import need no engine and no main view either: a Mini App open full
            // screen holds the main view's links until it closes.
            Task {
                await MiniAppTransfer.importAndOpen(shared.files, model: MiniAppPresenter.model)
                try? FileManager.default.removeItem(at: shared.folder)
            }
        } else {
            link = request
        }
    }

    @ViewBuilder
    private var content: some View {
        if consent.needed {
            PrivacyConsentView()
        } else {
            engineContent
        }
    }

    @ViewBuilder
    private var engineContent: some View {
        switch engine.phase {
        case .starting:
            // Long enough and it is not slow, it is stuck: say so and hand over the log.
            if engine.stalled {
                EngineTrouble(headline: String(localized: "引擎还没起来"), since: engine.startedAt, logFile: engine.logFile,
                              repair: engine)
            } else if engine.recovery?.thirdPartyStarting == true {
                // The rest of the wait is the user's own plugins, not the app.
                StartupView(message: String(localized: "正在加载第三方插件…"))
            } else {
                StartupView(message: String(localized: "正在启动 DSH 引擎…"))
            }
        case .running(let url, let current):
            Group {
                if let app = connection.app {
                    MainView(session: session, link: $link)
                        .dshAppEnvironment(app)
                        .task(id: petFile) {
                            guard let file = petFile else { return }
                            defer { if petFile == file { petFile = nil } }
                            do {
                                let asset = try await KuroWorkshop.asset(at: file)
                                let library = DeskPetLibrary.shared
                                let preview = try await library.prepareImport(asset)
                                try Task.checkCancellation()
                                library.importPreview = preview
                            } catch is CancellationError { }
                            catch { app.showToast(error.localizedDescription, tone: .warning) }
                        }
                } else {
                    StartupView(message: String(localized: "正在连接…"))
                }
            }
            .task(id: current) { await connection.connect(to: url, generation: current) }
        case .exited(let code):
            EngineTrouble(headline: String(localized: "引擎已退出（\(code)）"), since: nil, logFile: engine.logFile)
        case .unsupported:
            UnsupportedDevice()
        }
    }
}

/// A processor the engine cannot run on (`NodeEngine.cpuRunsEngine`). Everything in the
/// app goes through the engine, so this is all there is: it says why, rather than the
/// app closing at once as it did before.
private struct UnsupportedDevice: View {
    var body: some View {
        VStack(spacing: 20) {
            Image(AppStoreApp.launchMark).accessibilityHidden(true)
            VStack(spacing: 10) {
                Text("这台设备暂时用不了 Fish Pocket")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Palette.ink)
                Text("Fish Pocket 的引擎要用到处理器的一组指令，A10 系列芯片的设备没有，比如 iPad（第 6、7 代）和 iPad Pro（第 2 代）。引擎在这类设备上一启动就会闪退，所以这次没有启动它。")
                Text("我们正在想办法让这类设备也能用，有进展会在后续版本里更新。")
            }
            .font(.subheadline)
            .foregroundStyle(Palette.secondary)
            .multilineTextAlignment(.center)
        }
        .padding(32)
        .readableWidth()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.background.ignoresSafeArea())
    }
}

/// Continues the launch screen: the mark stays centred, the state appears under it.
private struct StartupView: View {
    let message: String

    var body: some View {
        Image(AppStoreApp.launchMark)
            .accessibilityHidden(true)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(message)
                }
                .font(.subheadline)
                .foregroundStyle(Palette.secondary)
                .offset(y: 72)
            }
            .background(Palette.background)
            .ignoresSafeArea()
    }
}

/// Said wherever the engine's log is copied or shared. Plugins write into it what
/// they please, so it is not safe to post as it is; the app cannot clean every
/// plugin's lines, so it says so instead.
struct LogPrivacyNote: View {
    var body: some View {
        Label("日志可能含有隐私信息，分享前请先检查，只发给你信任的人。", systemImage: "hand.raised")
            .font(.footnote)
            .foregroundStyle(Palette.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The engine never reached the interface: it is still being waited for long past a
/// normal launch, or it has exited. `engine.log` says which and why, and it was only
/// reachable through 设置 → 引擎日志 — behind the interface that is missing. A launch that
/// hangs is not a crash, so App Store Connect is told nothing about it either: what
/// someone copies here is the only account of it there will ever be.
private struct EngineTrouble: View {
    let headline: String
    /// When the wait began, for the running count; nil once the engine has exited.
    let since: Date?
    let logFile: URL
    /// The repair steps, while Node is still there to carry them out; nil once it has exited.
    var repair: NodeEngine?

    @State private var log = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text(headline).font(.headline).foregroundStyle(Palette.ink)
                // One Text: a stack would space the counter off the comma after it.
                // Once `main.mjs` has stopped restarting nothing is being waited for any more.
                if repair?.recovery?.state == .failed {
                    Text("试了几次都没起来，已停止自动重启。")
                } else if let since {
                    Text("已等待 ") + Text(since, style: .timer).monospacedDigit() + Text("，还在等")
                }
            }
            .font(.subheadline)
            .foregroundStyle(Palette.secondary)

            ScrollView {
                Text(log.isEmpty ? String(localized: "（日志还是空的）") : log)
                    .font(.caption2.monospaced())
                    .foregroundStyle(Palette.ink)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
            }
            .frame(minHeight: 100)
            .background(Palette.grouped, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            if let repair {
                EngineRepair(engine: repair)
            }

            LogPrivacyNote()

            HStack(spacing: 12) {
                Button("复制报告") { copyToPasteboard(report()) }
                    .buttonStyle(.capsule(repair == nil ? .primary : .secondary, height: 44))
                if FileManager.default.fileExists(atPath: logFile.path) {
                    ShareButton({ [logFile] }) { Text("分享日志") }
                        .buttonStyle(.capsule(.secondary, height: 44))
                }
            }
        }
        .padding(16)
        .readableWidth()
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Palette.background.ignoresSafeArea())
        .task {
            // A failing boot writes another round of errors every few seconds, so keep
            // up with it: what is on screen is what gets copied.
            while !Task.isCancelled {
                load()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    /// One paste that carries the whole picture: which build, which device, how long it
    /// has been, then the log. Without the first three lines a report is 「它卡住了」.
    private func report() -> String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "—"
        let build = info?["CFBundleVersion"] as? String ?? "—"
        var lines = [
            "Fish Pocket \(version) (\(build))",
            "\(deviceModel()) · iOS \(UIDevice.current.systemVersion)",
            headline,
        ]
        if let since { lines.append(String(localized: "已等待 \(Int(Date().timeIntervalSince(since))) 秒")) }
        return lines.joined(separator: "\n") + "\n\n" + (log.isEmpty ? String(localized: "（日志还是空的）") : log)
    }

    /// `iPhone18,1` and the like. The marketing name is what someone writes by hand and
    /// gets wrong; this is what tells one model from another.
    private func deviceModel() -> String {
        // A simulator would otherwise pass for the device it stands in for.
        if let simulated = ThisDevice.simulatedModel { return String(localized: "\(simulated)（模拟器）") }
        return ThisDevice.model
    }

    /// The tail is enough to see the failure repeat, and keeps a paste pasteable.
    private func load() {
        guard let handle = try? FileHandle(forReadingFrom: logFile) else { return }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        try? handle.seek(toOffset: size > 32_000 ? size - 32_000 : 0)
        log = String(decoding: handle.readDataToEndOfFile(), as: UTF8.self)
    }
}
