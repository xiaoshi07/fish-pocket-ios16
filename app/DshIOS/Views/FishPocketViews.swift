import AuthenticationServices
import SwiftUI

/// 「我已阅读并同意《用户服务协议》《隐私政策》」 by the sign-in buttons of the mainland edition:
/// unticked to start with, and signing in waits for it (`FishPocketAccount.signInConsentMissing`).
struct SignInConsent: View {
    @EnvironmentObject private var app: AppModel
    /// Bumped by a sign-in tried without the box ticked: the row gives a shake.
    var nudge = 0

    var body: some View {
        let account = app.fishPocket
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Button {
                account.signInAgreed.toggle()
                Haptics.select()
            } label: {
                Image(systemName: account.signInAgreed ? "checkmark.circle.fill" : "circle")
                    .font(.body)
                    .foregroundStyle(account.signInAgreed ? Palette.ink : Palette.secondary)
                    .frame(minWidth: 30, minHeight: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("同意《用户服务协议》和《隐私政策》"))
            .accessibilityAddTraits(account.signInAgreed ? .isSelected : [])
            Text(Self.line)
                .font(.footnote)
                .foregroundStyle(Palette.secondary)
                .tint(Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .modifier(Shake(times: CGFloat(nudge)))
        .animation(.default, value: nudge)
    }

    /// The line with both titles linked; the translations keep the two markdown links.
    static var line: AttributedString {
        let template = String(localized: "我已阅读并同意[《用户服务协议》](agreement)和[《隐私政策》](privacy)")
        var line = (try? AttributedString(markdown: template)) ?? AttributedString(template)
        for run in line.runs {
            guard let link = run.link else { continue }
            line[run.range].link = link.absoluteString == "agreement" ? AppLinks.userAgreement : AppLinks.privacyPolicy
            line[run.range].foregroundColor = Palette.ink
        }
        return line
    }

    /// What signing in without the box ticked says.
    static var missing: String { String(localized: "请先阅读并勾选同意《用户服务协议》和《隐私政策》。") }
}

/// 「允许发送使用统计」 by the sign-in buttons, in both editions: the same switch as 设置 → 使用统计
/// (`Telemetry`), so unticked unless the user turned it on. Optional: signing in never waits for it.
/// Only in builds that can send statistics.
struct StatsConsent: View {
    @State private var on = Telemetry.enabled

    var body: some View {
        if Telemetry.available {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Button {
                    on.toggle()
                    Telemetry.setEnabled(on)
                    Haptics.select()
                } label: {
                    Image(systemName: on ? "checkmark.circle.fill" : "circle")
                        .font(.body)
                        .foregroundStyle(on ? Palette.ink : Palette.secondary)
                        .frame(minWidth: 30, minHeight: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("允许发送使用统计"))
                .accessibilityAddTraits(on ? .isSelected : [])
                Text("允许发送使用统计：只记录功能的使用和出错情况，用来改进 App 和排查问题，不包含聊天记录、文件和你写的任何内容。")
                    .font(.footnote)
                    .foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onAppear { on = Telemetry.enabled }
        }
    }
}

/// The mainland edition, where signing in or binding a number asks for what someone outside
/// mainland China may not have: a line linking Fish Pocket Global's App Store page. The same line
/// on the sign-in page and the binding page; nothing in the other edition.
struct GlobalEditionNote: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        if Edition.isMainland, let page = AppStoreApp.globalPage {
            let global = Text("国际版 Fish Pocket Global").underline().foregroundStyle(Palette.ink)
            Button { openURL(page) } label: {
                Text("非中国大陆用户，请访问\(global)。")
                    .foregroundStyle(Palette.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.footnote)
            .buttonStyle(.plain)
        }
    }
}

/// 探索 → 模型设置 → Fish Pocket 账号, and the sheet a conversation opens. Signed out it is only
/// the way in: what the account is in a line, and signing in at the bottom; nothing about credits,
/// what they cost or what they buy. Signed in (and right after signing in, in place), the balance,
/// the subscriptions and packs with one button that buys the chosen one, what credits are spent
/// on, and the account. One balance pays for chat, images and speech. A subscription the account
/// holds takes the place of the subscriptions on sale, with a way to manage it through the App Store.
struct FishPocketPage: View {
    /// Opened because a conversation ran out of credits: the page is then about buying more.
    var topUp = false
    @EnvironmentObject private var app: AppModel
    @Environment(\.systemLists) private var systemLists
    @State private var selected: String?
    @State private var phoneSheet = false
    @State private var bindSheet = false
    @State private var confirmingSignOut = false
    @State private var confirmingDelete = false
    @State private var failure: String?
    @State private var consentNudge = 0
    @State private var recordsOpen = false
    @State private var managingSubscription = false

    private var account: FishPocketAccount { app.fishPocket }

    /// What the button at the bottom buys.
    private enum Choice {
        case pack(FishPocketPack)
        case plan(FishPocketPlan)
    }

    /// The cheapest subscription on sale (Go) starts chosen; the first pack when none is on sale.
    private var chosen: Choice? {
        let id = selected ?? FishPocketPricing.initialChoice(
            plans: plansOnSale.map { ($0.id, $0.product.price) }, packs: account.packs.map(\.id))
        if let plan = plansOnSale.first(where: { $0.id == id }) { return .plan(plan) }
        return (account.packs.first { $0.id == id } ?? account.packs.first).map(Choice.pack)
    }

    private var chosenID: String? {
        switch chosen {
        case .pack(let pack): pack.id
        case .plan(let plan): plan.id
        case nil: nil
        }
    }

    /// Subscriptions are sold or held: the rules then say how their credits are spent and kept.
    private var subscriptionsInPlay: Bool { !account.plans.isEmpty || account.subscription?.current == true }

    /// Subscriptions to offer: none while the account holds one (the App Store's own page
    /// switches between them).
    private var plansOnSale: [FishPocketPlan] {
        account.subscription?.current == true ? [] : account.plans
    }

    var body: some View {
        // The sign-in page, the account, and the page opened when the credits ran out (`topUp`),
        // each a page of its own in usage statistics: a sign-in that brings the account in counts both.
        statsBody.statsPage(account.signedIn ? (topUp ? "fishpocket-topup" : "fishpocket") : "fishpocket-signin")
            .onChange(of: account.signedIn) { signedIn in
                if signedIn { Telemetry.view(topUp ? "fishpocket-topup" : "fishpocket") }
            }
    }

    @ViewBuilder private var statsBody: some View {
        ScrollView {
            VStack(spacing: 24) {
                if account.signedIn {
                    if account.phoneRequired { FishPocketPhoneNotice { bindSheet = true } }
                    VStack(spacing: 10) {
                        FishPocketBalance(balance: account.balance, expiring: account.expiring, depleted: topUp, sells: account.canPurchase)
                        if !topUp { recordsLink }
                    }
                    // Bought credits and looking for where to use them: everything at once.
                    if !topUp, !FishPocketEverywhere.applied(app) { FishPocketEverywhereCard() }
                    if let subscription = account.subscription, subscription.current {
                        subscriptionCard(subscription)
                    }
                    if account.canPurchase {
                        plans
                        packs
                    } else {
                        FishPocketNoPurchaseNote()
                    }
                    if !topUp, let invites = account.invites { FishPocketInviteRow(invites: invites, entersCode: account.canEnterInviteCode) }
                    // Opened to buy more: the switch comes after what is for sale, there for
                    // whoever has just bought and wants the credits used everywhere.
                    if topUp, !FishPocketEverywhere.applied(app) { FishPocketEverywhereCard() }
                    FishPocketUses(models: account.chatRates)
                    FishPocketRules(subscriptions: subscriptionsInPlay)
                    if !topUp { accountCard }
                    if account.canPurchase { subscriptionTerms }
                } else {
                    // Halfway down what the buttons leave of the page.
                    FishPocketIntro()
                        .frame(minHeight: UIScreen.main.bounds.height * 0.55)
                }
            }
            .frame(maxWidth: 520)
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity)
        }
        // Under 设置 the page continues the grey of the lists it was opened from.
        .background(systemLists ? Color(.systemGroupedBackground) : Palette.grouped)
        .actionTray(shown: !account.signedIn || (account.canPurchase && chosen != nil)) {
            if account.signedIn { buyBar } else { signInBar }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: account.signedIn)
        // Signed out, the page's own heading is the title.
        .navigationTitle(account.signedIn ? Text(topUp && account.canPurchase ? "购买积分" : "Fish Pocket 账号") : Text(verbatim: ""))
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(isPresented: $recordsOpen) { FishPocketRecordsPage() }
        .modifier(ManageSubscriptions(isPresented: $managingSubscription, group: account.plans.first?.product.subscription?.subscriptionGroupID))
        // Back from the App Store's page: the plan may have changed or been cancelled.
        .onChange(of: managingSubscription) { open in
            account.toastHeld = open
            if !open { Task { await account.refresh() } }
        }
        .onDisappear { account.toastHeld = false }
        .task { await account.refresh() }
        #if DEBUG
        .task { if UserDefaults.standard.string(forKey: "dshOpen") == "credits", account.signedIn, !topUp { recordsOpen = true } }
        #endif
        .task { if account.packs.isEmpty { await account.loadPacks() } }
        // Signed out, the ways to sign in; signed in (after signing in too), the invites.
        .task(id: account.signedIn) {
            if account.signedIn { await account.loadInvites() } else { await account.loadSignInOptions() }
        }
        .refreshable { await account.refresh() }
        .sheet(isPresented: $phoneSheet) { PhoneSignInSheet().dshAppEnvironment(app) }
        .onChange(of: account.signInAgreed) { agreed in
            if agreed, failure == SignInConsent.missing { failure = nil }
        }
        .sheet(isPresented: $bindSheet) { PhoneBindingSheet().dshAppEnvironment(app).sheetNotices() }
        // Signed in here just now, in an app that asks for a number: the binding page comes next.
        .onChange(of: account.signedIn) { signedIn in
            if signedIn, account.phoneRequired { bindSheet = true }
        }
        .alert("退出登录", isPresented: $confirmingSignOut) {
            Button("取消", role: .cancel) {}
            Button("退出登录", role: .destructive) { Task { await account.signOut() } }
        } message: {
            Text("退出后剩余积分仍保留在账号里，重新登录即可继续使用。")
        }
        .alert("注销账号", isPresented: $confirmingDelete) {
            Button("取消", role: .cancel) {}
            // An auto-renewing subscription belongs to the Apple Account, not to this one: deleting
            // the account does not stop it, so the mainland edition says so and offers the way to.
            if Edition.isMainland {
                Button("管理订阅") { managingSubscription = true }
            }
            Button("注销", role: .destructive) { Task { await deleteAccount() } }
        } message: {
            if Edition.isMainland {
                Text("注销后账号无法恢复，剩余积分将作废。订阅了自动续期的，请先在「管理订阅」里取消，否则注销后 App Store 仍会按期扣费。")
            } else {
                Text("注销后账号无法恢复，剩余积分将作废。")
            }
        }
    }

    /// 积分明细: usage by day and the credits that came in.
    private var recordsLink: some View {
        Button {
            Haptics.tap()
            recordsOpen = true
        } label: {
            HStack(spacing: 4) {
                Text("积分明细")
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(Palette.faint)
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(Palette.ink)
            .padding(.horizontal, 14)
            .frame(height: 34)
            .background(Palette.control, in: Capsule())
            .hitTarget()
        }
        .buttonStyle(.plain)
    }

    // MARK: Packs

    private var packs: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("积分包")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Palette.secondary)
                .padding(.horizontal, 4)
            if account.packs.isEmpty {
                Group {
                    if account.packsFailed {
                        Button("暂时无法获取积分包，轻点重试") { Task { await account.loadPacks() } }
                            .font(.subheadline)
                            .foregroundStyle(Palette.secondary)
                    } else {
                        ProgressView()
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 132)
                .cardSurface()
            } else {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible())], spacing: 12) {
                    ForEach(account.packs) { pack in
                        FishPocketPackTile(
                            pack: pack,
                            selected: chosenID == pack.id
                        ) {
                            Haptics.tap()
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { selected = pack.id }
                        }
                    }
                }
            }
        }
    }

    // MARK: Subscriptions

    /// The subscriptions on sale, above the packs. Nothing when the service sells none.
    @ViewBuilder
    private var plans: some View {
        if !plansOnSale.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("订阅")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Palette.secondary)
                    .padding(.horizontal, 4)
                VStack(spacing: 12) {
                    ForEach(plansOnSale) { plan in
                        FishPocketPlanTile(
                            plan: plan,
                            selected: chosenID == plan.id
                        ) {
                            Haptics.tap()
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { selected = plan.id }
                        }
                    }
                }
            }
        }
    }

    /// What App Review asks to be spelt out where subscriptions are sold: that they renew by
    /// themselves, how to cancel, and the privacy policy and terms. At the end of the page, in
    /// full, whenever subscriptions are on sale; the price and period are on each tier.
    @ViewBuilder
    private var subscriptionTerms: some View {
        if !plansOnSale.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                FishPocketSubscriptionTerms()
                legalLinks
                if Edition.isMainland { mainlandNotes }
            }
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// The account's subscription: which tier, how much it grants, when it renews or ends, and the
    /// App Store's page to change tier or cancel.
    private func subscriptionCard(_ subscription: FishPocketSubscription) -> some View {
        let plan = account.plans.first { $0.offer.productCode == subscription.productCode }
        let name = plan?.name ?? FishPocketPlanOffer.tierName(subscription.productCode)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("当前订阅")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Palette.secondary)
                    Text(verbatim: name)
                        .font(.headline)
                        .foregroundStyle(Palette.ink)
                    if let plan {
                        Text("每月 \(plan.monthlyAllowance.formatted()) 积分，当月有效")
                            .font(.footnote)
                            .foregroundStyle(Palette.secondary)
                    }
                    subscriptionState(subscription)
                        .font(.footnote)
                        .foregroundStyle(subscription.status == .grace ? Palette.removed : Palette.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    // A tier change waiting for the renewal (a downgrade); nothing when it will not renew.
                    if let next = subscription.nextProductCode, subscription.autoRenew != false {
                        let nextName = account.plans.first { $0.offer.productCode == next }?.name
                            ?? FishPocketPlanOffer.tierName(next)
                        Text("下次续费起改为 \(nextName)")
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(Palette.ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
                Button {
                    Haptics.tap()
                    managingSubscription = true
                } label: {
                    Text("管理订阅")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Palette.ink)
                        .padding(.horizontal, 14)
                        .frame(height: 34)
                        .background(Palette.control, in: Capsule())
                        .hitTarget()
                }
                .buttonStyle(.plain)
            }
            Divider()
            Text("在「管理订阅」里可以换档：升级立即生效，降级从下次续费开始。")
                .font(.caption)
                .foregroundStyle(Palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
    }

    private func subscriptionState(_ subscription: FishPocketSubscription) -> Text {
        guard let end = subscription.periodEnd else {
            return subscription.status == .grace ? Text("续费未成功，请在 App Store 更新付款方式。") : Text("订阅中")
        }
        let date = end.formatted(date: .long, time: .omitted)
        if subscription.status == .grace {
            return Text("续费未成功，请在 App Store 更新付款方式。额度可用到 \(date)。")
        }
        if subscription.autoRenew == false {
            return Text("已取消自动续费，\(date) 到期。")
        }
        return Text("下次续费：\(date)")
    }

    /// Restoring purchases (signed in only: they are credited to the account), the privacy
    /// policy and the terms of use.
    private var legalLinks: some View {
        HStack(spacing: 6) {
            if account.signedIn {
                Button {
                    Task { await account.restorePurchases() }
                } label: {
                    if account.restoring { ProgressView().controlSize(.mini) } else { Text("恢复购买") }
                }
                .disabled(account.restoring)
                Text(verbatim: "·").foregroundStyle(Palette.faint)
            }
            Link("隐私政策", destination: AppLinks.privacyPolicy)
            Text(verbatim: "·").foregroundStyle(Palette.faint)
            Link("用户协议（EULA）", destination: AppLinks.termsOfUse)
        }
        .font(.footnote.weight(.medium))
        .foregroundStyle(Palette.ink)
        .buttonStyle(.plain)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }

    /// The mainland edition's user agreement, and which filed model the service uses (sent by the service).
    private var mainlandNotes: some View {
        VStack(alignment: .leading, spacing: 6) {
            Link("用户服务协议", destination: AppLinks.userAgreement)
                .font(.footnote.weight(.medium))
                .foregroundStyle(Palette.ink)
                .buttonStyle(.plain)
            if let summary = account.filings?.summary {
                Text(verbatim: summary)
                    .font(.caption)
                    .foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: The action at the bottom

    @ViewBuilder
    private var buyBar: some View {
        if Wellbeing.shared.minorOn, chosen != nil {
            VStack(spacing: 8) {
                Button("未成年人模式下不能购买") {}
                    .buttonStyle(.capsule())
                    .disabled(true)
                    .opacity(0.35)
                Text("监护人可以在「设置 → 安全使用」里关闭未成年人模式。")
                    .font(.footnote)
                    .foregroundStyle(Palette.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.bottom, 2)
            }
        } else {
            purchaseBar
        }
    }

    @ViewBuilder
    private var purchaseBar: some View {
        switch chosen {
        case .pack(let pack):
            VStack(spacing: 8) {
                Button { Task { await account.purchase(pack) } } label: {
                    if account.purchasing != nil {
                        ProgressView().tint(Palette.onInk)
                    } else {
                        Text("购买 \(pack.credits) 积分 · \(pack.product.displayPrice)")
                    }
                }
                .buttonStyle(.capsule())
                .disabled(account.purchasing != nil)
                Text("一次性购买，不会自动续费。")
                    .font(.footnote)
                    .foregroundStyle(Palette.secondary)
                    .padding(.bottom, 2)
            }
        case .plan(let plan):
            VStack(spacing: 8) {
                Button { Task { await account.subscribe(plan) } } label: {
                    if account.purchasing != nil {
                        ProgressView().tint(Palette.onInk)
                    } else {
                        Text("订阅 \(plan.name) · \(FishPocketPlanTile.price(plan))")
                    }
                }
                .buttonStyle(.capsule())
                .disabled(account.purchasing != nil)
                Text("每月自动续费，可随时在 App Store 取消。")
                    .font(.footnote)
                    .foregroundStyle(Palette.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.bottom, 2)
            }
        case nil:
            EmptyView()
        }
    }

    private var signInBar: some View {
        VStack(spacing: 10) {
            if let failure {
                Text(failure).font(.footnote).foregroundStyle(Palette.removed).multilineTextAlignment(.center)
            }
            if Edition.isMainland { SignInConsent(nudge: consentNudge) }
            StatsConsent()
            AppleSignInButton { failure = $0 }
                // Unticked, a tap on it asks for the box instead of signing in.
                .overlay {
                    if account.signInConsentMissing {
                        Color.clear.contentShape(Capsule()).onTapGesture { askForConsent() }
                    }
                }
            if account.phoneSignIn {
                Button {
                    if account.signInConsentMissing { askForConsent() } else { phoneSheet = true }
                } label: {
                    Label("手机号登录", systemImage: "iphone")
                        .font(.system(size: 19, weight: .medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .padding(.horizontal, 16)
                        .foregroundStyle(Palette.ink)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(Capsule().strokeBorder(Palette.stroke))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
            if account.offersInviteAtSignIn { SignInInviteCode() }
            // The mainland edition links both in the box above, and the edition for everyone else.
            if Edition.isMainland { GlobalEditionNote().padding(.top, 2) } else { legalLinks.padding(.top, 2) }
        }
    }

    /// Signing in tried with the agreement box unticked.
    private func askForConsent() {
        failure = SignInConsent.missing
        consentNudge += 1
        Haptics.warning()
    }

    // MARK: Account

    private var accountCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Text("账号").foregroundStyle(Palette.ink)
                    Spacer(minLength: 0)
                    Text(account.user?.label ?? "").foregroundStyle(Palette.secondary).lineLimit(1)
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 50)
                if account.bindsPhone {
                    Divider().padding(.leading, 16)
                    phoneRow
                }
                Divider().padding(.leading, 16)
                accountAction("恢复购买", color: Palette.ink) { Task { await account.restorePurchases() } }
                Divider().padding(.leading, 16)
                accountAction("退出登录", color: Palette.ink) { confirmingSignOut = true }
                Divider().padding(.leading, 16)
                accountAction("注销账号", color: Palette.removed) { confirmingDelete = true }
            }
            .cardSurface()
            if let failure {
                Text(failure).font(.footnote).foregroundStyle(Palette.removed).padding(.horizontal, 4)
            }
        }
    }

    /// The number bound to the account, with the page to bind one or change it.
    private var phoneRow: some View {
        Button {
            Haptics.tap()
            bindSheet = true
        } label: {
            HStack(spacing: 12) {
                Text("手机号").foregroundStyle(Palette.ink)
                Spacer(minLength: 0)
                if let phone = account.user?.phoneMasked {
                    Text(verbatim: phone).foregroundStyle(Palette.secondary).lineLimit(1)
                } else {
                    Text("未绑定").foregroundStyle(Palette.removed)
                }
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(Palette.faint)
            }
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: 50)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func accountAction(_ title: LocalizedStringKey, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .foregroundStyle(color)
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func deleteAccount() async {
        failure = nil
        do {
            try await account.deleteAccount()
        } catch {
            failure = error.localizedDescription
            Haptics.error()
        }
    }
}

extension View {
    /// A surface on the grouped page: white, and in the dark a step up from the near-black page.
    func cardSurface(selected: Bool = false) -> some View { modifier(CardSurface(selected: selected)) }

    /// The page's one action, in a tray that floats over the end of its scroll: the system's
    /// glass from iOS 26, the page colour with an outline before. Nothing to do, no tray.
    @ViewBuilder
    func actionTray(shown: Bool, @ViewBuilder _ actions: () -> some View) -> some View {
        let shape = RoundedRectangle(cornerRadius: 34, style: .continuous)
        let tray = actions()
            .padding(12)
            .frame(maxWidth: 464)
        if !shown {
            self
        } else if #available(iOS 26.0, *) {
            safeAreaBar(edge: .bottom, spacing: 0) {
                tray.glassEffect(.regular, in: shape).padding(.horizontal, 12).padding(.bottom, 4)
            }
            .scrollEdgeEffectStyle(.soft, for: .bottom)
        } else {
            safeAreaInset(edge: .bottom, spacing: 0) {
                tray.background(Palette.background, in: shape)
                    .overlay(shape.strokeBorder(Palette.stroke))
                    .shadow(color: .black.opacity(0.1), radius: 16, y: 6)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 4)
            }
        }
    }
}

struct CardSurface: ViewModifier {
    var selected = false
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        content
            .background(colorScheme == .dark ? Palette.field : Palette.background, in: shape)
            .overlay { shape.strokeBorder(selected ? Palette.ink : Palette.stroke.opacity(0.6), lineWidth: selected ? 2 : 1) }
    }
}

/// 有邀请码？ under the ways to sign in: a friend's code, optional, entered for the account once
/// it is in. Folded until asked for, or while a code is already typed.
struct SignInInviteCode: View {
    @EnvironmentObject private var app: AppModel
    @State private var unfolded = false
    @FocusState private var focused: Bool

    var body: some View {
        let account = app.fishPocket
        if unfolded || !account.signInInviteCode.isEmpty {
            HStack(spacing: 8) {
                TextField("邀请码（选填）", text: dshBinding(account, \.signInInviteCode))
                    .font(.system(.body, design: .monospaced).weight(.semibold))
                    .keyboardType(.asciiCapable)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .focused($focused)
                    .onAppear { if unfolded { focused = true } }
                Button {
                    account.signInInviteCode = ""
                    unfolded = false
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Palette.faint)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除")
            }
            .padding(.leading, 18)
            .padding(.trailing, 12)
            .frame(minHeight: 44)
            .background(Capsule().strokeBorder(Palette.stroke))
        } else {
            Button("有邀请码？") { unfolded = true }
                .font(.footnote.weight(.medium))
                .foregroundStyle(Palette.secondary)
                .buttonStyle(.plain)
                .frame(minHeight: 28)
        }
    }
}

/// Sign in with Apple, finishing with the Fish Pocket server.
struct AppleSignInButton: View {
    /// A failure to show; nil clears it.
    let report: (String?) -> Void
    @EnvironmentObject private var app: AppModel
    @Environment(\.colorScheme) private var colorScheme
    @State private var nonce = FishPocketAccount.appleNonce()
    @State private var busy = false

    var body: some View {
        SignInWithAppleButton(.signIn) { request in
            nonce = FishPocketAccount.appleNonce()
            request.requestedScopes = [.fullName, .email]
            request.nonce = nonce.hashed
        } onCompletion: { result in
            switch result {
            case .success(let authorization):
                guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential else { return }
                let raw = nonce.raw
                Task {
                    busy = true
                    defer { busy = false }
                    do {
                        try await app.fishPocket.signInWithApple(credential, rawNonce: raw)
                        report(nil)
                        Haptics.success()
                    } catch {
                        report(error.localizedDescription)
                        Haptics.error()
                    }
                }
            case .failure(let error):
                if (error as? ASAuthorizationError)?.code != .canceled { report(String(localized: "Apple 登录未完成，请重试。")) }
            }
        }
        .signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black)
        // The style is read once: rebuild on an appearance change.
        .id(colorScheme)
        .frame(height: 50)
        .clipShape(Capsule())
        .disabled(busy)
        .overlay { if busy { ProgressView() } }
    }
}

/// Phone number and SMS code (mainland China numbers).
struct PhoneSignInSheet: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var phone = ""
    @State private var code = ""
    @State private var resendAt: Date?
    @State private var sending = false
    @State private var signingIn = false
    @State private var failure: String?
    /// The number the last code went to, said under the fields until it is edited.
    @State private var sentTo: String?
    @State private var inviteUnfolded = false
    @State private var consentNudge = 0
    @FocusState private var focus: Field?

    enum Field { case phone, code, invite }

    /// The optional invite code row: asked for, or a code already typed under the page.
    private var showsInvite: Bool {
        app.fishPocket.offersInviteAtSignIn && (inviteUnfolded || !app.fishPocket.signInInviteCode.isEmpty)
    }

    private var e164: String? { MainlandPhone.e164(phone) }

    private var canSignIn: Bool { e164 != nil && code.count >= 4 }

    var body: some View {
        let account = app.fishPocket
        NavigationStack {
            List {
                Section {
                    HStack {
                        Text(verbatim: "+86").foregroundStyle(Palette.secondary)
                        TextField("手机号", text: $phone)
                            .keyboardType(.phonePad)
                            .textContentType(.telephoneNumber)
                            .focused($focus, equals: .phone)
                    }
                    HStack {
                        TextField("验证码", text: $code)
                            .keyboardType(.numberPad)
                            .textContentType(.oneTimeCode)
                            .focused($focus, equals: .code)
                        SendCodeButton(resendAt: resendAt, sending: sending, ready: e164 != nil) { Task { await send() } }
                    }
                    // The line under it starts at the row's edge, not at the button's title.
                    .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
                    if showsInvite {
                        TextField("邀请码（选填）", text: dshBinding(account, \.signInInviteCode))
                            .keyboardType(.asciiCapable)
                            .textInputAutocapitalization(.characters)
                            .autocorrectionDisabled()
                            .focused($focus, equals: .invite)
                    }
                } footer: {
                    VStack(alignment: .leading, spacing: 8) {
                        if let failure {
                            Text(failure).foregroundStyle(Palette.removed)
                        } else if let sentTo {
                            CodeSentNote(phone: sentTo)
                        } else {
                            Text("目前只支持中国大陆手机号。")
                        }
                        if account.offersInviteAtSignIn, !showsInvite {
                            Button("有邀请码？") {
                                inviteUnfolded = true
                                Task { focus = .invite }
                            }
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(Palette.ink)
                            .buttonStyle(.plain)
                        }
                    }
                }
                .groupedRow()
                Section {
                    Button { Task { await signIn() } } label: {
                        if signingIn { ProgressView().tint(Palette.onInk) } else { Text("登录") }
                    }
                    .buttonStyle(.capsule())
                    .disabled(!canSignIn || signingIn)
                    .opacity(canSignIn ? 1 : 0.35)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                } header: {
                    if Edition.isMainland {
                        SignInConsent(nudge: consentNudge)
                            .textCase(nil)
                            .padding(.bottom, 4)
                    }
                }
            }
            .groupedList()
            .navigationTitle("手机号登录")
            .navigationBarTitleDisplayMode(.inline)
            .closeButton(dismiss)
            .onAppear { focus = .phone }
            .onChange(of: phone) { _ in if sentTo != nil, e164 != sentTo { sentTo = nil } }
            .onChange(of: account.signInAgreed) { agreed in
                if agreed, failure == SignInConsent.missing { failure = nil }
            }
        }
        .presentationDetents([.medium, .large])
    }

    /// The number goes to the service only once the agreement box is ticked.
    private func consented() -> Bool {
        guard app.fishPocket.signInConsentMissing else { return true }
        failure = SignInConsent.missing
        consentNudge += 1
        Haptics.warning()
        return false
    }

    private func send() async {
        guard let e164, consented() else { return }
        sending = true
        failure = nil
        defer { sending = false }
        do {
            resendAt = try await app.fishPocket.sendPhoneCode(e164)
            sentTo = e164
            Haptics.success()
            focus = .code
        } catch let error as FishPocketError {
            failure = error.message
            if let next = error.resendAt { resendAt = next }
        } catch {
            failure = error.localizedDescription
        }
    }

    private func signIn() async {
        guard let e164, consented() else { return }
        signingIn = true
        failure = nil
        defer { signingIn = false }
        do {
            try await app.fishPocket.signInWithPhone(e164, code: code)
            Haptics.success()
            dismiss()
        } catch {
            failure = error.localizedDescription
            Haptics.error()
        }
    }
}

/// 「获取验证码」 beside the code field: a spinner while the code is on its way, then the seconds
/// until another may be asked for.
struct SendCodeButton: View {
    let resendAt: Date?
    let sending: Bool
    /// A whole mainland number is typed.
    let ready: Bool
    let send: () -> Void

    var body: some View {
        if sending {
            ProgressView().controlSize(.small)
        } else {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let wait = resendAt.map { Int($0.timeIntervalSince(context.date).rounded(.up)) } ?? 0
                Button(Self.title(wait: wait), action: send)
                    .buttonStyle(.borderless)
                    .disabled(!ready || wait > 0)
                    .monospacedDigit()
            }
        }
    }
}

extension SendCodeButton {
    /// A minute's wait in seconds; longer ones (a day's codes used up) in minutes or hours, rounded up.
    static func title(wait: Int) -> String {
        if wait <= 0 { return String(localized: "获取验证码") }
        if wait <= 60 { return String(localized: "\(wait) 秒后重发") }
        if wait <= 3600 { return String(localized: "\((wait + 59) / 60) 分钟后重发") }
        return String(localized: "\((wait + 3599) / 3600) 小时后重发")
    }
}

/// Under the number once a code went to it, so sending is seen to have worked.
struct CodeSentNote: View {
    /// E.164, +86 and 11 digits.
    let phone: String

    var body: some View {
        Text("验证码已发送至 \(MainlandPhone.display(phone))").foregroundStyle(Palette.ink)
    }
}

enum MainlandPhone {
    /// An E.164 mainland number as people write it: 138 0013 8000.
    static func display(_ e164: String) -> String {
        let local = Array(e164.hasPrefix("+86") ? e164.dropFirst(3) : Substring(e164))
        guard local.count == 11 else { return e164 }
        return "\(String(local[0..<3])) \(String(local[3..<7])) \(String(local[7..<11]))"
    }

    /// E.164 for an 11-digit mainland number, as typed with or without +86.
    static func e164(_ typed: String) -> String? {
        let digits = typed.filter(\.isNumber)
        let local = digits.hasPrefix("86") && digits.count == 13 ? String(digits.dropFirst(2)) : digits
        return local.count == 11 && local.hasPrefix("1") ? "+86\(local)" : nil
    }
}

/// A mainland China number for the signed-in account, bound with a code sent to it: the first one,
/// or a new one in place of the one it has. Unbound, it can be put off (以后再说): only spending
/// credits waits for it.
struct PhoneBindingSheet: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var phone = ""
    @State private var code = ""
    @State private var resendAt: Date?
    @State private var sending = false
    @State private var binding = false
    @State private var failure: String?
    /// The number the last code went to, said under the fields until it is edited.
    @State private var sentTo: String?
    @FocusState private var focus: Field?

    enum Field { case phone, code }

    /// The number bound now, masked; nil before the first.
    private var current: String? { app.fishPocket.user?.phoneMasked }
    private var e164: String? { MainlandPhone.e164(phone) }
    private var canBind: Bool { e164 != nil && code.count >= 4 }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        Text(verbatim: "+86").foregroundStyle(Palette.secondary)
                        TextField(current == nil ? "手机号" : "新手机号", text: $phone)
                            .keyboardType(.phonePad)
                            .textContentType(.telephoneNumber)
                            .focused($focus, equals: .phone)
                    }
                    HStack {
                        TextField("验证码", text: $code)
                            .keyboardType(.numberPad)
                            .textContentType(.oneTimeCode)
                            .focused($focus, equals: .code)
                        SendCodeButton(resendAt: resendAt, sending: sending, ready: e164 != nil) { Task { await send() } }
                    }
                    .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
                } header: {
                    Group {
                        if let current {
                            Text("现在绑定的是 \(current)。新号码验证通过后，原来的号码随即解除绑定。")
                        } else {
                            Text("按照国家有关规定，使用生成式人工智能服务需要绑定手机号。")
                        }
                    }
                    .font(.subheadline)
                    .foregroundStyle(Palette.secondary)
                    .textCase(nil)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 4)
                } footer: {
                    if let failure {
                        Text(failure).foregroundStyle(Palette.removed)
                    } else if let sentTo {
                        CodeSentNote(phone: sentTo)
                    }
                }
                .groupedRow()
                Section {
                    Button { Task { await bind() } } label: {
                        if binding { ProgressView().tint(Palette.onInk) } else { Text("绑定") }
                    }
                    .buttonStyle(.capsule())
                    .disabled(!canBind || binding)
                    .opacity(canBind ? 1 : 0.35)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                } footer: {
                    VStack(spacing: 14) {
                        if current == nil {
                            Button("以后再说") { dismiss() }
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(Palette.secondary)
                                .buttonStyle(.plain)
                                .frame(minHeight: 32)
                        }
                        // Whoever is asked for a mainland number may not have one: the edition that does not ask.
                        if current == nil { GlobalEditionNote().padding(.top, 10) }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 12)
                }
            }
            .groupedList()
            .navigationTitle(current == nil ? "绑定手机号" : "更换手机号")
            .navigationBarTitleDisplayMode(.inline)
            .closeButton(dismiss)
            .onAppear { focus = .phone }
            .onChange(of: phone) { _ in if sentTo != nil, e164 != sentTo { sentTo = nil } }
        }
        .presentationDetents([.large])
    }

    private func send() async {
        guard let e164 else { return }
        sending = true
        failure = nil
        defer { sending = false }
        do {
            resendAt = try await app.fishPocket.sendBindCode(e164)
            sentTo = e164
            Haptics.success()
            focus = .code
        } catch {
            failure = Self.message(error)
            if let next = (error as? FishPocketError)?.resendAt { resendAt = next }
        }
    }

    private func bind() async {
        guard let e164 else { return }
        binding = true
        failure = nil
        defer { binding = false }
        do {
            try await app.fishPocket.bindPhone(e164, code: code)
            Haptics.success()
            dismiss()
        } catch {
            failure = Self.message(error)
            Haptics.error()
        }
    }

    private static func message(_ error: Error) -> String {
        guard let error = error as? FishPocketError else { return error.localizedDescription }
        switch error.code {
        case "phone_taken": return String(localized: "这个手机号已经绑定了另一个 Fish Pocket 账号。")
        case "already_bound": return String(localized: "这个手机号已经绑定在当前账号上。")
        case "phone_account": return String(localized: "用手机号登录的账号不用另外绑定。")
        case "invalid_code": return String(localized: "验证码不正确或已过期。")
        case "too_many_attempts": return String(localized: "尝试次数过多，请重新获取验证码。")
        case "too_frequent", "rate_limited": return String(localized: "操作太频繁，请稍后再试。")
        case "invalid_phone": return String(localized: "手机号格式不正确。")
        case "unsupported_region": return String(localized: "目前只支持中国大陆手机号。")
        case "network": return error.message
        default: return String(localized: "暂时无法绑定，请稍后再试。")
        }
    }
}

/// At the top of the account and purchase pages while this app asks the account for a phone
/// number: credits can still be bought, only spending them waits.
struct FishPocketPhoneNotice: View {
    let bind: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            CardIconTile(systemImage: "iphone")
            Text("按照国家有关规定，使用生成式人工智能服务需要绑定手机号。")
                .font(.subheadline)
                .foregroundStyle(Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button("绑定") { Haptics.tap(); bind() }
                .buttonStyle(.capsule(.primary, height: 34, fill: false))
                .lineLimit(1)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
    }
}

/// Before signing in: what this is, under the app's own icon; the whole of the page then.
struct FishPocketIntro: View {
    var body: some View {
        VStack(spacing: 0) {
            AppIconMark(size: 72)
                .shadow(color: .black.opacity(0.14), radius: 20, y: 10)
            Text("Fish Pocket 账号")
                .font(.largeTitle.bold())
                .foregroundStyle(Palette.ink)
                .accessibilityAddTraits(.isHeader)
                .padding(.top, 16)
            Text("不用 API Key，也不用别家的账号。一个账号，对话、生图、语音都能用。")
                .font(.subheadline)
                .foregroundStyle(Palette.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 8)
    }
}

/// The balance, as the page's heading: the number is what the account holds.
struct FishPocketBalance: View {
    let balance: Int?
    /// The part that expires soonest (invite rewards, a subscription month).
    var expiring: (credits: Int, date: Date)?
    /// The conversation that opened the page ran out.
    var depleted = false
    /// Packs are sold on this page: running out says to buy one.
    var sells = true

    var body: some View {
        VStack(spacing: 2) {
            Text(depleted ? "额度已用完" : "剩余积分")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Palette.secondary)
            Group {
                if let balance { Text(balance, format: .number) } else { Text(verbatim: "—") }
            }
            .font(.system(size: 64, weight: .bold, design: .rounded).monospacedDigit())
            .foregroundStyle(Palette.ink)
            .contentTransition(.numericText())
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            if let expiring, !depleted {
                Text("其中 \(expiring.credits) 积分将在 \(expiring.date.formatted(date: .abbreviated, time: .omitted)) 过期")
                    .font(.footnote)
                    .foregroundStyle(Palette.secondary)
                    .multilineTextAlignment(.center)
            }
            if depleted, sells {
                Text("购买额度后，把刚才的消息重新发送一次。")
                    .font(.footnote)
                    .foregroundStyle(Palette.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 12)
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: balance)
        .accessibilityElement(children: .combine)
    }
}

/// What credits are spent on: chat, images and speech, each with its model and how it is charged.
/// Speech lists its features: input, reading aloud (when it is set to Volcengine), voice messages, calls.
/// Chat follows the models the service offers this app: one is named with its rate; several are
/// summed up in a line (how many, the first two names), not listed model by model.
struct FishPocketUses: View {
    /// The chat models on offer and what one credit buys of each, once the server has said.
    var models: [FishPocketChatRate] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("积分能用来")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Palette.secondary)
                .padding(.horizontal, 4)
            VStack(spacing: 0) {
                use(.chat, Text("对话"), model: chatLabel) {
                    note(chatNote)
                }
                Divider().padding(.leading, 64)
                use(.imageGen, Text("生图"), model: "Seedream 5.5") {
                    note(Text("按生成的张数扣，图越大、参考图越多扣得越多；没生成出来的不扣。"))
                }
                Divider().padding(.leading, 64)
                use(.voice, Text("语音"), model: String(localized: "火山引擎")) {
                    VStack(alignment: .leading, spacing: 6) {
                        feature(Text("语音输入"), Text("说话转成文字，按说话时长扣。"))
                        feature(Text("朗读"), Text("用火山引擎的声音念回复，按字数扣。"))
                        feature(Text("语音消息"), Text("AI 回一条语音，按念的字数扣。"))
                        feature(Text("语音通话"), Text("和 AI 打电话，听你说按时长扣，念回答按字数扣。"))
                    }
                    .padding(.top, 4)
                }
            }
            .padding(.vertical, 2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardSurface()
        }
    }

    /// Beside 对话: the model's name, or how many there are.
    private var chatLabel: String? {
        switch models.count {
        case 0: nil
        case 1: models[0].name
        default: String(localized: "\(models.count) 个模型")
        }
    }

    private var chatNote: Text {
        if models.count == 1, let rate = models.first {
            return Text("支持深度思考和工具调用。1 积分约 \(rate.inputTokensPerCredit) 个输入 Token 或 \(rate.outputTokensPerCredit) 个输出 Token。")
        }
        if models.count == 2 {
            return Text("\(models[0].name) 和 \(models[1].name) 随时切换，支持深度思考和工具调用，按 Token 扣积分。")
        }
        if models.count > 2 {
            return Text("\(models[0].name)、\(models[1].name) 等模型随时切换，支持深度思考和工具调用，按 Token 扣积分。")
        }
        return Text("支持深度思考和工具调用，按 Token 扣积分。")
    }

    private func use(_ icon: ExploreGlyph.Kind, _ title: Text, model: String?, @ViewBuilder _ detail: () -> some View) -> some View {
        HStack(alignment: .top, spacing: 14) {
            ExploreGlyph(kind: icon, size: 34)
                .padding(.top, -5)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    title.font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink)
                    if let model {
                        Text(verbatim: model)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Palette.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                }
                detail()
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }

    private func note(_ text: Text) -> some View {
        text
            .font(.footnote)
            .foregroundStyle(Palette.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// One of the speech features: its name, then what it does and how it is charged. The names
    /// share one column, as wide as the widest of them in this language, so the details line up.
    private func feature(_ name: Text, _ detail: Text) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            ZStack(alignment: .leading) {
                Group { Text("语音输入"); Text("朗读"); Text("语音消息"); Text("语音通话") }.hidden()
                name.foregroundStyle(Palette.ink)
            }
            .fontWeight(.medium)
            .fixedSize()
            detail
                .foregroundStyle(Palette.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.footnote)
    }
}

/// How credits are charged and kept, the same whatever they are spent on.
struct FishPocketRules: View {
    /// Subscriptions are on sale: their monthly credits expire, the packs' do not.
    var subscriptions = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if subscriptions {
                rule("gauge.with.dots.needle.33percent", Text("用多少扣多少"), Text("订阅的额度先扣，用完再扣积分包。"))
                rule("infinity", Text("积分包不会过期"), Text("积分包没有有效期；订阅每月的额度当月有效，不结转到下个月。"))
            } else {
                rule("gauge.with.dots.needle.33percent", Text("用多少扣多少"), Text("不用不扣，没有月费。"))
                rule("infinity", Text("购买的积分不会过期"), Text("没有有效期，什么时候用完都可以。"))
            }
            // Images and speech go through Fish Pocket only when chosen (no automatic switching).
            rule("arrow.triangle.branch", Text("一个余额，处处通用"), Text("生图和语音在各自的设置里选「Fish Pocket 账号」后，从同一个余额里扣。"))
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
    }

    private func rule(_ icon: String, _ title: Text, _ detail: Text) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(Palette.ink)
                .frame(width: 30)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                title.font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink)
                detail
                    .font(.footnote)
                    .foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Where the packs would be in a TestFlight build, which does not sell them (`FishPocketAccount.canPurchase`).
private struct FishPocketNoPurchaseNote: View {
    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "info.circle")
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(Palette.ink)
                .frame(width: 30)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("TestFlight 版本不能购买额度").font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink)
                Text("请在 App Store 版本里购买，额度在两个版本里通用。")
                    .font(.footnote)
                    .foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
        .accessibilityElement(children: .combine)
    }
}

/// One pack: the credits, large, over the App Store's price.
struct FishPocketPackTile: View {
    let pack: FishPocketPack
    /// nil before signing in: the tile is then on show only.
    var selected: Bool?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(pack.credits, format: .number)
                        .font(.system(size: 30, weight: .bold, design: .rounded).monospacedDigit())
                        .minimumScaleFactor(0.6)
                    Spacer(minLength: 0)
                    if let selected {
                        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                            .font(.title3)
                            .foregroundStyle(selected ? Palette.ink : Palette.faint)
                    }
                }
                Text("积分")
                    .font(.footnote)
                    .foregroundStyle(Palette.secondary)
                Text(pack.product.displayPrice)
                    .font(.headline.monospacedDigit())
                    .minimumScaleFactor(0.7)
                    .padding(.top, 16)
            }
            .lineLimit(1)
            .foregroundStyle(Palette.ink)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardSurface(selected: selected == true)
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(PressableCardStyle())
        .disabled(selected == nil)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected == true ? .isSelected : [])
    }
}

/// The App Store's page for the account's subscription. Given the group, it opens on Fish
/// Pocket's tiers, where Go and Plus switch; without it (the tiers not loaded) it lists every
/// subscription of the Apple Account.
private struct ManageSubscriptions: ViewModifier {
    @Binding var isPresented: Bool
    let group: String?

    func body(content: Content) -> some View {
        if let group {
            content.manageSubscriptionsSheet(isPresented: $isPresented, subscriptionGroupID: group)
        } else {
            content.manageSubscriptionsSheet(isPresented: $isPresented)
        }
    }
}

/// One subscription tier: its name and what it grants each month, beside its monthly price.
struct FishPocketPlanTile: View {
    let plan: FishPocketPlan
    /// nil before signing in: the tile is then on show only.
    var selected: Bool?
    let action: () -> Void

    /// "¥48/月", the App Store's price for this storefront.
    static func price(_ plan: FishPocketPlan) -> String {
        String(localized: "\(plan.product.displayPrice)/月")
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                if let selected {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(selected ? Palette.ink : Palette.faint)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: plan.name)
                        .font(.headline)
                    Text("每月 \(plan.monthlyAllowance.formatted()) 积分")
                        .font(.footnote)
                        .foregroundStyle(Palette.secondary)
                }
                Spacer(minLength: 8)
                Text(Self.price(plan))
                    .font(.headline.monospacedDigit())
                    .minimumScaleFactor(0.7)
            }
            .lineLimit(1)
            .foregroundStyle(Palette.ink)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardSurface(selected: selected == true)
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(PressableCardStyle())
        .disabled(selected == nil)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected == true ? .isSelected : [])
    }
}

/// The terms of a subscription, as App Review asks them to be spelt out where one is sold.
struct FishPocketSubscriptionTerms: View {
    var body: some View {
        Text("订阅自动续费：确认购买后从 Apple 账户扣款，每期结束前 24 小时内未取消的，按当时的价格续订下一期。可随时在「设置」中轻点 Apple 账户，再到「订阅」里管理或取消，取消后当期仍然有效。每月的订阅额度当月有效，不结转到下个月。")
            .font(.caption)
            .foregroundStyle(Palette.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A conversation on Fish Pocket credits ran out: the same page, about buying more.
struct FishPocketTopUpSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            FishPocketPage(topUp: true).closeButton(dismiss)
        }
        .presentationDetents([.large])
    }
}

/// The Fish Pocket toast line (purchases credited, sign-in lost).
struct FishPocketNotices: View {
    @EnvironmentObject private var app: AppModel

    var body: some View {
        VStack {
            if let toast = app.fishPocket.toast {
                Text(toast)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Palette.onInk)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(Palette.ink, in: Capsule())
                    .transition(.move(edge: .top).combined(with: .opacity))
                    // Counts down only once nothing covers it: a purchase made on the App Store's
                    // subscription page is credited while that page is still up.
                    .task(id: app.fishPocket.toastHeld ? nil : toast) {
                        guard !app.fishPocket.toastHeld else { return }
                        // Cancelled by a newer toast: leave that one up.
                        do { try await Task.sleep(for: .seconds(3)) } catch { return }
                        withAnimation { app.fishPocket.toast = nil }
                    }
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: app.fishPocket.toast)
    }
}
