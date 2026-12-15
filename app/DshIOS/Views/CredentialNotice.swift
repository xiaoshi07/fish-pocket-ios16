import SwiftUI

/// A turn that had no working credential. The engine's error names environment variables;
/// this says what to do instead, and once it is done offers to send the message again.
struct CredentialNotice: View {
    let id: String
    let problem: TurnFailure.CredentialProblem
    /// The provider's refusal in its own words; nil when the key never reached it.
    let reason: String?
    @ObservedObject var model: SessionModel
    @EnvironmentObject private var app: AppModel
    /// Some provider can answer now; nil until asked.
    @State private var ready: Bool?

    /// A later turn has moved on: this one is only a record, and only the last can be sent again.
    private var isLast: Bool { model.items.last?.id == id && !model.running }

    private var resendText: String? {
        guard isLast else { return nil }
        for item in model.items.reversed() {
            if case .user(_, let text, _, _) = item, !text.isEmpty { return text }
        }
        return nil
    }

    /// Where a key that stopped working is replaced: the conversation's model's, unless that is the official route's.
    private var keyStep: AppModel.CredentialStep {
        switch model.modelCatalog?.selection(model)?.provider {
        case nil, "deepseek-official", "deepseek-account": .officialKey
        default: .settings
        }
    }

    /// The conversation runs on Fish Pocket credits: its credential is a Fish Pocket sign-in, not a key.
    private var onFishPocket: Bool { model.modelCatalog?.selection(model)?.provider == FishPocketAPI.provider }

    var body: some View {
        // Not a Group: an empty one takes its modifiers with it, and the task below would never run.
        VStack(alignment: .leading, spacing: 0) {
            if !isLast {
                record
            } else if onFishPocket {
                switch (problem, app.fishPocket.signedIn) {
                case (.missing, true):
                    card("已经配置好了", "把刚才的消息重新发送一次。") { resendButton }
                case (.missing, false):
                    card("需要登录 Fish Pocket", "登录 Fish Pocket 账号后，就能用账号里的额度对话。") {
                        Button("登录") { app.requestCredentials(.fishPocket) }
                            .buttonStyle(.capsule(.primary, height: 36))
                    }
                case (.invalid, true):
                    card("Fish Pocket 连接已失效", "重新连接后再发送一次。") {
                        Button("重新连接") { Task { await app.fishPocket.repairRuntimeKey() } }
                            .buttonStyle(.capsule(.outline, height: 36))
                        resendButton
                    }
                case (.invalid, false):
                    card("Fish Pocket 登录已失效", "重新登录后再发送一次。") {
                        Button("重新登录") { app.requestCredentials(.fishPocket) }
                            .buttonStyle(.capsule(.outline, height: 36))
                        resendButton
                    }
                }
            } else {
                switch (problem, ready) {
                case (.missing, nil):
                    EmptyView()
                case (.missing, false?):
                    // Only the two sign-ins, Fish Pocket first; an API key is added in settings, not offered here.
                    if app.fishPocket.available {
                        card("需要登录", "登录 Fish Pocket 或 DeepSeek 账号，就能开始对话。") {
                            Button("登录 Fish Pocket") { app.requestCredentials(.fishPocket) }
                                .buttonStyle(.capsule(.primary, height: 36))
                        } below: {
                            Button("登录 DeepSeek") { app.requestCredentials(.signIn) }
                                .buttonStyle(.capsule(.outline, height: 36))
                        }
                    } else {
                        card("需要登录", "登录 DeepSeek 账号，就能开始对话。") {
                            Button("登录 DeepSeek") { app.requestCredentials(.signIn) }
                                .buttonStyle(.capsule(.primary, height: 36))
                        }
                    }
                case (.missing, true?):
                    card("已经配置好了", "把刚才的消息重新发送一次。") { resendButton }
                // A refusal can mean more than a bad key (a relay's spent balance, a banned
                // account): with the provider's words in hand, say those rather than guess.
                case (.invalid, _):
                    card("API Key 无法使用", reason.map { (said: String) -> LocalizedStringKey in "服务商返回：\(String(said.prefix(300)))" } ?? "这个 API Key 无效或已失效，换一个再试。") {
                        Button("更换 API Key") { app.requestCredentials(keyStep) }
                            .buttonStyle(.capsule(.outline, height: 36))
                        resendButton
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // Signing in or saving a key anywhere answers here, without a new turn.
        .task(id: "\(app.revision("llm/adapters-updated", "settings/document-updated", "credentials/record-updated", "credentials/reference-updated"))-\(app.account.signedIn)-\(app.fishPocket.signedIn)") {
            guard problem == .missing else { return }
            ready = await app.onboardingReadiness() == .ready
        }
    }

    private var record: some View {
        Text(problem == .missing ? "这条消息发送时还没有配置模型。" : "这条消息发送时 API Key 无法使用。")
            .font(.footnote)
            .foregroundStyle(Palette.secondary)
    }

    @ViewBuilder
    private var resendButton: some View {
        if let resendText {
            Button("重新发送") {
                Haptics.tap()
                Task { await model.send(text: resendText) }
            }
            .buttonStyle(.capsule(.primary, height: 36))
        }
    }

    private func card<Actions: View>(_ title: LocalizedStringKey, _ detail: LocalizedStringKey, @ViewBuilder actions: () -> Actions) -> some View {
        ConversationCard(title, detail, icon: "key", actions: actions)
    }

    private func card<Actions: View, Below: View>(
        _ title: LocalizedStringKey, _ detail: LocalizedStringKey,
        @ViewBuilder actions: () -> Actions, @ViewBuilder below: () -> Below
    ) -> some View {
        ConversationCard(title, detail, icon: "key", actions: actions, below: below)
    }
}

/// The one card shape of the conversation: a rounded grouped panel. Cards that ask the user for
/// something (a sign-in, a key, a capability to switch on) and cards that show what a command did
/// (an event, a route) share it, in a conversation and in a Bot's chat alike.
struct CardShell: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.grouped, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

extension View {
    func cardShell() -> some View { modifier(CardShell()) }
}

/// The square an icon sits in at a card's head.
struct CardIconTile: View {
    let systemImage: String

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: 17, weight: .medium))
            .foregroundStyle(Palette.ink)
            .frame(width: 36, height: 36)
            .background(Palette.background, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// A card in the conversation for something the user is to act on: an icon, a title, a line on
/// it, a row of capsule buttons, and optionally a row of its own under them.
struct ConversationCard<Actions: View, Below: View>: View {
    let icon: String?
    /// In place of `icon`, a tile of its own: a connector's mark.
    var tile: AnyView?
    let title: Text
    let detail: Text
    let actions: Actions
    let below: Below

    init(_ title: LocalizedStringKey, _ detail: LocalizedStringKey, icon: String? = nil,
         @ViewBuilder actions: () -> Actions, @ViewBuilder below: () -> Below) {
        self.init(title: Text(title), detail: Text(detail), icon: icon, actions: actions, below: below)
    }

    /// For a title or line put together from parts (a capability's name in it).
    init(title: Text, detail: Text, icon: String? = nil,
         @ViewBuilder actions: () -> Actions, @ViewBuilder below: () -> Below) {
        self.icon = icon
        self.title = title
        self.detail = detail
        self.actions = actions()
        self.below = below()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                if let tile { tile } else if let icon { CardIconTile(systemImage: icon) }
                VStack(alignment: .leading, spacing: 3) {
                    title.font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink)
                    detail.font(.footnote).foregroundStyle(Palette.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            // A card with nothing to tap (a capability the device itself restricts) ends at its line.
            if Actions.self != EmptyView.self || Below.self != EmptyView.self {
                // A longer translation shrinks to stay on the one line of its capsule.
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) { actions }
                    below
                }
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            }
        }
        .cardShell()
    }
}

extension ConversationCard where Below == EmptyView {
    init(_ title: LocalizedStringKey, _ detail: LocalizedStringKey, icon: String? = nil, @ViewBuilder actions: () -> Actions) {
        self.init(title, detail, icon: icon, actions: actions) { EmptyView() }
    }

    init(title: Text, detail: Text, icon: String? = nil, @ViewBuilder actions: () -> Actions) {
        self.init(title: title, detail: detail, icon: icon, actions: actions) { EmptyView() }
    }

    init(title: Text, detail: Text, tile: some View, @ViewBuilder actions: () -> Actions) {
        self.init(title: title, detail: detail, actions: actions) { EmptyView() }
        self.tile = AnyView(tile)
    }
}
