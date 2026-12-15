import SwiftUI
import WebKit
import Combine

/// One tab of a conversation's browser (S-87): a WKWebView, its address, and what it shows.
/// There is no proxy and no RPC; the engine runs in this app, so `localhost` reaches a dev server the agent started.
///
/// The agent drives these same pages through the browser capability (`BrowserAgent.swift`), so the user can watch
/// it and take over. That is why a page belongs to its conversation's `BrowserModel` rather than to a view: the
/// agent can open one before the user ever looks at the workbench.
@MainActor
final class BrowserPage: NSObject, ObservableObject {
    @Published var address = ""
    /// The refused address's reason, shown under the bar.
    @Published var addressError: String?
    @Published private(set) var started = false
    @Published private(set) var canGoBack = false
    @Published private(set) var canGoForward = false
    @Published private(set) var loading = false
    @Published private(set) var failure: String?
    /// The last address this page went to.
    @Published private(set) var lastURL: String?
    /// The page's own title, once it has one.
    @Published private(set) var title: String?
    /// What is on screen now, for the bar's menu.
    @Published private(set) var page: URL?
    /// The page on screen came as the site's desktop version, as WebKit settled it.
    @Published private(set) var desktop = false
    /// The agent is in the middle of an operation on this page.
    @Published private(set) var agentBusy = false
    /// A passing word under the page, such as a finished download.
    @Published private(set) var notice: String?

    /// The browser this page is a tab of: its kept scripts run here too, and its downloads are
    /// listed there and go to the working directory of its conversation.
    weak var browser: BrowserModel?
    /// What the pages wrote to the console, and the requests their scripts made (`logs`).
    var consoleLog: [[String: Any]] = []
    var networkLog: [[String: Any]] = []
    var logSeq = 0
    var cachedUserAgent: String?
    /// This page's downloads still coming, by their place in the browser's list.
    var downloadTasks: [ObjectIdentifier: Int] = [:]
    private var noticeTimer: Task<Void, Never>?

    let webView: WKWebView
    let origin: URL
    private var observations: [NSKeyValueObservation] = []
    /// `window.fishpocket` for a Mini App the agent opens here: its data only, on a copy.
    private let miniApps = MiniAppBridge(.preview)
    /// Why the last load failed, as WebKit said it, for the agent; `failure` is the user's sentence.
    private(set) var loadFailure: NSError?
    /// The agent's operations, one after another: two at once would read a page the other is changing.
    private var tail: Task<Void, Never>?
    /// The agent at work on this page, drawn over it in the workbench.
    let presence = BrowserPresence()
    /// The address or title changed: the tab set is kept again.
    var changed: (() -> Void)?

    /// Every tab of every conversation's browser shares one store of its own, kept across launches, so a site
    /// signed in to once stays signed in, for the user and for the agent. It is apart from the default store,
    /// where the engine's web view keeps its session cookie, and from Safari, which no app can read.
    static let store = WKWebsiteDataStore.dshStore(forIdentifier: UUID(uuidString: "8E4C2D1A-5B7F-4A3E-9C6D-2F1B0A9E7D45")!)

    /// Sign out of every site: cookies, storage and caches of all the conversations' browsers.
    static func clearWebsiteData() async {
        await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
        for page in BrowserModel.livePages where page.webView.url != nil { page.webView.reload() }
    }

    init(origin: URL, browser: BrowserModel?) {
        self.browser = browser
        self.origin = origin
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = Self.store
        configuration.allowsInlineMediaPlayback = true
        // As in Safari, a pinch zooms every page, including one that asks not to be zoomed
        // (`user-scalable=no`, `maximum-scale=1`), as most mobile sites do.
        configuration.ignoresViewportScaleLimits = true
        configuration.applicationNameForUserAgent = Self.safariMobileSuffix
        // 我的应用, so the agent can look at an app it made: `fishapp://<id>/`.
        configuration.setURLSchemeHandler(MiniAppServer.preview, forURLScheme: MiniAppServer.scheme)
        // A desk pet the agent is making, drawn as the app draws it: `fishpet://preview/`.
        configuration.setURLSchemeHandler(DeskPetPreviewServer.shared, forURLScheme: DeskPetPreviewServer.scheme)
        configuration.userContentController.add(
            BrowserPresence.Listener(presence), contentWorld: Self.agentWorld, name: BrowserPresence.Listener.name)
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        // The recorder posts from the page's own world, where the page's console and requests are.
        webView.configuration.userContentController.add(LogListener(self), contentWorld: .page, name: LogListener.name)
        webView.configuration.userContentController.addScriptMessageHandler(miniApps, contentWorld: .page, name: MiniAppBridge.name)
        miniApps.webView = webView
        installScripts()
        if #available(iOS 16.4, *) { webView.isInspectable = true }
        webView.allowsBackForwardNavigationGestures = true
        webView.navigationDelegate = self
        webView.uiDelegate = self
        observations = [
            webView.observe(\.canGoBack) { [weak self] view, _ in MainActor.assumeIsolated { self?.canGoBack = view.canGoBack } },
            webView.observe(\.canGoForward) { [weak self] view, _ in MainActor.assumeIsolated { self?.canGoForward = view.canGoForward } },
            webView.observe(\.isLoading) { [weak self] view, _ in MainActor.assumeIsolated { self?.loading = view.isLoading } },
            webView.observe(\.url) { [weak self] view, _ in MainActor.assumeIsolated { self?.navigated(to: view.url) } },
            webView.observe(\.title) { [weak self] view, _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    let title = view.title?.trimmed ?? ""
                    self.title = title.isEmpty ? nil : title
                    self.changed?()
                }
            },
        ]
    }

    private func navigated(to url: URL?) {
        guard let url, url.scheme == "http" || url.scheme == "https" else { return }
        page = url
        address = url.absoluteString
        lastURL = url.absoluteString
        changed?()
    }

    /// Open what the bar holds, or say why not.
    func go(_ input: String? = nil) {
        switch Self.parse(input ?? address, applicationOrigin: origin) {
        case .success(let url):
            addressError = nil
            failure = nil
            loadFailure = nil
            started = true
            address = url.absoluteString
            webView.load(URLRequest(url: url))
        case .failure(let refusal):
            addressError = refusal.message
        }
    }

    func reload() {
        failure = nil
        if webView.url == nil, let lastURL { go(lastURL) } else if loading { webView.stopLoading() } else { webView.reload() }
    }

    /// Run the agent's operations in the order they came.
    func serially<T>(_ work: @escaping @MainActor () async throws -> T) async throws -> T {
        let previous = tail
        let task = Task { @MainActor in
            await previous?.value
            agentBusy = true
            defer { agentBusy = false }
            return try await work()
        }
        tail = Task { _ = try? await task.value }
        return try await task.value
    }

    /// In a SwiftUI page now, rather than parked or nowhere.
    var onScreen: Bool { webView.window != nil && webView.superview !== webView.window }

    /// A page off screen still has to lay out and run its scripts for the agent to read it, which WebKit does
    /// only for a view in a window. So until the workbench shows it, it waits behind the window's content, the
    /// size of the window. The workbench takes it from here by adding it to its own page.
    func attachIfDetached() {
        guard webView.window == nil else { return }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let windows = scenes.flatMap(\.windows)
        guard let window = windows.first(where: \.isKeyWindow) ?? windows.first else { return }
        webView.frame = window.bounds
        window.insertSubview(webView, at: 0)
    }

    func close() {
        changed = nil
        presence.finish()
        webView.stopLoading()
        if webView.superview === webView.window { webView.removeFromSuperview() }
    }

    /// What page-agent's effects on the page should be (`entry.js`'s `presence`).
    struct PageEffects: Equatable {
        var shown: Bool
        var action: String?
        var done: Bool
    }

    /// The effects as last asked for; a page that loads afresh gets them again.
    private var effects = PageEffects(shown: false, action: nil, done: true)

    func showEffects(_ effects: PageEffects) {
        self.effects = effects
        sendEffects()
    }

    fileprivate func sendEffects() {
        guard webView.url != nil else { return }
        let state: [String: Any] = ["shown": effects.shown, "action": effects.action ?? NSNull(), "done": effects.done]
        webView.callAsyncJavaScript(
            "await globalThis.__dshBrowser?.presence(state)", arguments: ["state": state], in: nil, in: Self.agentWorld
        ) { _ in }
    }

    // MARK: Desktop or mobile version

    /// The version asked for by site, as Safari's 「请求桌面网站」: kept across launches and shared by every
    /// tab of every conversation's browser, the agent's too. A site with no choice gets WebKit's own (mobile on a phone).
    private static let contentModesKey = "dsh.browser.contentModes"

    /// The name a choice is kept under: `www.` and `m.` are one site dressed two ways, and a site with a
    /// desktop and a mobile host often sends a browser from one to the other.
    static func site(of url: URL) -> String? {
        guard var host = url.host()?.lowercased(), !host.isEmpty else { return nil }
        for prefix in ["www.", "m.", "mobile.", "wap."] where host.hasPrefix(prefix) && host.split(separator: ".").count > 2 {
            host.removeFirst(prefix.count)
            break
        }
        return host
    }

    /// The choice for this address: its site's, or that of a site it is under.
    static func asksForDesktop(_ url: URL) -> Bool? {
        guard let site = site(of: url) else { return nil }
        let modes = UserDefaults.standard.dictionary(forKey: contentModesKey) as? [String: Bool] ?? [:]
        // A one-word host such as `localhost` is a site of its own.
        if let desktop = modes[site] { return desktop }
        // A domain's choice holds under it too (`docs.example.com` under `example.com`). An address has
        // nothing above it: `127.0.0.1` is not under `0.0.1`.
        guard !isAddress(site) else { return nil }
        var labels = site.split(separator: ".").dropFirst()
        while labels.count >= 2 {
            if let desktop = modes[labels.joined(separator: ".")] { return desktop }
            labels.removeFirst()
        }
        return nil
    }

    /// The version a site with no choice gets, as WebKit picks it: mobile on a phone, desktop on an iPad unless
    /// its window is narrow. Picked here rather than left to WebKit so the user agent can be set to match.
    private var desktopByDefault: Bool {
        guard UIDevice.current.userInterfaceIdiom == .pad else { return false }
        return webView.window?.traitCollection.horizontalSizeClass != .compact
    }

    // MARK: User agent

    /// The user agent goes out as Safari's on this device, word for word. WebKit's own leaves out Safari's
    /// `Version/… Safari/…`, and some sites take a browser without it for an outdated one: bilibili's
    /// desktop site sends it to a 「浏览器版本过低」 page.
    ///
    /// Safari's version is the system's, major and minor (`Version/27.2`); the `Safari/` numbers have not
    /// moved in years. WebKit adds the application name to both versions' user agents, so it carries the
    /// mobile ending, and a desktop page is sent with the whole of Safari's desktop user agent instead.
    private static let safariVersion: String = {
        let parts = UIDevice.current.systemVersion.split(separator: ".")
        return "\(parts.first ?? "0").\(parts.count > 1 ? parts[1] : "0")"
    }()
    private static let safariMobileSuffix = "Version/\(safariVersion) Mobile/15E148 Safari/604.1"
    /// WebKit's desktop user agent, a Mac's, frozen like Safari's own, with Safari's ending.
    private static let safariDesktopUserAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/\(safariVersion) Safari/605.1.15"

    /// An IP address rather than a name: IPv6 has colons, IPv4 is all numbers.
    private static func isAddress(_ host: String) -> Bool {
        host.contains(":") || host.split(separator: ".").allSatisfy { $0.allSatisfy(\.isNumber) }
    }

    static func setDesktop(_ desktop: Bool, for url: URL) {
        guard let site = site(of: url) else { return }
        var modes = UserDefaults.standard.dictionary(forKey: contentModesKey) as? [String: Bool] ?? [:]
        modes[site] = desktop
        UserDefaults.standard.set(modes, forKey: contentModesKey)
    }

    /// On a phone, WebKit's desktop version sends a Mac's user agent but still lays the page out as wide as
    /// the screen when the page asks for `width=device-width`, so a desktop layout spills off the side. As
    /// Safari does, lay it out as wide as a small laptop and let it zoom out to fit; a pinch zooms back in.
    /// Only for a desktop version on a narrow screen: an iPad's own desktop pages are left alone.
    static let desktopViewport = WKUserScript(source: """
    (() => {
      if (!/Macintosh/.test(navigator.userAgent) || screen.width >= 1024) return;
      const content = 'width=1024';
      const fix = () => {
        const metas = document.querySelectorAll('meta[name="viewport" i]');
        if (metas.length === 0) {
          const meta = document.createElement('meta');
          meta.name = 'viewport';
          meta.content = content;
          (document.head || document.documentElement).appendChild(meta);
        }
        for (const meta of metas) if (meta.content !== content) meta.content = content;
      };
      fix();
      // A script-built page adds or rewrites its viewport later; only the head is watched.
      const watch = () => {
        fix();
        if (document.head) new MutationObserver(fix).observe(document.head, { childList: true, subtree: true, attributes: true, attributeFilter: ['content'] });
      };
      if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', watch, { once: true }); else watch();
    })();
    """, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: agentWorld)

    /// Switch the page on screen to the other version and load it again.
    func setDesktop(_ desktop: Bool) {
        guard let url = page else { return }
        Self.setDesktop(desktop, for: url)
        failure = nil
        loadFailure = nil
        webView.reload()
    }

    /// Say something under the page for a few seconds.
    func showNotice(_ text: String) {
        notice = text
        noticeTimer?.cancel()
        noticeTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(6))
            guard !Task.isCancelled else { return }
            self?.notice = nil
        }
    }

    func back() { webView.goBack() }
    func forward() { webView.goForward() }

    fileprivate func failed(_ error: Error) {
        let error = error as NSError
        // A newer navigation replaced this one.
        if error.domain == NSURLErrorDomain, error.code == NSURLErrorCancelled { return }
        // The response became a download (WebKit's "frame load interrupted"): the page stays as it was.
        if error.domain == "WebKitErrorDomain", error.code == 102 { return }
        loadFailure = error
        failure = String(localized: "页面加载失败 (\(error.code)): \(error.localizedDescription)")
    }

    fileprivate func clearFailure() {
        failure = nil
        loadFailure = nil
    }

    enum Refusal: Error {
        case empty, invalid, credentials, applicationOrigin, unsupportedScheme

        var message: String {
            switch self {
            case .empty: String(localized: "请输入地址。")
            case .invalid: String(localized: "这个地址无效或过长。")
            case .credentials: String(localized: "地址不能包含用户名或密码。")
            case .applicationOrigin: String(localized: "不能在嵌入浏览器中打开 DSH 应用自身。")
            case .unsupportedScheme: String(localized: "只支持 HTTP 和 HTTPS 地址；本地文件请使用文档预览。")
            }
        }
    }

    /// `parseBrowserAddress`, with one change: a bare loopback address means `http`
    /// here, because that is what a dev server on this device speaks.
    static func parse(_ input: String, applicationOrigin: URL) -> Result<URL, Refusal> {
        let trimmed = input.trimmed
        if trimmed.isEmpty { return .failure(.empty) }
        if trimmed.count > 16384 { return .failure(.invalid) }
        let hasScheme = trimmed.range(of: #"^[A-Za-z][A-Za-z\d+.-]*:(?!\d+(?:[/?#]|$))"#, options: .regularExpression) != nil
        let candidate = hasScheme ? trimmed : (isLoopback(trimmed) ? "http://" : "https://") + trimmed
        guard let url = URL(string: candidate), let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return .failure(.invalid) }
        if components.user != nil || components.password != nil { return .failure(.credentials) }
        guard let scheme = url.scheme?.lowercased() else { return .failure(.unsupportedScheme) }
        if scheme == MiniAppServer.scheme {
            guard let host = url.host(), MiniApp.validId(host) else { return .failure(.invalid) }
            return .success(url)
        }
        if scheme == DeskPetPreviewServer.scheme {
            guard url.host() == DeskPetPreviewServer.host else { return .failure(.invalid) }
            return .success(url)
        }
        guard scheme == "http" || scheme == "https" else { return .failure(.unsupportedScheme) }
        guard let host = url.host(), !host.isEmpty else { return .failure(.invalid) }
        if sameOrigin(url, applicationOrigin) { return .failure(.applicationOrigin) }
        return .success(url)
    }

    private static func isLoopback(_ address: String) -> Bool {
        let host = address.prefix { !"/?#".contains($0) }
        return host == "localhost" || host.hasPrefix("localhost:") || host.hasPrefix("127.") || host.hasPrefix("0.0.0.0") || host.hasPrefix("[::1]")
    }

    private static func sameOrigin(_ url: URL, _ origin: URL) -> Bool {
        func port(_ url: URL) -> Int? { url.port ?? (url.scheme == "https" ? 443 : url.scheme == "http" ? 80 : nil) }
        let hosts: Set<String> = ["localhost", "127.0.0.1", "[::1]", "::1"]
        let sameHost = url.host() == origin.host() || (hosts.contains(url.host() ?? "") && hosts.contains(origin.host() ?? ""))
        return sameHost && port(url) == port(origin)
    }
}

extension BrowserPage: WKNavigationDelegate, WKUIDelegate {
    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        clearFailure()
        desktop = navigation.effectiveContentMode == .desktop
        recordPageLoad(webView.url)
    }

    /// Each page goes out as the version its site was asked for, which is what the server sees in the
    /// user agent and how wide the page lays out. Frames inside it follow the page.
    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        preferences: WKWebpagePreferences,
        decisionHandler: @escaping @MainActor (WKNavigationActionPolicy, WKWebpagePreferences) -> Void
    ) {
        if navigationAction.targetFrame?.isMainFrame ?? true, let url = navigationAction.request.url {
            let desktop = Self.asksForDesktop(url) ?? desktopByDefault
            preferences.preferredContentMode = desktop ? .desktop : .mobile
            webView.customUserAgent = desktop ? Self.safariDesktopUserAgent : nil
            cachedUserAgent = nil
        }
        // A link marked `download` is saved, not shown.
        decisionHandler(navigationAction.shouldPerformDownload ? .download : .allow, preferences)
    }

    /// What the page cannot show (a zip, a document it has no viewer for) or the server says is an
    /// attachment is downloaded into the working directory rather than failing to load.
    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationResponse: WKNavigationResponse,
        decisionHandler: @escaping @MainActor (WKNavigationResponsePolicy) -> Void
    ) {
        let disposition = (navigationResponse.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition") ?? ""
        let attachment = disposition.lowercased().hasPrefix("attachment")
        decisionHandler(navigationResponse.isForMainFrame && (attachment || !navigationResponse.canShowMIMEType) ? .download : .allow)
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        sendEffects()
        looksChanged()
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { failed(error) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { failed(error) }

    /// `target=_blank` and `window.open` stay in the one page this bar controls.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil { webView.load(navigationAction.request) }
        return nil
    }
}

/// A conversation's browser in the workbench or full screen: the tab in front, its bar, and the tabs.
struct WorkbenchBrowser: View {
    @ObservedObject var model: BrowserModel
    @EnvironmentObject private var app: AppModel

    var body: some View {
        Group {
            if let tab = model.selected, let page = tab.page {
                BrowserPageView(model: model, page: page).id(tab.id)
            } else {
                // A tab whose page was let go to save memory comes back when it is in front again.
                Palette.background.onAppear { model.reviveSelected() }
            }
        }
        // Minor mode: the pages, here and full screen, wait for the guardian.
        .guardianLocked("未成年人模式下，浏览网页要监护人输入密码。")
        .dshOnChangeValue(of: model.selectedId) { _ in model.reviveSelected() }
        .onDisappear {
            // The conversation was archived while its page was on screen, where it was left alone:
            // once it is put away, it goes too. After a moment, when the page has left the window.
            // A Bot's browser is the Bot's, whose earlier parts are archived as it moves on: it stays.
            let id = model.owner
            guard app.isArchived(id) else { return }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(600))
                BrowserModel.releasePages(of: [id])
            }
        }
    }
}

/// One tab on screen: its page (or where to start), and the bar under it.
private struct BrowserPageView: View {
    @ObservedObject var model: BrowserModel
    @ObservedObject var page: BrowserPage
    @Environment(\.browserPreviewRoom) private var previewRoom
    @FocusState private var editing: Bool
    @State private var confirmingClear = false
    @State private var showingTabs = false

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                BrowserWebView(webView: page.webView)
                    .overlay { BrowserAgentOverlay(model: page) }
                    .opacity(page.started ? 1 : 0)
                if !page.started { start }
            }
            if let error = page.addressError {
                notice(error)
            } else if let failure = page.failure {
                notice(failure)
            } else if let passing = page.notice {
                notice(passing, color: Palette.secondary)
            }
            bar
        }
        .background(Palette.background)
        // On the page rather than the menu: a dialog hung on a Menu can fail to present.
        .confirmationDialog("清除网站数据？", isPresented: $confirmingClear, titleVisibility: .visible) {
            Button("清除", role: .destructive) { Task { await BrowserPage.clearWebsiteData() } }
        } message: {
            Text("所有会话的浏览器都会退出登录，Cookie 和网站存储一并删除。")
        }
        .sheet(isPresented: $showingTabs) { BrowserTabsSheet(model: model) }
        .onAppear(perform: takeFocus)
        .dshOnChangeValue(of: showingTabs) { showing in if !showing { takeFocus() } }
    }

    /// A blank tab the user just opened: the cursor goes to its address bar, once nothing covers it.
    private func takeFocus() {
        guard model.focusesAddress, !showingTabs, !page.started else { return }
        model.focusesAddress = false
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            editing = true
        }
    }

    /// Under the thumb, as in Safari; it rides up on the keyboard while typing an address.
    private var bar: some View {
        HStack(spacing: 0) {
            button("chevron.backward", "后退", enabled: page.canGoBack) { page.presence.dismiss(); page.back() }
            button("chevron.forward", "前进", enabled: page.canGoForward) { page.presence.dismiss(); page.forward() }
            HStack(spacing: 6) {
                TextField("输入 HTTP(S) 地址", text: $page.address)
                    .font(.subheadline)
                    .keyboardType(.URL)
                    .textContentType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.go)
                    .focused($editing)
                    .onSubmit { page.presence.dismiss(); page.go() }
                if page.loading { ProgressView().controlSize(.small) }
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 36)
            .background(Palette.bubble, in: Capsule())
            .padding(.horizontal, 4)
            tabsButton
            more
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
    }

    /// As in Safari: a tap shows the tabs, a long press opens or closes one.
    private var tabsButton: some View {
        Menu {
            Button { newTab() } label: { Label("新建标签页", systemImage: "plus.square.on.square") }
            if let tab = model.selected {
                Button(role: .destructive) { model.close(tab) } label: { Label("关闭此标签页", systemImage: "xmark.square") }
            }
        } label: {
            TabCount(count: model.tabs.count)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        } primaryAction: {
            Haptics.tap()
            editing = false
            showingTabs = true
        }
        .accessibilityLabel("标签页")
        .accessibilityValue(Text("\(model.tabs.count) 个"))
    }

    private func newTab() {
        Haptics.tap()
        // A new tab starts at its address bar, as in Safari: the new tab's own view takes it.
        model.focusesAddress = true
        model.newTab()
    }

    private var more: some View {
        Menu {
            Button { page.presence.dismiss(); page.reload() } label: {
                Label(page.loading ? "停止" : "刷新", systemImage: page.loading ? "xmark" : "arrow.clockwise")
            }
            .disabled(!page.started && page.lastURL == nil)
            Button { page.setDesktop(!page.desktop) } label: {
                if page.desktop {
                    Label("请求移动版网站", systemImage: "iphone")
                } else {
                    Label("请求电脑版网站", systemImage: "desktopcomputer")
                }
            }
            .disabled(page.page == nil)
            Button {
                if let url = page.page { UIApplication.shared.open(url) }
            } label: {
                Label("在系统浏览器中打开", systemImage: "safari")
            }
            .disabled(page.page == nil)
            if let url = page.page {
                Button { presentShareSheet([url]) } label: { Label("分享", systemImage: "square.and.arrow.up") }
            }
            Divider()
            // The way back for the chat's picture the user closed (`BrowserPreviewSetting`). A menu's
            // own checkmark: the window's switch style draws it greyed out here.
            Toggle(isOn: previewSwitch) {
                Label("在聊天中显示预览", systemImage: "pip")
            }
            .toggleStyle(.automatic)
            Divider()
            Button(role: .destructive) { confirmingClear = true } label: {
                Label("清除网站数据", systemImage: "trash")
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.body)
                .foregroundStyle(Palette.ink)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("更多")
    }

    /// A group chat has one switch for all its browsers (`GroupPreviews`); elsewhere it is the browser's.
    private var previewSwitch: Binding<Bool> {
        if let previewRoom {
            return Binding(get: { GroupPreviews.shared.isShown(previewRoom) }, set: { GroupPreviews.shared.show($0, room: previewRoom) })
        }
        return Binding(get: { model.previewShown }, set: { model.showPreview($0) })
    }

    private func button(_ icon: String, _ label: LocalizedStringKey, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            Image(systemName: icon)
                .font(.body)
                .foregroundStyle(enabled ? Palette.ink : Palette.faint)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .disabled(!enabled)
        .accessibilityLabel(label)
    }

    private func notice(_ text: String, color: Color = Palette.removed) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(color)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.top, 8)
    }

    /// A tab before its first page: the tabs open when the app last ran, and what this browser is for.
    private var start: some View {
        BrowserStartPage(model: model)
    }
}

/// A blank tab's page. The browser is the user's and the agent's alike, and most people meet it
/// here first: it says what the agent can do in it, with requests to try, rather than how to reach a
/// dev server. A request tapped goes into the conversation's input, to send as is or to change first.
private struct BrowserStartPage: View {
    @ObservedObject var model: BrowserModel
    @Environment(\.sessionModel) private var session
    @Environment(\.browserLinks) private var links
    @Environment(\.dismiss) private var dismiss

    /// Things people ask an agent to do in a browser, each a request that works when sent as is.
    private struct Idea: Identifiable {
        let icon: String
        let title: LocalizedStringResource
        let request: LocalizedStringResource
        var id: String { icon }
    }

    private static let ideas: [Idea] = [
        Idea(icon: "play.rectangle", title: "刷视频", request: "打开哔哩哔哩，帮我挑几个这周值得看的科技视频"),
        Idea(icon: "bubble.left.and.bubble.right", title: "看社交媒体", request: "打开 X，看看我关注的人今天都在聊什么"),
        Idea(icon: "cart", title: "购物比价", request: "帮我比一比 AirPods Pro 在几家购物网站上的价格"),
        Idea(icon: "hammer", title: "测试和调试网页", request: "打开你刚做的网页，帮我从头到尾测一遍，有问题直接修"),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                hero
                if !model.restorable.isEmpty { restore }
                ideas
                notes
            }
            .frame(maxWidth: 560, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 20)
            .padding(.vertical, 28)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: 12) {
            Image(systemName: "globe")
                .font(.system(size: 26, weight: .regular))
                .foregroundStyle(Palette.ink)
                .frame(width: 52, height: 52)
                .background(Palette.field, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: "sparkle")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Palette.onInk)
                        .frame(width: 22, height: 22)
                        .background(Palette.spot, in: Circle())
                        .overlay(Circle().strokeBorder(Palette.background, lineWidth: 2))
                        .offset(x: 6, y: 6)
                }
                .accessibilityHidden(true)
                .padding(.bottom, 4)
            Text("你和 Agent 共用的浏览器")
                .font(.title2.weight(.semibold))
                .foregroundStyle(Palette.ink)
            Text("在聊天里说一声，Agent 就会在这里替你打开网页、点按、输入、整理信息。它做事时你可以在这里看着，也可以随时让它停下。")
                .font(.subheadline)
                .foregroundStyle(Palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private var restore: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("上次打开").font(.footnote.weight(.medium)).foregroundStyle(Palette.secondary)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(model.restorable.prefix(3).enumerated()), id: \.offset) { _, saved in
                    Text(saved.title ?? saved.url).font(.callout).foregroundStyle(Palette.ink).lineLimit(1).truncationMode(.middle)
                }
                if model.restorable.count > 3 {
                    Text("还有 \(model.restorable.count - 3) 个标签页").font(.footnote).foregroundStyle(Palette.secondary)
                }
            }
            Button(model.restorable.count == 1 ? "恢复页面" : "恢复 \(model.restorable.count) 个标签页") { model.restore() }
                .buttonStyle(.capsule(height: 44, fill: false))
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.field, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var ideas: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("可以让 Agent 帮你").font(.footnote.weight(.medium)).foregroundStyle(Palette.secondary)
                if session != nil {
                    Text("点一下，这句话会放进输入框，改一改再发也行。").font(.footnote).foregroundStyle(Palette.faint)
                }
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 240), spacing: 10)], spacing: 10) {
                ForEach(Self.ideas) { idea in
                    if session != nil {
                        Button { ask(String(localized: idea.request)) } label: { card(idea, tappable: true) }
                            .buttonStyle(.plain)
                    } else {
                        card(idea, tappable: false)
                    }
                }
            }
        }
    }

    private func card(_ idea: Idea, tappable: Bool) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: idea.icon)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(Palette.ink)
                .frame(width: 34, height: 34)
                .background(Palette.background, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(idea.title).font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink)
                // Quoted as each language quotes speech: 「」 in Japanese and Taiwan's Chinese.
                Text("“\(String(localized: idea.request))”")
                    .font(.footnote)
                    .foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if tappable {
                Image(systemName: "arrow.up.left")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Palette.faint)
                    .padding(.top, 2)
                    .accessibilityHidden(true)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 72, alignment: .topLeading)
        .background(Palette.field, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var notes: some View {
        VStack(alignment: .leading, spacing: 10) {
            note("person.crop.circle.badge.checkmark", "要用你的账号？先在这里登录，Agent 就能接着用。所有会话的浏览器共用登录状态。")
            // For people building sites with the agent; out of the way of everyone else.
            note("chevron.left.forwardslash.chevron.right", "Agent 在这台设备上启动的网页服务，地址栏输入 localhost 加端口即可打开。")
        }
    }

    private func note(_ icon: String, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: icon).font(.footnote).foregroundStyle(Palette.faint).accessibilityHidden(true)
            Text(text).font(.footnote).foregroundStyle(Palette.faint).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Into the conversation's input. A browser over the conversation steps aside so the input shows;
    /// one beside it stays.
    private func ask(_ text: String) {
        guard let session else { return }
        Haptics.tap()
        let composer = session.composer
        composer.text = text
        guard links?.beside != true else {
            composer.requestFocus()
            return
        }
        dismissKeyboard()
        dismiss()
        Task { @MainActor in
            // Once the sheet is down, or the field would not take the keyboard.
            try? await Task.sleep(for: .milliseconds(450))
            composer.requestFocus()
        }
    }
}

/// The tab button's face: how many tabs, in a rounded square.
private struct TabCount: View {
    let count: Int

    var body: some View {
        Text(verbatim: count > 99 ? ":)" : "\(count)")
            .font(.system(size: count > 9 ? 10 : 12, weight: .semibold, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(Palette.ink)
            .frame(width: 21, height: 21)
            .overlay { RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Palette.ink, lineWidth: 1.6) }
    }
}

/// The browser opened from the chat (full screen, or as a sheet for a link in a reply): the page alone, without the workbench's other tabs.
struct FullScreenBrowser: View {
    @ObservedObject var model: BrowserModel
    /// A group chat's: a row over the page switches between its members' browsers and its own.
    var roomId: String?
    let close: () -> Void
    @EnvironmentObject private var app: AppModel
    /// The browser picked in that row; until then, the one it opened on.
    @OptionalObservedObject private var picked: BrowserModel? = nil

    var body: some View {
        let browsers = roomId.map { GroupBrowsers.list(roomId: $0, in: app) } ?? []
        let shown = picked ?? model
        NavigationStack {
            WorkbenchBrowser(model: shown)
                .id(ObjectIdentifier(shown))
                .environment(\.browserPreviewRoom, roomId)
                .navigationTitle(Self.site(shown.url) ?? String(localized: "浏览器"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar(.visible, for: .navigationBar)
                .toolbar {
                    // Putting it away, not closing it: the pages stay open, and the agent goes on in
                    // them. A ✕ here read as closing the browser. Tabs close from the tab button.
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button(action: close) { Image(systemName: "chevron.down") }
                            .accessibilityLabel("收起浏览器")
                    }
                }
                .steadyBar()
                .safeAreaInset(edge: .top, spacing: 0) {
                    // One browser alone needs no switch.
                    if browsers.count > 1 || (browsers.count == 1 && browsers[0].model !== shown) {
                        BrowserOwnerRow(browsers: browsers, room: roomId.flatMap(app.botTeam.room), shown: shown) { picked = $0 }
                    }
                }
        }
    }

    /// `www.` says nothing; the rest of the host is the site.
    static func site(_ url: URL?) -> String? {
        guard let host = url?.host(), !host.isEmpty else { return nil }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}

/// A tab has one web view, and it can be on screen in one place at a time: the workbench, or
/// the browser opened full screen from the chat. The holder that comes into a window takes it; the one
/// that leaves gives it back to another still on screen, so the workbench has its page again.
private struct BrowserWebView: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context: Context) -> Holder { Holder(webView) }
    func updateUIView(_ view: Holder, context: Context) {}

    final class Holder: UIView {
    let webView: WKWebView
        private static let all = NSHashTable<Holder>.weakObjects()

        init(_ webView: WKWebView) {
            self.webView = webView
            super.init(frame: .zero)
            Self.all.add(self)
            adopt()
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil {
                adopt()
            } else if webView.superview === self,
                      let other = Self.all.allObjects.last(where: { $0 !== self && $0.webView === webView && $0.window != nil }) {
                other.adopt()
            }
        }

        /// Whatever size the page was in elsewhere, here it is this holder's.
        override func layoutSubviews() {
            super.layoutSubviews()
            if webView.superview === self, webView.frame != bounds { webView.frame = bounds }
        }

        private func adopt() {
            guard webView.superview !== self else { return }
            webView.removeFromSuperview()
            webView.frame = bounds
            addSubview(webView)
            setNeedsLayout()
        }
    }
}

extension EnvironmentValues {
    /// The group chat a browser on screen was opened from: the chat's picture of it has one switch
    /// for the whole group (`GroupPreviews`).
    @Entry var browserPreviewRoom: String?
}

/// A group chat's browsers, one capsule each, over the page: the group's own and each member's that
/// has been used, the one shown filled. A green dot: that one's agent is at work there.
private struct BrowserOwnerRow: View {
    @EnvironmentObject private var app: AppModel
    let browsers: [GroupBrowser]
    let room: RoomInfo?
    @ObservedObject var shown: BrowserModel
    let pick: (BrowserModel) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(browsers) { browser in
                    let on = browser.model === shown
                    Button {
                        Haptics.select()
                        pick(browser.model)
                    } label: {
                        HStack(spacing: 6) {
                            OwnerFace(owner: browser.owner, room: room, size: 24)
                            Text(name(of: browser.owner)).font(.subheadline.weight(.medium)).lineLimit(1)
                            if browser.busy {
                                Circle().fill(Palette.running).frame(width: 7, height: 7)
                            }
                        }
                        .foregroundStyle(on ? Palette.onInk : Palette.ink)
                        .padding(.leading, 5)
                        .padding(.trailing, 12)
                        .frame(height: 34)
                        .background(on ? Palette.ink : Palette.field, in: Capsule())
                        .hitTarget()
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 2)
        }
        .padding(.bottom, 6)
        .background(Palette.background)
        .overlay(alignment: .bottom) { Palette.stroke.frame(height: 0.5) }
    }

    /// The group's own goes by the group's name.
    private func name(of owner: GroupBrowser.Owner) -> String {
        switch owner {
        case .group: room.map { app.botTeam.name(of: $0) } ?? String(localized: "浏览器")
        case .member(_, let name): name
        }
    }
}
