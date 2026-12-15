import SafariServices
import SwiftUI

/// What the app can and cannot see of a DeepSeek sign-in, shown wherever sign-in starts.
struct SignInPrivacyNote: View {
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "lock.shield").font(.subheadline).foregroundStyle(Palette.secondary)
            Text("登录在 DeepSeek 官方页面完成，本 App 读不到你的任何登录信息：登录页运行在与 App 隔离的系统 Safari 中。")
                .font(.footnote)
                .foregroundStyle(Palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.control, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// One way in on the 开始使用 sheet: a card, the whole of it a button. The ways are drawn alike.
struct SignInChoice: View {
    let icon: String
    let title: LocalizedStringKey
    let detail: LocalizedStringKey
    var busy = false
    /// The way in we offer first (Fish Pocket): drawn in ink, the others on grey.
    var prominent = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: icon)
                    .font(.system(size: 18, weight: .semibold))
                    .frame(width: 40, height: 40)
                    .foregroundStyle(prominent ? Palette.ink : Palette.onInk)
                    .background(prominent ? Palette.onInk : Palette.ink, in: Circle())
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.headline)
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(prominent ? Palette.onInk.opacity(0.75) : Palette.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Group {
                    if busy { ProgressView().inkTint() }
                    else { Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).opacity(0.5) }
                }
                .frame(height: 40)
            }
            .foregroundStyle(prominent ? Palette.onInk : Palette.ink)
            .multilineTextAlignment(.leading)
            .padding(16)
            .background(prominent ? Palette.ink : Palette.control, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(PressableCardStyle())
        .disabled(busy)
    }
}

/// A card that sinks a little under the finger.
struct PressableCardStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.spring(response: 0.2, dampingFraction: 0.85), value: configuration.isPressed)
    }
}

/// The official SignInDialog: its title and actions follow `account/watch`'s
/// attempt. Platform's authorize page opens in an in-app Safari; the engine
/// receives the callback on 127.0.0.1, and the sheets close on their own
/// once the account is stored.
struct SignInSheet: View {
    /// Start signing in on appear (the 登录 buttons outside this sheet).
    var autoStart = false
    /// The Fish Pocket credits alternative; nil hides it.
    var useFishPocket: (() -> Void)?

    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var safari: SFSafariViewController?
    @State private var openedAttempt: String?
    @State private var busy = false
    @State private var localFailed = false
    @State private var copied: Bool?
    /// Opens just tall enough for the ways in; larger text scrolls them.
    @State private var detent = Self.choicesDetent
    private static let choicesDetent = PresentationDetent.height(410)

    private var account: AccountModel { app.account }
    private var phase: String? { account.phase }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Text(title).font(.title3.weight(.semibold)).foregroundStyle(Palette.ink)
                if account.attemptActive { ProgressView().controlSize(.small) }
            }
            description
            if account.attemptActive {
                SignInPrivacyNote()
                Spacer(minLength: 0)
                actions
            } else {
                ScrollView { choices }
                    .dshScrollBounceBehavior(.basedOnSize)
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 28)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Palette.background)
        .presentationDetents([.medium, Self.choicesDetent, .large], selection: $detent)
        // Waiting on the browser needs little room; back to the choices, tall again.
        .dshOnChangeValue(of: account.attemptActive) { active in detent = active ? .medium : Self.choicesDetent }
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(phase == "committing")
        .task {
            if autoStart && !account.attemptActive && !account.signedIn {
                // The notice comes over the sheet, once the sheet is up (mainland edition).
                if Edition.isMainland { try? await Task.sleep(for: .milliseconds(450)) }
                guard !Task.isCancelled else { return }
                if await !start() { dismiss() }
            } else { openBrowserIfNeeded() }
        }
        .dshOnChangeValue(of: account.view) { _ in update() }
        .onDisappear {
            // Closing the dialog gives the attempt up, as on the web; Safari covering it does not.
            guard safari?.presentingViewController == nil else { return }
            if account.attemptActive && phase != "committing" { Task { await account.cancelSignIn() } }
        }
    }

    private var title: LocalizedStringKey {
        if localFailed || phase == "failed" { return "登录失败" }
        if phase == "expired" { return "登录已超时" }
        if account.attemptActive { return "等待登录" }
        return "开始使用"
    }

    @ViewBuilder
    private var description: some View {
        Group {
            if localFailed || phase == "failed" {
                Text(account.attempt?["errorCode"].string == "no-response" ? "操作未完成，可能是网络异常，请检查你的网络状况后重试" : "操作未完成，请重试。")
            } else if phase == "expired" {
                Text("请重新登录后继续操作。")
            } else if account.attemptActive {
                VStack(alignment: .leading, spacing: 6) {
                    Text("没有自动打开登录页？也可以复制登录链接，在其他浏览器里完成登录。")
                    Button(copyLabel) { copyLink() }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Palette.ink)
                        .disabled(account.authorizeURL(colorScheme) == nil)
                }
            } else {
                Text("选一种方式连接模型，就能开始对话。你的项目和文件都保存在本机。")
            }
        }
        .font(.subheadline)
        .foregroundStyle(Palette.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var copyLabel: LocalizedStringKey {
        switch copied {
        case true?: "链接已复制"
        case false?: "复制失败"
        case nil: "复制登录链接"
        }
    }

    /// The ways in, side by side: the Fish Pocket account (when this build has the service) and
    /// the DeepSeek account. Choosing one is the whole decision; an API key is added in settings.
    @ViewBuilder
    private var choices: some View {
        VStack(spacing: 10) {
            if let useFishPocket {
                SignInChoice(
                    icon: "sparkles",
                    title: "Fish Pocket 账号",
                    detail: "在 App 内购买额度，按用量扣费。",
                    prominent: true
                ) { dismiss(); useFishPocket() }
            }
            SignInChoice(
                icon: "person.crop.circle",
                title: phase == "expired" || phase == "failed" || localFailed ? "重新登录 DeepSeek 账号" : "DeepSeek 账号",
                detail: "用 DeepSeek 开放平台账号登录，对话使用账号余额。",
                busy: busy
            ) { Task { await start() } }
        }
    }

    private var actions: some View {
        HStack(spacing: 12) {
            Button("取消") { Task { await account.cancelSignIn() } }
                .buttonStyle(.capsule(.outline))
                .disabled(phase == "committing")
            Button("打开浏览器") { account.authorizeURL(colorScheme).map(openBrowser) }
                .buttonStyle(.capsule())
                .disabled(phase == "committing" || account.authorizeURL(colorScheme) == nil)
        }
    }

    /// False when the notice before a DeepSeek sign-in was turned down.
    @discardableResult
    private func start() async -> Bool {
        // What signing in to DeepSeek means here, every time (mainland edition).
        guard await LineNotice.confirmDeepSeekSignIn() else { return false }
        busy = true
        localFailed = false
        defer { busy = false }
        do {
            try await account.startSignIn()
            openBrowserIfNeeded()
        } catch {
            localFailed = true
            Haptics.error()
        }
        return true
    }

    /// Open the authorize page once per attempt, as soon as its URL arrives.
    private func openBrowserIfNeeded() {
        guard account.attemptActive, let id = account.attempt?["id"].string, openedAttempt != id,
              let url = account.authorizeURL(colorScheme) else { return }
        openedAttempt = id
        copied = nil
        openBrowser(url)
    }

    private func openBrowser(_ url: URL) {
        InAppSafari.close(safari)
        safari = InAppSafari.open(url)
    }

    private func closeBrowser() {
        InAppSafari.close(safari)
        safari = nil
    }

    private func update() {
        if account.signedIn {
            Haptics.success()
            // Safari sits on this sheet: take it down first, then the sheet.
            let open = safari?.presentingViewController != nil
            closeBrowser()
            Task {
                if open { try? await Task.sleep(for: .milliseconds(450)) }
                dismiss()
            }
            return
        }
        if ["failed", "expired", "cancelled", "succeeded"].contains(phase ?? "") { closeBrowser() }
        openBrowserIfNeeded()
    }

    private func copyLink() {
        guard let url = account.authorizeURL(colorScheme) else { copied = false; return }
        copyToPasteboard(url.absoluteString)
        copied = true
        Task {
            try? await Task.sleep(for: .seconds(2))
            copied = nil
        }
    }
}

/// 探索 → 模型设置 → DeepSeek 账号 (`settings.section#account`): identity, wallet balances,
/// usage and top-up, with the API Key alternative and sign-out below.
/// The DeepSeek API key as a way in of its own (模型设置 › 连接方式): set, replaced or cleared in an alert.
struct DeepSeekKeyRow: View {
    @EnvironmentObject private var app: AppModel
    @State private var keySet = false
    @State private var editing = false
    @State private var draft = ""

    var body: some View {
        Button {
            Task {
                guard await OwnServiceNotice.confirm() else { return }
                draft = ""
                editing = true
            }
        } label: {
            LabeledContent {
                Text(keySet ? "已设置" : "未设置").lineLimit(1)
            } label: {
                Label("DeepSeek API Key", systemImage: "key")
            }
        }
        .task(id: app.revision("credentials/reference-updated")) { await load() }
        .alert("DeepSeek API Key", isPresented: $editing) {
            SecureField("sk-…", text: $draft)
            Button("取消", role: .cancel) {}
            if keySet { Button("清除", role: .destructive) { Task { _ = try? await app.client.call("credentials/unset", ["ref": "DEEPSEEK_API_KEY"]); await load() } } }
            Button("保存") {
                let key = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                // Saving nothing would wipe the key; 清除 is the way to remove it.
                guard !key.isEmpty else { return }
                Task {
                    await app.perform { try await app.client.call("credentials/set", ["ref": "DEEPSEEK_API_KEY", "value": .string(key)]) }
                    await load()
                }
            }
            .alertActionDisabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        } message: {
            if Edition.isMainland {
                Text("只保存在本机引擎里，任何读取接口都不会返回它。") + Text(verbatim: "\n\n") + Text(OwnServiceFooter.line)
            } else {
                Text("只保存在本机引擎里，任何读取接口都不会返回它。")
            }
        }
    }

    private func load() async {
        if let value = try? await app.client.call("credentials/describe", ["refs": ["DEEPSEEK_API_KEY"]]) {
            keySet = value.array.first?["configured"].bool ?? value["DEEPSEEK_API_KEY"]["configured"].bool ?? false
        }
        // DeepSeek is one of the voices voice messages are read in.
        VoiceMessageSync.shared.sync()
    }
}

struct AccountPage: View {
    @EnvironmentObject private var app: AppModel
    @State private var signingIn = false
    @State private var autoStart = false
    @State private var signOutCheck: SignOutCheck?
    @State private var checkingTasks = false
    @State private var signOutFailed = false

    enum SignOutCheck: Identifiable { case idle, running, unknown; var id: Self { self } }

    private var account: AccountModel { app.account }

    var body: some View { statsBody.statsPage("deepseek-account") }

    @ViewBuilder private var statsBody: some View {
        List {
            if !account.signedIn && !account.attemptActive {
                signedOut
            } else {
                identity
                if account.signedIn { balances }
            }
            if account.signedIn {
                Section {
                    Button("退出登录", role: .destructive) { Task { await checkSignOut() } }
                        .disabled(checkingTasks)
                } footer: {
                    if signOutFailed { Text("操作未完成，请重试。").foregroundStyle(Palette.removed) }
                }
                .groupedRow()
            }
        }
        .groupedList()
        .navigationTitle("账号与余额")
        .navigationBarTitleDisplayMode(.inline)
        .task { await account.refresh() }
        .refreshable { await account.refresh() }
        .sheet(isPresented: $signingIn) {
            SignInSheet(autoStart: autoStart).dshAppEnvironment(app)
        }
        .alert("退出登录", isPresented: Binding(get: { signOutCheck != nil }, set: { if !$0 { signOutCheck = nil } }), presenting: signOutCheck) { _ in
            Button("取消", role: .cancel) {}
            Button("退出登录", role: .destructive) { Task { await signOut() } }
        } message: { check in
            switch check {
            case .idle: Text("退出登录不会丢失任何数据，你仍可以登录此账号。")
            case .running: Text("当前有进程正在执行中，轻点“退出登录”，将会打断进程，是否即刻退出登录？")
            case .unknown: Text("暂时无法确认任务状态。退出登录可能会中断使用此账号的任务，是否继续？")
            }
        }
    }

    private var signedOut: some View {
        Section {
            VStack(spacing: 16) {
                VStack(spacing: 4) {
                    Text("当前未登录 DeepSeek Harness 账号").font(.subheadline).foregroundStyle(Palette.ink)
                    Text(account.streamFailed ? "操作未完成，请重试。" : "登录 DeepSeek Harness 账号获取专属 API Key")
                        .font(.footnote).foregroundStyle(Palette.secondary)
                }
                .multilineTextAlignment(.center)
                Button("登录") { autoStart = true; signingIn = true }
                    .buttonStyle(.capsule(height: 44, fill: false))
                    .disabled(account.view == nil)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
        } footer: {
            SignInPrivacyNote().padding(.top, 8)
        }
        .groupedRow()
    }

    private var identity: some View {
        Section {
            HStack(spacing: 12) {
                AccountAvatar(url: account.signedIn ? account.profileValue?["avatarUrl"].string.flatMap(URL.init(string:)) : nil)
                VStack(alignment: .leading, spacing: 2) {
                    Text(account.signedIn ? (account.displayName ?? String(localized: "已登录 DeepSeek")) : String(localized: "尚未登录"))
                        .font(.callout.weight(.medium)).foregroundStyle(Palette.ink).lineLimit(1)
                    Text(statusLine).font(.footnote).foregroundStyle(Palette.secondary).lineLimit(1)
                }
                Spacer(minLength: 8)
                if account.signedIn, let url = account.accountInfoURL {
                    Button { open(url) } label: {
                        HStack(spacing: 2) {
                            Text("更多账号信息")
                            Image(systemName: "arrow.up.right").font(.caption2.weight(.semibold))
                        }
                        .font(.footnote)
                        .foregroundStyle(Palette.ink)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 4)
            if account.attemptActive {
                HStack(spacing: 10) {
                    Button("打开浏览器") { autoStart = false; signingIn = true }
                        .buttonStyle(.capsule(.outline, height: 44, fill: false))
                        .disabled(account.attempt?["authorizeUrl"].string == nil)
                    Button("取消") { Task { await account.cancelSignIn() } }
                        .buttonStyle(.capsule(.outline, height: 44, fill: false))
                        .disabled(account.phase == "committing")
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .groupedRow()
    }

    private var statusLine: String {
        if account.streamFailed || account.phase == "failed" { return String(localized: "操作未完成，请重试。") }
        if account.phase == "expired" { return String(localized: "登录已过期，请重试。") }
        if account.attemptActive {
            switch account.phase {
            case "initializing": return String(localized: "正在发起登录…")
            case "waiting-browser": return String(localized: "请在浏览器中继续")
            default: return String(localized: "正在完成登录…")
            }
        }
        if account.signedIn {
            if let contact = account.profileValue?["contact"].string { return contact }
            return account.profile == nil ? String(localized: "加载中…") : String(localized: "账号资料暂不可用")
        }
        return String(localized: "登录 DeepSeek 账号以开始使用")
    }

    private var balances: some View {
        Section {
            LabeledContent("充值余额") {
                if let wallets = account.wallets, !wallets.isEmpty {
                    amounts(wallets)
                } else if account.balance == nil {
                    Text("加载中…").foregroundStyle(Palette.secondary)
                } else {
                    platformLink
                }
            }
            if account.showsBonusRow {
                LabeledContent("赠金余额") {
                    if !account.bonusWallets.isEmpty {
                        amounts(account.bonusWallets)
                    } else if account.balance == nil {
                        Text("加载中…").foregroundStyle(Palette.secondary)
                    } else {
                        platformLink
                    }
                }
            }
            HStack(spacing: 10) {
                Text("更多").foregroundStyle(Palette.secondary)
                Spacer()
                Button("查询用量") { open(account.usageURL) }
                    .buttonStyle(.capsule(.outline, height: 44, fill: false))
                    .disabled(account.usageURL == nil)
                Button("充值") { open(account.topUpURL) }
                    .buttonStyle(.capsule(height: 44, fill: false))
                    .disabled(account.topUpURL == nil)
            }
        }
        .groupedRow()
    }

    private func amounts(_ wallets: [JSON]) -> some View {
        Text(wallets.map { formatBalance($0["balance"].string ?? "0", currency: $0["currency"].string) }.joined(separator: " + "))
            .font(.title3.weight(.medium).monospacedDigit())
            .foregroundStyle(Palette.ink)
    }

    /// A wallet read that failed still leads to Platform, where the balance can be checked.
    private var platformLink: some View {
        Button("前往开放平台查看") { open(account.usageURL) }
            .font(.subheadline)
            .foregroundStyle(Palette.secondary)
            .underline()
            .buttonStyle(.plain)
            .disabled(account.usageURL == nil)
    }

    /// Platform pages; coming back (from top-up most of all), balances may have moved.
    private func open(_ url: URL?) {
        guard let url else { return }
        InAppSafari.open(url) { Task { await account.refreshDetails() } }
    }

    private func checkSignOut() async {
        checkingTasks = true
        signOutFailed = false
        let running = await account.hasRunningTasks()
        checkingTasks = false
        signOutCheck = running == nil ? .unknown : running! ? .running : .idle
    }

    private func signOut() async {
        do {
            try await account.signOut()
        } catch {
            signOutFailed = true
            Haptics.error()
        }
    }
}

/// Platform's profile picture, or the person glyph when there is none or it fails to load.
struct AccountAvatar: View {
    let url: URL?
    var size: CGFloat = 36

    var body: some View {
        AsyncImage(url: url) { image in
            image.resizable().scaledToFill()
        } placeholder: {
            Image(systemName: "person.fill").font(.system(size: size * 0.45)).foregroundStyle(Palette.faint)
        }
        .frame(width: size, height: size)
        .background(Palette.control)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }
}

/// Shell notices from the account: the toast line and the notification card.
struct AccountNotices: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(spacing: 8) {
            if let toast = app.account.toast {
                Text(toast)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Palette.onInk)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(Palette.ink, in: Capsule())
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .task(id: toast) {
                        Haptics.warning()
                        // Cancelled by a newer toast: leave that one up.
                        do { try await Task.sleep(for: .seconds(3)) } catch { return }
                        withAnimation { app.account.toast = nil }
                    }
            }
            if let notice = app.account.notifications.first(where: { !$0.expired }) {
                NotificationCard(
                    notice: notice,
                    action: { action in
                        if let url = app.account.act(notice, action) { openURL(url) }
                    },
                    close: { withAnimation { app.account.dismiss(notice) } }
                )
                .onAppear { app.account.markShown(notice) }
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .padding(.top, 4)
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: app.account.toast)
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: app.account.notifications)
    }
}

private struct NotificationCard: View {
    let notice: AccountNotification
    let action: (AccountNotification.Action) -> Void
    let close: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "gift").font(.callout).foregroundStyle(Palette.ink)
            VStack(alignment: .leading, spacing: 6) {
                Text(notice.title).font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink)
                if !notice.body.isEmpty {
                    Text(notice.body).font(.footnote).foregroundStyle(Palette.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if !notice.actions.isEmpty {
                    HStack(spacing: 8) {
                        ForEach(notice.actions) { item in
                            Button(item.label) { action(item) }
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(item.style == "primary" ? Palette.onInk : Palette.ink)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(item.style == "primary" ? Palette.ink : Palette.grouped, in: Capsule())
                        }
                    }
                    .padding(.top, 2)
                }
            }
            Spacer(minLength: 0)
            Button(action: close) { Image(systemName: "xmark").font(.caption.weight(.semibold)).foregroundStyle(Palette.secondary) }
                .accessibilityLabel("关闭")
        }
        .padding(14)
        .frame(maxWidth: 420)
        .background(Palette.grouped, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.stroke))
        .shadow(color: .black.opacity(0.08), radius: 12, y: 4)
    }
}
