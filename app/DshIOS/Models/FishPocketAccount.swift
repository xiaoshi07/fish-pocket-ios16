import AuthenticationServices
import CryptoKit
import Foundation
import Security
import StoreKit
import UIKit
import Combine

/// One credit pack on sale: the App Store product and the credits it grants.
struct FishPocketPack: Identifiable {
    let product: Product
    let credits: Int
    var id: String { product.id }
}

/// Invites, as `GET /v1/invites` reports them: this account's code, the friends it has brought in,
/// and whether it may still enter someone else's. The rules and amounts are the service's; the
/// app only shows what it returns.
struct FishPocketInvites: Equatable {
    enum Redeem: Equatable {
        /// May enter a code, until the deadline (nil: none).
        case open(deadline: Date?)
        /// Entered one; `bonusWaiting`: the service still has credits to give this account for it.
        case used(bonusWaiting: Bool)
        case closed
    }

    let code: String
    /// Friends who entered this code, then split into `unlocked` and `waiting` (the service's).
    let invited: Int
    let unlocked: Int
    let waiting: Int
    /// Credits this read just added to this account.
    let justRewarded: Int
    let limit: Int
    /// The amounts to show (`entryReward`, `inviterReward`, `purchaseBonus`) and how long they last.
    let entryReward: Int
    let inviterReward: Int
    let purchaseBonus: Int
    let rewardDays: Int
    let redeem: Redeem

    init?(_ json: JSON) {
        guard let code = json["code"].string, !code.isEmpty, let entryReward = json["entryReward"].int else { return nil }
        self.code = code
        invited = json["invited"].int ?? 0
        unlocked = json["unlocked"].int ?? 0
        waiting = json["waiting"].int ?? 0
        justRewarded = json["justRewarded"].int ?? 0
        limit = json["limit"].int ?? 0
        self.entryReward = entryReward
        inviterReward = json["inviterReward"].int ?? 0
        purchaseBonus = json["purchaseBonus"].int ?? 0
        rewardDays = json["rewardDays"].int ?? 0
        switch json["redeem"]["status"].string {
        case "open": redeem = .open(deadline: json["redeem"]["deadline"].double.map { Date(timeIntervalSince1970: $0 / 1000) })
        case "used": redeem = .used(bonusWaiting: json["redeem"]["bonus"].string == "waiting")
        default: redeem = .closed
        }
    }

    /// Credits still to come to this account for the code it entered.
    var bonusWaiting: Bool { redeem == .used(bonusWaiting: true) && purchaseBonus > 0 }

    /// A typed code as the service reads it: case, spaces and dashes don't matter.
    static func normalize(_ typed: String) -> String {
        typed.uppercased().filter { $0.isLetter || $0.isNumber }
    }
}

/// One monthly subscription tier on sale (Go, Plus): the App Store product and the credits it
/// grants each month. The tiers share one subscription group, so the App Store switches between them.
struct FishPocketPlan: Identifiable {
    let product: Product
    let offer: FishPocketPlanOffer
    var id: String { product.id }
    var monthlyAllowance: Int { offer.monthlyAllowance }
    /// The tier's name as the App Store sells it, or as its product code says.
    var name: String {
        product.displayName.isEmpty ? FishPocketPlanOffer.tierName(offer.productCode) : product.displayName
    }
}

/// The Fish Pocket account: sign-in (Apple or a phone code), the credit balance,
/// credit packs and subscriptions bought through In-App Purchase, and the runtime key the
/// engine's `fish-pocket` model route spends credits with.
///
/// The session (1 h) and refresh token (30 d) stay in the Keychain and only go
/// to the Fish Pocket API. The engine gets the runtime key alone, through the
/// credentials service, as it gets a DeepSeek API key.
@MainActor
final class FishPocketAccount: ObservableObject  {
    private enum Stored {
        static let session = "session"
        static let refresh = "refresh"
        static let runtimeKey = "runtime-key"
    }

    /// The app version this device's runtime key was issued to: a new version gets a new key once.
    private static let runtimeKeyVersionKey = "fishPocketRuntimeKeyVersion"
    /// The app version the binding page last came up by itself in.
    private static let phonePromptVersionKey = "fishPocketPhonePromptVersion"

    struct User: Equatable {
        let uid: String
        let provider: String
        let name: String?
        let email: String?
        let phoneMasked: String?

        init(_ json: JSON) {
            uid = json["uid"].string ?? ""
            provider = json["provider"].string ?? ""
            name = json["name"].string
            email = json["email"].string
            phoneMasked = json["phoneMasked"].string
        }

        /// What identifies the account on screen. A number bound to an Apple account
        /// has its own row, so it names only accounts that signed in with it.
        var label: String {
            if let name, !name.isEmpty { return name }
            if provider == "phone", let phoneMasked { return phoneMasked }
            if let email { return email }
            return provider == "apple" ? String(localized: "Apple 账号") : String(localized: "已登录")
        }
    }

    private let engine: EngineClient
    private let http: FishPocketHTTP?

    @Published private(set) var signedIn: Bool
    @Published private(set) var user: User?
    /// Spendable credits; nil until read.
    @Published private(set) var balance: Int?
    /// The part of the balance that expires soonest (invite rewards, a subscription month), when any does within a year.
    @Published private(set) var expiring: (credits: Int, date: Date)?
    /// Invites, once read; nil while the service has them off.
    @Published private(set) var invites: FishPocketInvites?
    /// The service has invites switched off (or has none): the entry is hidden and an open page says so.
    @Published private(set) var invitesOff = false
    /// The server credits this account's sandbox purchases.
    @Published private(set) var sandboxPurchases = false
    /// Whether the service takes invite codes, asked before signing in (`GET /v1/invites/status`).
    @Published private(set) var invitesOpen = false
    /// A friend's code typed while signing in, entered for the account once it is in.
    @Published var signInInviteCode = ""
    /// The box under the sign-in buttons agreeing to the user agreement and the privacy policy:
    /// unticked each time the account signs out, and the mainland edition signs in only once it is ticked.
    @Published var signInAgreed = false
    /// Signing in waits for the box above.
    var signInConsentMissing: Bool { Edition.isMainland && !signInAgreed }
    /// A code typed while signing in that did not go in: the invite page starts with it.
    @Published var inviteDraft: String?
    @Published private(set) var packs: [FishPocketPack] = []
    @Published private(set) var packsFailed = false
    /// Subscriptions on sale; none while the service sells none.
    @Published private(set) var plans: [FishPocketPlan] = []
    /// The account's subscription, current or lapsed; nil without one.
    @Published private(set) var subscription: FishPocketSubscription?
    /// What purchases carry so the App Store's notices about them name this account, even
    /// before the app has redeemed them (a renewal while the app is closed). Nil from an older service.
    @Published private(set) var appAccountToken: UUID?
    /// Restoring purchases.
    @Published private(set) var restoring = false
    /// The chat models this app is offered and what one credit buys of each, as the server states
    /// them with the packs; empty until read.
    @Published private(set) var chatRates: [FishPocketChatRate] = []
    /// A purchase in progress (a pack or a subscription).
    @Published private(set) var purchasing: String?
    /// The packs, about buying more: opened from a conversation's out-of-balance card.
    @Published var quotaPrompt = false
    /// The service wants a phone number on this account before it spends credits in this app
    /// (`phoneRequired` of `GET /v1/me` and the sign-in replies). Buying, signing out and deleting
    /// the account are never held up by it.
    @Published private(set) var phoneRequired = false
    /// The binding page over the app: a conversation's card, or once after an update.
    @Published var phonePrompt = false
    @Published var toast: String?
    /// The App Store's subscription page covers the app: a toast waits for it to close.
    @Published var toastHeld = false
    /// This device's runtime key changed (issued, replaced, or gone on signing out).
    var onRuntimeKeyChange: (() -> Void)?

    private var transactionTask: Task<Void, Never>?
    private var refreshing: Task<String?, Never>?
    /// Transactions being redeemed: `Transaction.updates` and `.unfinished` both deliver them at launch.
    private var redeeming: Set<UInt64> = []

    init(engine: EngineClient) {
        self.engine = engine
        http = FishPocketAPI.baseURL.map(FishPocketHTTP.init(base:))
        signedIn = FishPocketKeychain.read(Stored.refresh) != nil
    }

    var available: Bool { http != nil }

    /// This device's runtime key, while signed in: the engine spends credits with it, and so does
    /// the speech relay (`VolcCredential.fishPocket`).
    nonisolated static var storedRuntimeKey: String? { FishPocketKeychain.read(Stored.runtimeKey) }

    /// A call anyone may make, sent with the account when signed in (a plugin report): a session
    /// that can't be renewed any more goes out without one rather than failing the call.
    func sendAsUser(_ method: String, _ path: String, body: JSON? = nil) async throws -> JSON {
        guard let http else { throw FishPocketError(status: 0, code: "unavailable", message: "") }
        guard signedIn else { return try await http.send(method, path, body: body) }
        do {
            return try await authorized(method, path, body: body)
        } catch let error as FishPocketError
                    where error.status == 401 || error.code == "account_deleted" || error.code == FishPocketError.suspended {
            return try await http.send(method, path, body: body)
        }
    }

    /// A call only an account may make (a content report): sent with the account, never without.
    func sendSignedIn(_ method: String, _ path: String, body: JSON? = nil) async throws -> JSON {
        guard signedIn else {
            throw FishPocketError(status: 401, code: "signed_out", message: String(localized: "请先登录 Fish Pocket 账号。"))
        }
        return try await authorized(method, path, body: body)
    }

    // MARK: Start

    /// On each engine connection: make sure the engine holds this device's
    /// runtime key, read the balance and redeem purchases left unfinished.
    func start() async {
        guard available else { return }
        if transactionTask == nil {
            transactionTask = Task { [weak self] in
                for await update in Transaction.updates { await self?.handle(update) }
            }
        }
        guard signedIn else { return }
        await ensureRuntimeKey()
        // A key issued to an earlier version is replaced once: the service reads the version off the key.
        if UserDefaults.standard.string(forKey: Self.runtimeKeyVersionKey) != FishPocketAPI.clientVersion {
            try? await issueRuntimeKey()
        }
        await refresh()
        for await unfinished in Transaction.unfinished { await handle(unfinished) }
    }

    // MARK: Sign-in

    /// The nonce for one Sign in with Apple request: the raw value goes to the
    /// server, its SHA-256 to Apple, which signs it into the identity token.
    nonisolated static func appleNonce() -> (raw: String, hashed: String) {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let raw = base64url(Data(bytes))
        // The server compares the token's nonce claim with base64url(SHA-256(raw)), unpadded.
        let hashed = base64url(Data(SHA256.hash(data: Data(raw.utf8))))
        return (raw, hashed)
    }

    nonisolated private static func base64url(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    func signInWithApple(_ credential: ASAuthorizationAppleIDCredential, rawNonce: String) async throws {
        guard let http, let tokenData = credential.identityToken, let token = String(data: tokenData, encoding: .utf8) else {
            throw FishPocketError(status: 0, code: "invalid_credential", message: String(localized: "没有拿到 Apple 登录凭证，请重试。"))
        }
        var body: [String: JSON] = ["identityToken": .string(token), "rawNonce": .string(rawNonce)]
        // Apple hands out the name and email on the first sign-in only.
        if let name = credential.fullName.flatMap({ PersonNameComponentsFormatter().string(from: $0) }), !name.isEmpty {
            body["fullName"] = .string(name)
        }
        if let email = credential.email { body["email"] = .string(email) }
        try await Self.counted("account.signin.apple") {
            try await completeSignIn(http.send("POST", "v1/auth/apple", body: .object(body)))
        }
    }

    /// Ask for a code; returns when another may be requested.
    func sendPhoneCode(_ phone: String) async throws -> Date {
        guard let http else { throw FishPocketError(status: 0, code: "unavailable", message: "") }
        let proof = await DeviceProof.value(http: http, scope: .login, phone: phone)
        let reply = try await http.send(
            "POST", "v1/auth/phone/code",
            body: ["phone": .string(phone)],
            headers: proof.map { [DeviceProof.header: $0] } ?? [:]
        )
        return reply["resendAt"].double.map { Date(timeIntervalSince1970: $0 / 1000) } ?? Date().addingTimeInterval(60)
    }

    func signInWithPhone(_ phone: String, code: String) async throws {
        guard let http else { throw FishPocketError(status: 0, code: "unavailable", message: "") }
        try await Self.counted("account.signin.phone") {
            try await completeSignIn(http.send("POST", "v1/auth/phone", body: ["phone": .string(phone), "code": .string(code)]))
        }
    }

    /// Runs a step of signing in or buying and puts it in usage statistics: `name` once it went
    /// through, `name.failed` with the service's error code (never its message) when it did not.
    private static func counted(_ name: String, _ step: () async throws -> Void) async throws {
        do {
            try await step()
            Telemetry.record(name)
        } catch {
            let code = (error as? FishPocketError).map { $0.code.isEmpty ? "http-\($0.status)" : $0.code } ?? "error"
            Telemetry.record("\(name).failed", ["code": .string(String(code.prefix(40)))])
            throw error
        }
    }

    private func completeSignIn(_ reply: JSON) async throws {
        guard let session = reply["sessionToken"].string, let refreshToken = reply["refreshToken"].string else {
            throw FishPocketError(status: 0, code: "invalid_reply", message: String(localized: "登录失败，请重试。"))
        }
        FishPocketKeychain.write(Stored.session, session)
        FishPocketKeychain.write(Stored.refresh, refreshToken)
        do {
            try await issueRuntimeKey()
        } catch {
            // Without a runtime key the account is of no use here: do not half sign in.
            FishPocketKeychain.write(Stored.session, nil)
            FishPocketKeychain.write(Stored.refresh, nil)
            throw error
        }
        user = User(reply["user"])
        phoneRequired = reply["phoneRequired"].bool ?? false
        // The page signed in on asks for the number right away (FishPocketPage): not again on the next launch.
        if phoneRequired { UserDefaults.standard.set(FishPocketAPI.clientVersion, forKey: Self.phonePromptVersionKey) }
        signedIn = true
        await refresh()
        // A code typed while signing in goes in now, beside the sign-in: whatever comes of it, the
        // account stays signed in.
        let code = FishPocketInvites.normalize(signInInviteCode)
        signInInviteCode = ""
        if offersInviteAtSignIn, !code.isEmpty { Task { await redeemAtSignIn(code) } }
        // Purchases made before signing in are credited now.
        for await unfinished in Transaction.unfinished { await handle(unfinished) }
    }

    /// A fresh runtime key for this device. The engine gets it now if it is up; otherwise
    /// `ensureRuntimeKey` hands it over on the next connection.
    private func issueRuntimeKey() async throws {
        let reply = try await authorized("POST", "v1/runtime-keys", body: ["label": .string(UIDeviceName.current)])
        guard let key = reply["runtimeKey"].string else {
            throw FishPocketError(status: 0, code: "invalid_reply", message: String(localized: "登录失败，请重试。"))
        }
        let previous = FishPocketKeychain.read(Stored.runtimeKey)
        FishPocketKeychain.write(Stored.runtimeKey, key)
        UserDefaults.standard.set(FishPocketAPI.clientVersion, forKey: Self.runtimeKeyVersionKey)
        VolcSpeech.shared.reloadFishPocketKey()
        onRuntimeKeyChange?()
        _ = try? await engine.call("credentials/set", ["ref": .string(FishPocketAPI.runtimeKeyRef), "value": .string(key)])
        // A replaced key is revoked so keys do not pile up on the server (best effort).
        if let previous, previous != key {
            _ = try? await authorized("POST", "v1/runtime-keys/revoke", body: ["runtimeKey": .string(previous)])
        }
    }

    /// The gateway refused this device's runtime key (AUTH): issue a new one. A session that
    /// cannot be renewed signs the account out, which is then the user's cue to sign in again.
    func repairRuntimeKey() async {
        guard signedIn else { return }
        do {
            try await issueRuntimeKey()
            toast = String(localized: "已重新连接 Fish Pocket")
        } catch {
            if signedIn { toast = String(localized: "暂时无法连接 Fish Pocket，请稍后再试") }
        }
    }

    /// The engine's data can be reset without the Keychain: give it the key again, or a new one.
    private func ensureRuntimeKey() async {
        let described = try? await engine.call("credentials/describe", ["refs": [.string(FishPocketAPI.runtimeKeyRef)]])
        let configured = described?.array.first?["configured"].bool ?? described?[FishPocketAPI.runtimeKeyRef]["configured"].bool
        guard configured == false else { return }
        if let key = FishPocketKeychain.read(Stored.runtimeKey) {
            _ = try? await engine.call("credentials/set", ["ref": .string(FishPocketAPI.runtimeKeyRef), "value": .string(key)])
        } else {
            try? await issueRuntimeKey()
        }
    }

    // MARK: Account

    func refresh() async {
        guard signedIn, let reply = try? await authorized("GET", "v1/me") else { return }
        user = User(reply["user"])
        phoneRequired = reply["phoneRequired"].bool ?? false
        balance = reply["balance"]["total"].int
        expiring = Self.soonestExpiring(reply["balance"]["buckets"].array)
        sandboxPurchases = reply["sandboxPurchases"].bool ?? false
        subscription = FishPocketSubscription(reply["subscription"])
        appAccountToken = reply["appAccountToken"].string.flatMap(UUID.init(uuidString:))
    }

    // MARK: Phone number

    /// Whether this account shows its phone number with a way to bind or change it: the mainland
    /// edition, for accounts signed in some other way than with a number.
    var bindsPhone: Bool { Edition.isMainland && user.map { $0.provider != "phone" } ?? false }

    /// The binding page by itself, once per app version: after signing in it comes from the page
    /// signed in on, after an update from here.
    func takePhonePrompt() -> Bool {
        guard signedIn, phoneRequired,
              UserDefaults.standard.string(forKey: Self.phonePromptVersionKey) != FishPocketAPI.clientVersion else { return false }
        UserDefaults.standard.set(FishPocketAPI.clientVersion, forKey: Self.phonePromptVersionKey)
        return true
    }

    /// Ask for a code to bind `phone` (E.164) to this account; returns when another may be requested.
    func sendBindCode(_ phone: String) async throws -> Date {
        var proof: String?
        if let http { proof = await DeviceProof.value(http: http, scope: .bind, phone: phone) }
        let reply = try await authorized(
            "POST", "v1/me/phone/code",
            headers: proof.map { [DeviceProof.header: $0] } ?? [:]
        ) { ["phone": .string(phone)] }
        return reply["resendAt"].double.map { Date(timeIntervalSince1970: $0 / 1000) } ?? Date().addingTimeInterval(60)
    }

    /// Bind `phone` with the code sent to it, in place of the account's previous number.
    func bindPhone(_ phone: String, code: String) async throws {
        var reply: JSON = .null
        try await Self.counted("account.bind-phone") {
            reply = try await authorized("POST", "v1/me/phone", body: ["phone": .string(phone), "code": .string(code)])
        }
        if reply["user"]["uid"].string != nil { user = User(reply["user"]) }
        phoneRequired = reply["phoneRequired"].bool ?? false
        phonePrompt = false
        toast = String(localized: "已绑定手机号")
    }

    /// Packs last for decades; what runs out within a year is a reward or a subscription month.
    private static func soonestExpiring(_ buckets: [JSON]) -> (credits: Int, date: Date)? {
        let horizon = Date().addingTimeInterval(365 * 24 * 3600)
        let dated = buckets.compactMap { bucket -> (Int, Date)? in
            guard let credits = bucket["remaining"].int, credits > 0, let ms = bucket["expiresAt"].double else { return nil }
            let date = Date(timeIntervalSince1970: ms / 1000)
            return date < horizon ? (credits, date) : nil
        }
        guard let soonest = dated.map(\.1).min() else { return nil }
        // Rewards issued the same day expire within the same day: one line for them.
        let day = Calendar.current.startOfDay(for: soonest)
        let credits = dated.filter { Calendar.current.startOfDay(for: $0.1) == day }.reduce(0) { $0 + $1.0 }
        return (credits, soonest)
    }

    // MARK: Invites

    /// Read invites. Credits the read just added are announced (unless the caller says them) and
    /// the balance is read again; returns how many.
    @discardableResult
    func loadInvites(announce: Bool = true) async -> Int {
        guard signedIn else { return 0 }
        do {
            let read = FishPocketInvites(try await authorized("GET", "v1/invites"))
            invites = read
            invitesOff = false
            guard let earned = read?.justRewarded, earned > 0 else { return 0 }
            if announce { toast = String(localized: "邀请奖励已到账 \(earned.formatted()) 积分") }
            await refresh()
            return earned
        } catch let error as FishPocketError where error.code == "unavailable" || error.status == 404 {
            // Off on the service (or a service from before invites): no invite page.
            invites = nil
            invitesOff = true
        } catch {
            // A failed read keeps what was shown.
        }
        return 0
    }

    /// Where codes can be entered: the App Store version, and TestFlight for the accounts whose
    /// sandbox purchases are credited. Seeing and sharing one's own code works everywhere.
    var canEnterInviteCode: Bool { AppDistribution.channel == .appStore || sandboxPurchases }

    /// The optional code while signing in. With no account yet, only the App Store version offers it.
    var offersInviteAtSignIn: Bool { invitesOpen && AppDistribution.channel == .appStore }

    /// Enter a friend's code. Throws with a message to show.
    func redeemInvite(_ code: String) async throws {
        // StoreKit's signed record of this install goes with the code: the service reads from it
        // where the app came from.
        guard let install = try? await AppTransaction.shared else {
            throw FishPocketError(status: 0, code: "install_unknown", message: String(localized: "暂时无法领取，请稍后再试。"))
        }
        do {
            let reply = try await authorized("POST", "v1/invites/redeem", body: [
                "code": .string(code), "appTransaction": .string(install.jwsRepresentation),
            ])
            if let granted = reply["granted"].int { toast = String(localized: "已到账 \(granted) 积分") }
            Haptics.success()
        } catch let error as FishPocketError {
            await loadInvites()
            throw FishPocketError(status: error.status, code: error.code, message: Self.inviteMessage(error))
        }
        async let balance: Void = refresh()
        async let invites = loadInvites()
        _ = await (balance, invites)
    }

    /// The code typed while signing in. Whatever went wrong is said; the code waits on the invite
    /// page for another try.
    private func redeemAtSignIn(_ code: String) async {
        do {
            try await redeemInvite(code)
        } catch {
            toast = error.localizedDescription
            inviteDraft = code
        }
    }

    private static func inviteMessage(_ error: FishPocketError) -> String {
        switch error.code {
        case "app_store_only": String(localized: "请在 App Store 下载的 Fish Pocket 里填写邀请码。")
        case "invalid_code": String(localized: "邀请码不存在，请检查后再试。")
        case "own_code": String(localized: "不能填自己的邀请码。")
        case "mutual": String(localized: "对方已经填过你的邀请码，不能互相填写。")
        case "inviter_full": String(localized: "这个邀请码的邀请人数已满。")
        case "already_redeemed": String(localized: "你已经填过邀请码了。")
        case "not_eligible": String(localized: "只有新注册的账号能在期限内填写邀请码。")
        case "daily_full": String(localized: "今天的邀请名额已经发完了，明天再来吧。")
        case "unavailable": String(localized: "邀请活动暂未开放。")
        case "network": error.message
        // `grant_failed`, and anything else: entering it again may work.
        default: String(localized: "暂时无法领取，请稍后再试。")
        }
    }

    /// A purchase in a TestFlight build is a sandbox one. The service credits those only to
    /// the accounts it names (App Review's, which buys in the sandbox too), so packs and
    /// subscriptions are sold there to them alone. Signing in is open to everyone: credits
    /// bought in the App Store version are spent here as well.
    var canPurchase: Bool { AppDistribution.channel != .testFlight || sandboxPurchases }

    /// Sign out this device: the server revokes its session and runtime key, the engine forgets the key.
    func signOut() async {
        Telemetry.record("account.signout")
        if FishPocketKeychain.read(Stored.refresh) != nil {
            // Built per attempt: a renewal in between rotates the refresh token to revoke.
            _ = try? await authorized("POST", "v1/auth/logout") {
                var body: [String: JSON] = [:]
                if let refresh = FishPocketKeychain.read(Stored.refresh) { body["refreshToken"] = .string(refresh) }
                if let key = FishPocketKeychain.read(Stored.runtimeKey) { body["runtimeKey"] = .string(key) }
                return .object(body)
            }
        }
        await forget()
    }

    /// Delete the account; remaining credits are forfeited.
    func deleteAccount() async throws {
        try await Self.counted("account.delete") { _ = try await authorized("DELETE", "v1/me") }
        await forget()
    }

    private func forget() async {
        FishPocketKeychain.write(Stored.session, nil)
        FishPocketKeychain.write(Stored.refresh, nil)
        FishPocketKeychain.write(Stored.runtimeKey, nil)
        VolcSpeech.shared.reloadFishPocketKey()
        onRuntimeKeyChange?()
        signedIn = false
        // Ticked again for the next sign-in, not while the page signed in on is still closing.
        signInAgreed = false
        user = nil
        balance = nil
        expiring = nil
        invites = nil
        invitesOff = false
        inviteDraft = nil
        sandboxPurchases = false
        subscription = nil
        appAccountToken = nil
        quotaPrompt = false
        phoneRequired = false
        phonePrompt = false
        UserDefaults.standard.removeObject(forKey: Self.runtimeKeyVersionKey)
        _ = try? await engine.call("credentials/unset", ["ref": .string(FishPocketAPI.runtimeKeyRef)])
    }

    // MARK: Sessions

    /// A call with the session, renewed once through the refresh token when it has expired.
    @discardableResult
    private func authorized(_ method: String, _ path: String, body: JSON? = nil) async throws -> JSON {
        try await authorized(method, path) { body }
    }

    /// A read with the session (the records page).
    func read(_ path: String, query: [URLQueryItem] = []) async throws -> JSON {
        try await authorized("GET", path, query: query) { nil }
    }

    /// `body` is built for each attempt, after any renewal.
    @discardableResult
    private func authorized(
        _ method: String,
        _ path: String,
        query: [URLQueryItem] = [],
        headers: [String: String] = [:],
        body: () -> JSON?
    ) async throws -> JSON {
        guard let http else { throw FishPocketError(status: 0, code: "unavailable", message: "") }
        let session = FishPocketKeychain.read(Stored.session)
        do {
            return try await http.send(method, path, query: query, body: body(), bearer: session, headers: headers)
        } catch let error as FishPocketError where error.status == 401 {
            guard let renewed = await renewSession() else { throw error }
            return try await http.send(method, path, query: query, body: body(), bearer: renewed, headers: headers)
        } catch let error as FishPocketError where error.code == "account_deleted" {
            // Deleted on another device: nothing here can work any more.
            await signedOutRemotely()
            throw error
        } catch let error as FishPocketError where error.code == FishPocketError.suspended {
            await signedOutRemotely(saying: error.message)
            throw error
        }
    }

    /// One refresh at a time: concurrent callers share it (the refresh token rotates on use).
    private func renewSession() async -> String? {
        if let refreshing { return await refreshing.value }
        let task = Task<String?, Never> { [http] in
            guard let http, let refresh = FishPocketKeychain.read(Stored.refresh) else { return nil }
            do {
                let reply = try await http.send("POST", "v1/auth/refresh", body: ["refreshToken": .string(refresh)])
                guard let session = reply["sessionToken"].string, let next = reply["refreshToken"].string,
                      // Signed out (or in again) meanwhile: these tokens belong to nobody now.
                      FishPocketKeychain.read(Stored.refresh) == refresh else { return nil }
                FishPocketKeychain.write(Stored.session, session)
                FishPocketKeychain.write(Stored.refresh, next)
                return session
            } catch let error as FishPocketError where [401, 403].contains(error.status) {
                await self.signedOutRemotely(saying: error.code == FishPocketError.suspended ? error.message : nil)
                return nil
            } catch {
                return nil
            }
        }
        refreshing = task
        let session = await task.value
        refreshing = nil
        return session
    }

    /// The refresh token stopped working (expired, revoked, account deleted elsewhere), or the
    /// account was suspended (`saying` why).
    private func signedOutRemotely(saying message: String? = nil) async {
        await forget()
        toast = message ?? String(localized: "Fish Pocket 登录已失效，请重新登录")
    }

    // MARK: Sign-in options

    /// Whether phone sign-in is offered beside Sign in with Apple. The service decides, so it can
    /// be closed and opened again without an update; until it says so (or when it cannot be
    /// reached) there is none. Closed, it still lets App Review's demo number through.
    @Published private(set) var phoneSignIn = false

    func loadSignInOptions() async {
        guard let http else { return }
        if let reply = try? await http.send("GET", "v1/auth/options") { phoneSignIn = reply["phone"].bool ?? false }
        // Whether signing in offers an optional invite code; unknown, it doesn't.
        invitesOpen = (try? await http.send("GET", "v1/invites/status"))?["open"].bool ?? false
    }

    // MARK: App options

    /// Whether the 探索 tab shows 实物小店, the link to the goods sold on Chinese shopping platforms.
    /// The service decides (`GET /v1/app/options`), so the row comes and goes without an update;
    /// remembered so it is there from the first frame. Builds without the service never show it.
    @Published private(set) var shopEntry = UserDefaults.standard.bool(forKey: FishPocketAccount.shopEntryKey)
    private static let shopEntryKey = "fishPocketShopEntry"

    /// Whether 操控手机 (iCTRL) has its row on the 探索 tab and in the iPhone's drawer. The
    /// service decides (`phoneControl` in `GET /v1/app/options`); shown unless it says no, so builds
    /// without the service, older services and the first launch before the answer keep the row.
    @Published private(set) var phoneControlEntry = UserDefaults.standard.object(forKey: FishPocketAccount.phoneControlEntryKey) as? Bool ?? true
    private static let phoneControlEntryKey = "fishPocketPhoneControlEntry"

    /// The filing details 关于 shows, and the address complaints go to: the service sends them to the
    /// mainland edition only (by the bundle each call names), so a number is added or changed without an
    /// update. Remembered, so 关于 has them offline; nil until the service has sent them.
    @Published private(set) var filings = FishPocketAccount.remembered(AppFilings.self, FishPocketAccount.filingsKey)
    @Published private(set) var complaints = FishPocketAccount.remembered(AppComplaints.self, FishPocketAccount.complaintsKey)
    private static let filingsKey = "fishPocketFilings"
    private static let complaintsKey = "fishPocketComplaints"

    /// The service's notice, while it sends one; shown once (`takeNotice`). The mainland edition only.
    @Published private(set) var notice: AppNotice?
    /// The notices already shown, newest last, so each comes up once however often it is sent.
    private static let noticesSeenKey = "fishPocketNoticesSeen"

    /// The notice to put up now, marked as shown the moment it is taken: closed, swiped away or the
    /// app killed, it does not come back.
    func takeNotice() -> AppNotice? {
        guard Edition.isMainland, let notice else { return nil }
        var seen = UserDefaults.standard.stringArray(forKey: Self.noticesSeenKey) ?? []
        guard !seen.contains(notice.id) else { return nil }
        seen.append(notice.id)
        UserDefaults.standard.set(Array(seen.suffix(50)), forKey: Self.noticesSeenKey)
        return notice
    }

    func loadAppOptions() async {
        let reply: JSON
        if let http {
            guard let answer = try? await http.send("GET", "v1/app/options") else { return }
            reply = answer
        } else {
            reply = .null
        }
        let shop = reply["shop"].bool ?? false
        if shop != shopEntry {
            shopEntry = shop
            UserDefaults.standard.set(shop, forKey: Self.shopEntryKey)
        }
        let phoneControl = reply["phoneControl"].bool ?? true
        if phoneControl != phoneControlEntry {
            phoneControlEntry = phoneControl
            UserDefaults.standard.set(phoneControl, forKey: Self.phoneControlEntryKey)
        }
        let filings = AppFilings(reply["filings"])
        if filings != self.filings {
            self.filings = filings
            Self.remember(filings, Self.filingsKey)
        }
        let complaints = reply["complaints"]["email"].string.flatMap { $0.isEmpty ? nil : AppComplaints(email: $0) }
        if complaints != self.complaints {
            self.complaints = complaints
            Self.remember(complaints, Self.complaintsKey)
        }
        let notice = AppNotice(reply["notice"])
        if notice != self.notice { self.notice = notice }
    }

    private static func remembered<T: Decodable>(_ type: T.Type, _ key: String) -> T? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }

    private static func remember<T: Encodable>(_ value: T?, _ key: String) {
        if let value, let data = try? JSONEncoder().encode(value) {
            UserDefaults.standard.set(data, forKey: key)
        } else {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    // MARK: Credit packs

    /// When `chatRates` was last read.
    private var ratesRead: Date?

    /// The chat models' rates alone, for the model list: read once the list opens, again after a
    /// few minutes, without the App Store's products. Kept as they were when the read fails.
    func loadRates() async {
        guard let http, signedIn else { return }
        if let ratesRead, Date().timeIntervalSince(ratesRead) < 300, !chatRates.isEmpty { return }
        guard let reply = try? await http.send("GET", "v1/products") else { return }
        let rates = FishPocketChatRate.all(in: reply)
        if !rates.isEmpty { chatRates = rates; ratesRead = Date() }
    }

    func loadPacks() async {
        guard let http else { return }
        do {
            // App Store product ids belong to one app: the service answers with the ids this app sells
            // them under (Fish Pocket Global's are its own), by the bundle every call names (FishPocketAPI.clientBundle).
            let reply = try await http.send("GET", "v1/products")
            let rates = FishPocketChatRate.all(in: reply)
            if !rates.isEmpty { chatRates = rates; ratesRead = Date() }
            let offers = reply["products"].array.compactMap { item -> (String, Int)? in
                guard let id = item["appleProductId"].string, let credits = item["credits"].int else { return nil }
                return (id, credits)
            }
            let planOffers = FishPocketPlanOffer.all(in: reply)
            let products = try await Product.products(for: offers.map(\.0) + planOffers.map(\.appleProductId))
            packs = offers.compactMap { id, credits in
                products.first { $0.id == id }.map { FishPocketPack(product: $0, credits: credits) }
            }
            .sorted { $0.credits < $1.credits }
            // Cheapest first; only those the App Store sells as subscriptions.
            plans = planOffers.compactMap { offer in
                products.first { $0.id == offer.appleProductId && $0.type == .autoRenewable }
                    .map { FishPocketPlan(product: $0, offer: offer) }
            }
            .sorted { $0.product.price < $1.product.price }
            packsFailed = packs.isEmpty
        } catch {
            packsFailed = true
        }
    }

    /// Buy a pack. Credits land once the server has verified the transaction;
    /// only then is the transaction finished, so a failure retries at next launch.
    func purchase(_ pack: FishPocketPack) async {
        await purchase(pack.product)
    }

    /// Subscribe. The first period's credits land as a pack's do; each renewal comes through
    /// `Transaction.updates` (and the App Store tells the service directly too).
    func subscribe(_ plan: FishPocketPlan) async {
        guard subscription?.current != true else { return }
        await purchase(plan.product)
    }

    private func purchase(_ product: Product) async {
        guard signedIn, canPurchase, purchasing == nil else { return }
        guard !Wellbeing.shared.minorOn else {
            toast = String(localized: "未成年人模式下不能购买")
            return
        }
        purchasing = product.id
        defer { purchasing = nil }
        // The steps of buying, by the product's App Store id (`credits_…`, `go_monthly`): which was
        // picked, and whether it went through, was left or failed.
        let item: [String: JSON] = ["product": .string(product.id)]
        Telemetry.record("buy.start", item)
        // The token ties the purchase to this account on the App Store's side as well.
        var options: Set<Product.PurchaseOption> = []
        if let appAccountToken { options.insert(.appAccountToken(appAccountToken)) }
        do {
            switch try await product.purchase(options: options) {
            case .success(let verification):
                Telemetry.record("buy.paid", item)
                await handle(verification)
            case .pending:
                Telemetry.record("buy.pending", item)
                toast = String(localized: "购买待确认，确认后额度会自动到账")
            case .userCancelled:
                Telemetry.record("buy.cancel", item)
            @unknown default:
                break
            }
        } catch {
            Telemetry.record("buy.failed", item)
            toast = String(localized: "购买未完成，请重试")
        }
    }

    /// Restore purchases: sync with the App Store, then hand the server every subscription this
    /// Apple ID holds (it credits each period once, so one already redeemed changes nothing).
    /// Packs are consumed, so there is nothing of theirs to restore.
    func restorePurchases() async {
        guard signedIn, !restoring else { return }
        Telemetry.record("buy.restore")
        restoring = true
        defer { restoring = false }
        do {
            try await AppStore.sync()
        } catch StoreKitError.userCancelled {
            return
        } catch {
            toast = String(localized: "无法连接 App Store，请稍后再试")
            return
        }
        var found = false
        for await entitlement in Transaction.currentEntitlements {
            guard case .verified(let transaction) = entitlement, transaction.productType == .autoRenewable else { continue }
            found = true
            await handle(entitlement, quiet: true)
        }
        await refresh()
        toast = found ? String(localized: "已恢复购买") : String(localized: "这个 Apple 账号没有可恢复的订阅")
    }

    /// Redeem one transaction with the server, then finish it. Unverified transactions and
    /// products other than packs and subscriptions are left alone; signed out, it waits.
    /// `quiet` leaves the toast to the caller (restoring several at once).
    private func handle(_ verification: VerificationResult<Transaction>, quiet: Bool = false) async {
        guard case .verified(let transaction) = verification,
              [.consumable, .autoRenewable].contains(transaction.productType), signedIn,
              !redeeming.contains(transaction.id) else { return }
        redeeming.insert(transaction.id)
        defer { redeeming.remove(transaction.id) }
        let subscribing = transaction.productType == .autoRenewable
        do {
            let reply = try await authorized("POST", "v1/purchases/apple", body: ["signedTransaction": .string(verification.jwsRepresentation)])
            await transaction.finish()
            if !quiet { Telemetry.record("buy.credited", ["product": .string(transaction.productID)]) }
            if let total = reply["balance"].int { balance = total }
            if let granted = reply["granted"].int, granted > 0, reply["alreadyProcessed"].bool != true, !quiet {
                toast = String(localized: "已到账 \(granted) 积分")
                quotaPrompt = false
                // Invite credits this account was waiting for may come with it: read them now,
                // not the next time the page opens.
                if invites?.bonusWaiting == true {
                    let earned = await loadInvites(announce: false)
                    if earned > 0 { toast = String(localized: "已到账 \(granted) 积分，邀请奖励 \(earned.formatted()) 积分也已到账") }
                }
            }
            // The page shows the plan and when it renews.
            if subscribing, !quiet { await refresh() }
        } catch let error as FishPocketError where subscribing && error.status == 409 {
            // A subscription another Fish Pocket account already holds (409,
            // `subscription_owned_by_other_account`: the same Apple ID signed in to two accounts). Its renewals keep coming to this device; left unfinished, each
            // launch would bring it back. The service follows the subscription through the App
            // Store's notices, so finishing it here loses nothing.
            await transaction.finish()
            if !quiet { toast = String(localized: "这个订阅属于另一个 Fish Pocket 账号") }
        } catch let error as FishPocketError where error.status == 400 && transaction.environment != .production {
            // A sandbox purchase (a development or TestFlight build) the server turned down: the
            // production service credits only real ones (and App Review's demo account). Nothing
            // was paid and it never goes through, so it is finished quietly: left unfinished,
            // StoreKit handed it back at every launch, and every launch said it would retry.
            await transaction.finish()
        } catch {
            // Left unfinished: StoreKit hands it back at the next launch or sign-in, and the
            // server's redemption is idempotent. Every consumable and subscription here is
            // Fish Pocket's, so even "unknown product" (a catalog not yet seeded) must not drop a
            // paid purchase.
            if !quiet {
                Telemetry.record("buy.credit-failed", ["product": .string(transaction.productID)])
                toast = String(localized: "额度暂未到账，稍后会自动重试")
            }
        }
    }

    /// Whether a conversation that ran out of balance may offer Fish Pocket credits: only in the
    /// App Store build, where they can be bought (TestFlight cannot use in-app purchase).
    var offeredOnQuota: Bool { available && AppDistribution.channel == .appStore }
}

/// The device name shown next to its runtime key on the server (e.g. "iPhone").
enum UIDeviceName {
    @MainActor static var current: String { UIDevice.current.model }
}

/// The filing details the service gives the mainland edition (`GET /v1/app/options`), in the order 关于
/// lists them, and one sentence for the Fish Pocket page. The service writes them in Chinese, as filed.
struct AppFilings: Codable, Equatable {
    struct Item: Codable, Equatable, Hashable {
        let title: String
        let value: String
        /// Where the number can be looked up, when there is such a page.
        let url: URL?
    }

    let items: [Item]
    /// Which filed model the service uses, in a sentence.
    let summary: String?

    init?(_ json: JSON) {
        let items = json["items"].array.compactMap { item -> Item? in
            guard let title = item["title"].string, let value = item["value"].string, !value.isEmpty else { return nil }
            return Item(title: title, value: value, url: item["url"].string.flatMap(URL.init(string:)))
        }
        guard !items.isEmpty else { return nil }
        self.items = items
        summary = json["summary"].string.flatMap { $0.isEmpty ? nil : $0 }
    }
}

/// Where complaints and reports can be sent besides the app's own 举报.
struct AppComplaints: Codable, Equatable {
    let email: String
}

/// A notice the service puts before everyone once (`notice` in `GET /v1/app/options`): an id the
/// app remembers having shown, a title, the text and, if there is more to read, a link.
struct AppNotice: Equatable, Identifiable {
    let id: String
    let title: String
    let body: String
    let url: URL?

    init(id: String, title: String, body: String, url: URL?) {
        self.id = id
        self.title = title
        self.body = body
        self.url = url
    }

    /// Nothing without an id and something to say; a link that is not http(s) is left out.
    init?(_ json: JSON) {
        guard let id = json["id"].string?.trimmingCharacters(in: .whitespaces), !id.isEmpty else { return nil }
        let title = json["title"].string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let body = json["body"].string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !title.isEmpty || !body.isEmpty else { return nil }
        self.init(id: id, title: title, body: body,
                  url: json["url"].string.flatMap(URL.init(string:)).flatMap { ["http", "https"].contains($0.scheme?.lowercased()) ? $0 : nil })
    }
}
