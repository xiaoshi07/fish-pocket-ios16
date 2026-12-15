import Foundation
import SwiftUI
import Combine

/// A Platform notification the user has not been shown yet (a credited bonus,
/// an announcement). 0.2.2-rc.3 replaced `account/getUnnotifiedBonuses` with
/// `account/getNotifications`, which carries the same card plus its buttons.
struct AccountNotification: Identifiable, Hashable {
    /// One button of the card. `target` is `app_route` (with `route`) or `dismiss`.
    struct Action: Identifiable, Hashable {
        let label: String
        let style: String
        let target: String
        let route: String?
        var id: String { "\(label)|\(target)|\(route ?? "")" }
    }

    let id: String
    let title: String
    let body: String
    let displayUntil: Date?
    let actions: [Action]

    var expired: Bool { displayUntil.map { $0 <= Date() } ?? false }
}

/// The DeepSeek account the way the official web client tracks it
/// (`dsh-client-ui-settings-account`): `account/watch` pushes the login state
/// and the browser attempt; profile, wallet balances and bonus notices are
/// read whenever a signed-in frame arrives and whenever settings open.
///
/// The engine holds the account grant. This client never sees the user's
/// Platform password or web cookies: sign-in happens on Platform's own page
/// in a browser this app cannot read.
@MainActor
final class AccountModel: ObservableObject  {
    /// The engine build this client speaks for; account methods require it in `client`.
    static let clientVersion = "0.2.2-rc.5"

    private let client: EngineClient
    private let mux: StreamMux

    /// The latest `AccountView`: `status`, `links`, `attempt`.
    @Published private(set) var view: JSON?
    @Published private(set) var streamFailed = false
    /// `nil` while loading; then `{status:"ready", value}` or `{status:"failed"}`.
    @Published private(set) var profile: JSON?
    @Published private(set) var balance: JSON?
    /// Unread Platform notifications, newest first; one card shows at a time.
    @Published private(set) var notifications: [AccountNotification] = []
    /// One-shot shell notice: a toast line.
    @Published var toast: String?

    private var watchTask: Task<Void, Never>?
    private var detailsGeneration = 0
    private var initializedAttempt: String?
    /// Cards already reported as displayed, so one is not reported twice.
    private var reported: Set<String> = []
    /// Cards the user closed: a read that still lists one does not bring it back.
    private var dismissed: Set<String> = []
    private var pollTask: Task<Void, Never>?
    /// Seconds between reads (`nextPollAfterSeconds`); the web starts from ten minutes.
    private var pollInterval: Double = 600

    init(client: EngineClient, mux: StreamMux) {
        self.client = client
        self.mux = mux
    }

    // MARK: State

    var signedIn: Bool { view?["status"].string == "credential-stored" }

    var attempt: JSON? {
        guard let attempt = view?["attempt"], !attempt.isNull else { return nil }
        return attempt
    }

    var phase: String? { attempt?["phase"].string }

    /// A browser sign-in is under way (the official `active`).
    var attemptActive: Bool { ["initializing", "waiting-browser", "exchanging", "committing"].contains(phase ?? "") }

    var usageURL: URL? { view?["links"]["usageUrl"].string.flatMap(URL.init(string:)) }
    var topUpURL: URL? { view?["links"]["topUpUrl"].string.flatMap(URL.init(string:)) }
    /// Platform's home page, the official "更多账号信息".
    var accountInfoURL: URL? { usageURL.flatMap { URL(string: "/", relativeTo: $0)?.absoluteURL } }

    var profileValue: JSON? { profile?["status"].string == "ready" ? profile?["value"] : nil }
    var displayName: String? { profileValue?["name"].string }

    /// Recharge wallets once read; nil while loading or after a failed read.
    var wallets: [JSON]? { balance?["status"].string == "ready" ? balance?["value"].array : nil }
    /// Bonus wallets with money in them.
    var bonusWallets: [JSON] {
        guard balance?["status"].string == "ready" else { return [] }
        return balance?["bonusWallets"].array.filter { (Decimal(string: $0["balance"].string ?? "") ?? 0) > 0 } ?? []
    }
    /// The bonus row hides only once a read shows every bonus wallet empty.
    var showsBonusRow: Bool { balance?["status"].string != "ready" || !bonusWallets.isEmpty }

    /// The sign-in authorize page in the app's colour scheme.
    func authorizeURL(_ scheme: ColorScheme) -> URL? {
        guard let raw = attempt?["authorizeUrl"].string, var components = URLComponents(string: raw) else { return nil }
        var items = components.queryItems ?? []
        items.removeAll { $0.name == "theme" }
        items.append(URLQueryItem(name: "theme", value: scheme == .dark ? "dark" : "light"))
        components.queryItems = items
        return components.url
    }

    /// The request identity every account method carries.
    private var clientInfo: JSON {
        [
            "version": .string(Self.clientVersion),
            "locale": .string(AppLanguage.code),
            "timezoneOffsetSeconds": .number(Double(TimeZone.current.secondsFromGMT())),
        ]
    }

    // MARK: Following

    func follow() {
        watchTask?.cancel()
        watchTask = Task {
            while !Task.isCancelled {
                do {
                    for try await frame in mux.open("account/watch", [:]) {
                        streamFailed = false
                        // 0.2.2-rc.3 sends `{type, state}` (type: snapshot | credentials-changed).
                        let state = frame["state"]
                        apply(state.object.isEmpty ? frame : state)
                    }
                } catch {
                    if Task.isCancelled { return }
                    streamFailed = true
                }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func apply(_ next: JSON) {
        let wasSignedIn = signedIn
        view = next
        guard signedIn else {
            detailsGeneration += 1
            profile = nil
            balance = nil
            notifications = []
            reported = []
            dismissed = []
            pollTask?.cancel()
            pollTask = nil
            return
        }
        if !wasSignedIn { pollNotifications() }
        // First frame of a finished sign-in: pick the account's default model, as the web client does.
        if phase == "succeeded", let id = attempt?["id"].string, initializedAttempt != id {
            initializedAttempt = id
            Task { _ = try? await client.call("session/initializeDefaultModel") }
        }
        Task { await refreshDetails() }
    }

    /// Profile and balances, each on its own; a newer read drops an older one's result.
    func refreshDetails() async {
        guard signedIn else { return }
        detailsGeneration += 1
        let generation = detailsGeneration
        let client = self.client, info = clientInfo
        async let profileRead = Self.read(client, "account/getProfile", info)
        async let balanceRead = Self.read(client, "account/getBalance", info)
        let (nextProfile, nextBalance) = await (profileRead, balanceRead)
        guard generation == detailsGeneration, signedIn else { return }
        profile = nextProfile
        balance = nextBalance
    }

    /// Opening settings re-reads everything shown there, the notification cards included.
    func refresh() async {
        guard signedIn else { return }
        async let details: Void = refreshDetails()
        async let notices: Void = loadNotifications()
        _ = await (details, notices)
    }

    nonisolated private static func read(_ client: EngineClient, _ method: String, _ info: JSON) async -> JSON {
        let value = try? await client.call(method, ["client": info])
        guard let value, !value.isNull else { return ["status": "failed"] }
        return value
    }

    // MARK: Platform notifications

    /// `account/getNotifications`: the unconsumed cards, their buttons, and when to ask again.
    /// The card the user has already been shown stays in front until it is closed or runs out,
    /// whatever a later read lists; the rest follow in the server's order.
    private func loadNotifications() async {
        guard let batch = try? await client.call("account/getNotifications", ["client": clientInfo]), !batch.isNull else { return }
        if let seconds = batch["nextPollAfterSeconds"].double, seconds > 0 { pollInterval = seconds }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plain = ISO8601DateFormatter()
        let offered: [AccountNotification] = batch["notifications"].array.compactMap { item in
            guard let id = item["id"].string, !dismissed.contains(id) else { return nil }
            let until = item["displayUntil"].string.flatMap { $0.isEmpty ? nil : (iso.date(from: $0) ?? plain.date(from: $0)) }
            let actions = item["actions"].array.compactMap { action -> AccountNotification.Action? in
                guard let label = action["label"].string, let target = action["target"]["type"].string else { return nil }
                return AccountNotification.Action(
                    label: label,
                    style: action["style"].string ?? "secondary",
                    target: target,
                    route: action["target"]["name"].string
                )
            }
            let notice = AccountNotification(
                id: id,
                title: item["title"].string ?? String(localized: "赠金已到账"),
                body: item["body"].string ?? "",
                displayUntil: until,
                actions: actions
            )
            return notice.expired ? nil : notice
        }
        let front = notifications.first.flatMap { shown in
            reported.contains(shown.id) && !shown.expired ? offered.first { $0.id == shown.id } ?? shown : nil
        }
        let next = front.map { front in [front] + offered.filter { $0.id != front.id } } ?? offered
        reported.formIntersection(next.map(\.id))
        if next != notifications { notifications = next }
    }

    /// Ask again while signed in: every ten minutes until the server names its own interval.
    private func pollNotifications() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.signedIn else { return }
                await self.loadNotifications()
                try? await Task.sleep(for: .seconds(self.pollInterval))
            }
        }
    }

    /// A card counts as shown once on screen. Like the other two events it is reported once
    /// and not again: the server decides what a report it never got means.
    func markShown(_ notice: AccountNotification) {
        guard reported.insert(notice.id).inserted else { return }
        report(notice.id, "displayed")
    }

    func dismiss(_ notice: AccountNotification) {
        dismissed.insert(notice.id)
        report(notice.id, "dismissed")
        notifications.removeAll { $0.id == notice.id }
    }

    /// A button on the card. One that closes it is a dismissal; any other is reported as a
    /// click and leaves the card, answering with the page to open (`app_route` is the account page).
    func act(_ notice: AccountNotification, _ action: AccountNotification.Action) -> URL? {
        if action.target == "dismiss" {
            dismiss(notice)
            return nil
        }
        report(notice.id, "cta_clicked")
        return action.route == "account" ? accountInfoURL ?? usageURL : nil
    }

    private func report(_ id: String, _ event: String) {
        let client = self.client, info = clientInfo
        Task {
            _ = try? await client.call("account/reportNotificationEvent", [
                "id": .string(id), "event": .string(event), "client": info,
            ])
        }
    }

    // MARK: Actions

    func startSignIn() async throws {
        let next = try await client.call("account/startSignIn", [
            "client": clientInfo,
            "callbackOrigin": .string(client.origin.absoluteString),
            "loginSource": "web",
        ])
        apply(next)
    }

    func cancelSignIn() async {
        guard let id = attempt?["id"].string, attemptActive, phase != "committing" else { return }
        if let next = try? await client.call("account/cancelSignIn", ["attemptId": .string(id)]) { apply(next) }
    }

    /// Whether tasks are running on the account: `nil` when it could not be checked.
    func hasRunningTasks() async -> Bool? {
        (try? await client.call("account/hasRunningAccountTasks"))?.bool
    }

    func signOut() async throws {
        let next = try await client.call("account/signOut", ["client": clientInfo])
        apply(next)
    }

    // MARK: Shell notices

    /// Host events from `$events` (`deepseek-account/*`).
    func handle(event: String) {
        switch event {
        case "deepseek-account/session-expired": toast = String(localized: "登录信息已失效，请重新登录")
        case "deepseek-account/model-sign-in-required": toast = String(localized: "当前模型暂不可用，请登录后再试")
        default: break
        }
    }
}

/// Platform Web's balance text: two decimals rounded down, grouped digits, and
/// sub-cent amounts shown as `<¥0.01` (`-¥0.01` when negative).
func formatBalance(_ amount: String, currency: String?) -> String {
    let symbol = currency == "USD" ? "$" : "¥"
    guard let value = Decimal(string: amount, locale: Locale(identifier: "en_US_POSIX")) else { return amount }
    if value == 0 { return "\(symbol)0.00" }
    if value < 0 {
        return value > Decimal(string: "-0.01")! ? "-\(symbol)0.01" : "-\(symbol)\(grouped(-value, .plain))"
    }
    if value < Decimal(string: "0.01")! { return "<\(symbol)0.01" }
    return "\(symbol)\(grouped(value, .down))"
}

private func grouped(_ value: Decimal, _ rounding: NSDecimalNumber.RoundingMode) -> String {
    var input = value, rounded = Decimal()
    NSDecimalRound(&rounded, &input, 2, rounding)
    let formatter = NumberFormatter()
    formatter.numberStyle = .decimal
    formatter.minimumFractionDigits = 2
    formatter.maximumFractionDigits = 2
    return formatter.string(from: rounded as NSDecimalNumber) ?? "\(rounded)"
}

/// What a `turn/end` failed with, as the official chat client words it.
struct TurnFailure {
    let code: String?
    let message: String
    /// The provider's own words, as the engine recorded them.
    let raw: String

    /// `reason` of a `turn/end`: a recorded error, a sign-out abort, or a turn closed by an engine restart.
    init?(reason: JSON) {
        var code: String?, raw: String
        switch reason["kind"].string {
        case "error":
            code = reason["error"]["code"].string
            raw = reason["error"]["message"].string ?? ""
        case "aborted" where reason["reason"]["kind"].string == "hook" && reason["reason"]["reason"].string == "deepseek-account/signed-out":
            code = "ACCOUNT_SIGNED_OUT"
            raw = ""
        case "interrupted":
            code = "INTERRUPTED"
            raw = ""
        default:
            return nil
        }
        // new-api and one-api refuse an exhausted balance with 401/403, which the engine reads as a
        // bad key. Their fixed codes and wording say otherwise; anything less certain stays as it is.
        if code == "AUTH", Self.relayQuotaMarkers.contains(where: raw.contains) { code = "QUOTA" }
        self.code = code
        self.raw = raw
        switch code {
        case "ACCOUNT_SIGNED_OUT": message = String(localized: "任务已因退出 DeepSeek 登录而停止。")
        case "INTERRUPTED": message = String(localized: "DSH 进程在本轮完成前退出（例如被强制结束、崩溃或关闭超时），重新启动后本轮已中止。未完成的工具调用结果未知。")
        case "ACCOUNT_SIGN_IN_REQUIRED": message = String(localized: "请先登录 DeepSeek，并确认请求地址支持账号认证。")
        // The Fish Pocket gateway names itself in its refusals; the engine wraps them ("402: {…}").
        case "QUOTA", "ACCOUNT_QUOTA":
            message = raw.contains("Fish Pocket") ? String(localized: "Fish Pocket 余额不足，请充值后继续。") : String(localized: "当前请求的额度已用尽")
        case "AUTH":
            message = raw.contains("Fish Pocket") ? String(localized: "Fish Pocket 登录已失效，请重新登录。") : String(localized: "API 密钥无效")
        // DeepSeek's safety review stopped the answer: "… content safety review: <DeepSeek's reason, if any>".
        case "CONTENT_REFUSED":
            let reason = raw.range(of: "safety review:").map { raw[$0.upperBound...].trimmingCharacters(in: .whitespaces) } ?? ""
            message = reason.isEmpty
                ? String(localized: "内容没有通过 DeepSeek 的安全审核，模型拒绝回答。")
                : String(localized: "内容没有通过 DeepSeek 的安全审核，模型拒绝回答：\(reason)")
        // ds-bot pauses a Bot whose tools keep failing or repeating, or that keeps moving to new parts.
        case "TURN_PAUSED_LOOP": message = String(localized: "工具调用一直失败或在重复，先停下了。")
        case "TURN_PAUSED_SWITCH_LIMIT": message = String(localized: "连着换了好几段对话还没停下，先暂停了。")
        default: message = raw.isEmpty ? String(localized: "本轮运行失败") : raw
        }
    }

    var isQuota: Bool { code == "QUOTA" || code == "ACCOUNT_QUOTA" }

    /// The Fish Pocket gateway wants a phone number on the account first: its 451 `phone_required`,
    /// which the engine records as a plain failure with the status and the gateway's words.
    var isPhoneRequired: Bool {
        raw.contains("Fish Pocket") && (raw.contains("phone_required") || raw.range(of: #"\b451\b"#, options: .regularExpression) != nil)
    }

    /// What the provider said: the `message` of the body the engine quotes ("401: {…}"), else the text as is.
    var providerMessage: String {
        if let start = raw.firstIndex(of: "{"),
           let body = try? JSONDecoder().decode(JSON.self, from: Data(raw[start...].utf8)),
           let said = body["message"].string ?? body["error"]["message"].string, !said.isEmpty {
            return said
        }
        return raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The balance errors of the two common open-source relays, word for word: new-api's and
    /// one-api's `insufficient_user_quota`, new-api's `pre_consume_token_quota_failed`, and
    /// one-api's token message.
    private static let relayQuotaMarkers = ["insufficient_user_quota", "pre_consume_token_quota_failed", "该令牌额度已用尽"]

    /// The turn never reached a model for want of a working credential.
    enum CredentialProblem: Hashable { case missing, invalid }

    var credentialProblem: CredentialProblem? {
        switch code {
        case "MISSING_CREDENTIAL", "ACCOUNT_SIGN_IN_REQUIRED": .missing
        case "AUTH", "INVALID_CREDENTIAL": .invalid
        default: nil
        }
    }
}
