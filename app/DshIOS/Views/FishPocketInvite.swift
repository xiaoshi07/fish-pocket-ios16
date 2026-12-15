import SwiftUI

/// Fish Pocket 账号 → 邀请好友: this account's invite code to share, and a place to enter a friend's.
/// The rules and amounts are the service's: the page shows what `GET /v1/invites` returns.
struct FishPocketInvitePage: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.systemLists) private var systemLists
    @State private var entry = ""
    @State private var redeeming = false
    @State private var failure: String?
    @State private var copied = false
    @FocusState private var entryFocused: Bool

    private var account: FishPocketAccount { app.fishPocket }

    /// What was typed, as the service reads it.
    private var normalized: String { FishPocketInvites.normalize(entry) }

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                if let invites = account.invites {
                    hero(invites)
                    codeCard(invites)
                    switch invites.redeem {
                    case .open(let deadline):
                        if account.canEnterInviteCode { redeemCard(invites, deadline: deadline) } else { elsewhereNote }
                    case .used: usedNote(invites)
                    // The window can shut while the page is open: the card goes, so say why.
                    case .closed: if let failure { failureLine(failure) }
                    }
                    rules(invites)
                } else if account.invitesOff {
                    // Switched off while the page was open.
                    ContentUnavailableView("邀请活动暂未开放。", systemImage: "gift")
                        .frame(minHeight: 240)
                } else {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 240)
                }
            }
            .frame(maxWidth: 520)
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity)
            .animation(.spring(response: 0.3, dampingFraction: 0.85), value: account.invites)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(systemLists ? Color(.systemGroupedBackground) : Palette.grouped)
        .actionTray(shown: account.invites.map { $0.invited < $0.limit } ?? false) {
            if let invites = account.invites { shareButton(invites) }
        }
        .navigationTitle("邀请好友")
        .navigationBarTitleDisplayMode(.inline)
        .task { await account.loadInvites() }
        .refreshable { await account.loadInvites() }
        // A code typed while signing in that did not go in: here to try again.
        .onAppear {
            if let draft = account.inviteDraft, entry.isEmpty { entry = draft }
            account.inviteDraft = nil
        }
    }

    // MARK: Parts

    private func hero(_ invites: FishPocketInvites) -> some View {
        VStack(spacing: 0) {
            Image(systemName: "gift.fill")
                .font(.system(size: 44, weight: .medium))
                .foregroundStyle(Palette.ink)
                .frame(width: 84, height: 84)
                .background(Palette.ink.opacity(0.06), in: Circle())
                .accessibilityHidden(true)
            Text("邀请好友，一起得积分")
                .font(.title2.bold())
                .foregroundStyle(Palette.ink)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
                .padding(.top, 16)
            Text("好友填写你的邀请码，立刻得到 \(invites.entryReward.formatted()) 积分；之后好友第一次买积分，你得到 \(invites.inviterReward.formatted()) 积分，好友再得到 \(invites.purchaseBonus.formatted()) 积分。")
                .font(.subheadline)
                .foregroundStyle(Palette.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 12)
        .padding(.horizontal, 8)
    }

    private func codeCard(_ invites: FishPocketInvites) -> some View {
        VStack(spacing: 0) {
            VStack(spacing: 6) {
                Text("我的邀请码")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Palette.secondary)
                Text(verbatim: invites.code)
                    .font(.system(size: 36, weight: .bold, design: .monospaced))
                    .tracking(6)
                    .foregroundStyle(Palette.ink)
                    .textSelection(.enabled)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Button {
                    UIPasteboard.general.string = invites.code
                    Haptics.tap()
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { copied = true }
                } label: {
                    Label(copied ? "已复制" : "复制邀请码", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.subheadline.weight(.medium))
                        
                }
                .buttonStyle(.capsule(.secondary, height: 36, fill: false))
                .padding(.top, 4)
                .task(id: copied) {
                    guard copied else { return }
                    try? await Task.sleep(for: .seconds(2))
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { copied = false }
                }
            }
            .padding(.vertical, 20)
            .padding(.horizontal, 16)
            Divider().padding(.leading, 16)
            HStack {
                Text("已邀请").foregroundStyle(Palette.ink)
                Spacer(minLength: 12)
                Text("\(invites.invited) / \(invites.limit) 人")
                    .monospacedDigit()
                    .foregroundStyle(Palette.secondary)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 50)
            if invites.invited > 0 {
                Divider().padding(.leading, 16)
                HStack {
                    Text("奖励已到账").foregroundStyle(Palette.ink)
                    Spacer(minLength: 12)
                    Text("\(invites.unlocked) 人")
                        .monospacedDigit()
                        .foregroundStyle(Palette.secondary)
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 50)
            }
            if invites.waiting > 0 {
                Divider().padding(.leading, 16)
                HStack {
                    Text("等好友买积分").foregroundStyle(Palette.ink)
                    Spacer(minLength: 12)
                    Text("\(invites.waiting) 人")
                        .monospacedDigit()
                        .foregroundStyle(Palette.secondary)
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 50)
            }
        }
        .frame(maxWidth: .infinity)
        .cardSurface()
    }

    private func shareButton(_ invites: FishPocketInvites) -> some View {
        // This edition's App Store page, not a page of ours: the friend types the code in after signing up.
        ShareButton({ [String(localized: "我在用 Fish Pocket，在 iPhone 上就能和 DeepSeek 对话，还能让它帮我干活。下载后登录 Fish Pocket 账号，在「邀请好友」里填我的邀请码 \(invites.code)，立刻得到 \(invites.entryReward.formatted()) 积分，第一次买积分时再得 \(invites.purchaseBonus.formatted()) 积分。\n\(AppStoreApp.page.absoluteString)")] }) {
            Label("分享邀请", systemImage: "square.and.arrow.up")
        }
        .buttonStyle(.capsule())
    }

    private func redeemCard(_ invites: FishPocketInvites, deadline: Date?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("填写好友的邀请码，得 \(invites.entryReward.formatted()) 积分")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Palette.secondary)
                .padding(.horizontal, 4)
            HStack(spacing: 10) {
                TextField("邀请码", text: $entry)
                    .font(.system(.title3, design: .monospaced).weight(.semibold))
                    .keyboardType(.asciiCapable)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .focused($entryFocused)
                    .onSubmit { Task { await redeem() } }
                    .dshOnChangeValue(of: entry) { _ in failure = nil }
                Button { Task { await redeem() } } label: {
                    if redeeming { ProgressView().tint(Palette.onInk) } else { Text("领取") }
                }
                .buttonStyle(.capsule(height: 40, fill: false))
                .disabled(normalized.count != 6 || redeeming)
                .opacity(normalized.count == 6 ? 1 : 0.35)
            }
            .padding(.leading, 16)
            .padding(.trailing, 8)
            .frame(minHeight: 56)
            .cardSurface()
            Group {
                if let failure {
                    Text(failure).foregroundStyle(Palette.removed)
                } else if let deadline {
                    Text("新注册的账号要在 \(deadline.formatted(date: .abbreviated, time: .shortened)) 前填写，每个账号只能填一次。")
                        .foregroundStyle(Palette.secondary)
                } else {
                    Text("每个账号只能填一次。").foregroundStyle(Palette.secondary)
                }
            }
            .font(.footnote)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 4)
        }
    }

    /// Codes are entered in the App Store version: here, one line in place of the field.
    private var elsewhereNote: some View {
        Text("这个版本不能填写邀请码，App Store 版可以。")
            .font(.footnote)
            .foregroundStyle(Palette.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
    }

    private func usedNote(_ invites: FishPocketInvites) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(Palette.ink)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("你已经填过好友的邀请码").foregroundStyle(Palette.ink)
                    if invites.bonusWaiting {
                        Text("第一次买积分后，你还能再得到 \(invites.purchaseBonus.formatted()) 积分。")
                            .font(.footnote)
                            .foregroundStyle(Palette.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(minHeight: 50)
            .cardSurface()
            if let failure { failureLine(failure) }
        }
    }

    private func failureLine(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(Palette.removed)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
    }

    private func rules(_ invites: FishPocketInvites) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("规则").font(.footnote.weight(.semibold))
            Group {
                Text("• 好友填了你的邀请码，立刻得到 \(invites.entryReward.formatted()) 积分。")
                Text("• 好友填码之后第一次买积分（积分包或订阅都算），你得到 \(invites.inviterReward.formatted()) 积分，好友再得到 \(invites.purchaseBonus.formatted()) 积分。")
                Text("• 每个邀请码最多邀请 \(invites.limit) 人，满了就不能再用。")
                Text("• 每个账号只能填一次邀请码，只有新注册的账号能在期限内填写；不能和对方互相填写。")
                Text("• 奖励的积分到账后 \(invites.rewardDays) 天内有效，对话时先扣它。")
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .font(.footnote)
        .foregroundStyle(Palette.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
    }

    private func redeem() async {
        guard normalized.count == 6, !redeeming else { return }
        redeeming = true
        failure = nil
        defer { redeeming = false }
        do {
            try await account.redeemInvite(normalized)
            entry = ""
            entryFocused = false
        } catch {
            failure = error.localizedDescription
            Haptics.error()
        }
    }
}

/// The way into 邀请好友 on the Fish Pocket account page.
struct FishPocketInviteRow: View {
    let invites: FishPocketInvites
    /// Codes can be entered in this version (`FishPocketAccount.canEnterInviteCode`).
    let entersCode: Bool

    var body: some View {
        NavigationLink {
            FishPocketInvitePage()
        } label: {
            HStack(spacing: 14) {
                Image(systemName: "gift")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(Palette.ink)
                    .frame(width: 30)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("邀请好友").font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink)
                    Group {
                        if case .open = invites.redeem, entersCode {
                            Text("填写好友的邀请码立得 \(invites.entryReward.formatted()) 积分；你邀请的好友第一次买积分时，你得 \(invites.inviterReward.formatted()) 积分。")
                        } else if invites.bonusWaiting {
                            Text("第一次买积分后，你还能再得 \(invites.purchaseBonus.formatted()) 积分；邀请好友也能得积分。")
                        } else {
                            Text("好友填你的邀请码立得 \(invites.entryReward.formatted()) 积分；好友第一次买积分时，你得 \(invites.inviterReward.formatted()) 积分。")
                        }
                    }
                    .font(.footnote)
                    .foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Palette.faint)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardSurface()
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(PressableCardStyle())
    }
}
