import SwiftUI

/// A Bot's own chat: its session in the conversation view, with the Bot as the title
/// and what waits on the user (a model to pick, a question, a form) above the composer.
struct BotChatView: View {
    @EnvironmentObject private var app: AppModel
    let botId: String
    @State private var detailOpen = false
    @State private var detailTab = BotDetailView.Tab.profile
    @State private var sideChatOpen = false
    /// Held here, not `.constant`: a constant binding reads as changed on every pass, and the
    /// conversation view redraws without end. A session it picks (a reminder's) opens outside.
    @State private var selection: String?

    var body: some View {
        let team = app.botTeam
        if let bot = team.bot(botId) {
            ConversationView(sessionId: bot.sessionId, selection: $selection, openDrawer: nil, bot: BotChrome(
                title: AnyView(Button { detailOpen = true } label: { BotTitle(bot: bot).modifier(BotTitleCapsule()) }
                    .buttonStyle(.plain)
                    .accessibilityHint("查看 Bot 详情")),
                accessory: AnyView(BotPending(bot: bot)),
                menu: { model, tools in AnyView(BotChatMenu(target: .bot(bot.id), model: model, tools: tools)) },
                tools: true
            ))
            .id(bot.sessionId)
            .environment(\.botTimeline, BotTimeline(hiddenTurns: team.hiddenTurns(of: bot), earlierFrom: bot.parts.isEmpty || bot.followsCleanPart ? nil : bot.sessionId, showsThinking: team.showsThinking, sessionId: bot.sessionId, ownsFailure: BotFailureCard.shows(bot, in: team)))
            .environment(\.botComposer, .bot(bot.id))
            .environment(\.userBubbleTint, team.bubbleTint(of: bot))
            .openingOtherSessions($selection, from: bot.sessionId)
            // Sheets over the chat: their links open in the Bot's own browser too, as in the chat.
            .sheet(isPresented: $detailOpen, onDismiss: { detailTab = .profile }) {
                BotDetailView(botId: botId, tab: detailTab).environment(\.browserLinks, BrowserLinks(sessionId: bot.sessionId, origin: app.client.origin))
                    .sheetNotices()
            }
            .sheet(isPresented: $sideChatOpen) {
                BotSideChatSheet(botId: botId).environment(\.browserLinks, BrowserLinks(sessionId: bot.sessionId, origin: app.client.origin))
            }
            .dshOnChangeValue(of: team.memoryRequest) { request in
                guard request == botId else { return }
                team.memoryRequest = nil
                detailTab = .memory
                detailOpen = true
            }
            .dshOnChangeValue(of: team.sideChatRequest) { request in
                guard request == botId else { return }
                team.sideChatRequest = nil
                Task { try? await Task.sleep(for: .milliseconds(350)); sideChatOpen = true }
            }
            .dshOnChangeValue(of: team.scheduleRequest) { request in
                guard request == .bot(botId) else { return }
                team.scheduleRequest = nil
                detailTab = .schedules
                // After the tray's sheet has gone.
                Task { try? await Task.sleep(for: .milliseconds(350)); detailOpen = true }
            }
            .onAppear { app.clearUnread(bot.sessionId) }
            .onDisappear { app.clearUnread(bot.sessionId) }
        } else if team.status == .unknown {
            // The app opened on this chat (the page it was last on) before the team answered.
            ConversationLoading().background(Palette.background)
        } else {
            ContentUnavailableView("这个 Bot 已不在团队里", systemImage: "person.slash")
        }
    }
}

/// The bar's title: the Bot's mark, name and what it is doing.
private struct BotTitle: View {
    @EnvironmentObject private var app: AppModel
    let bot: BotInfo

    var body: some View {
        let team = app.botTeam
        HStack(spacing: 8) {
            BotAvatar(bot: bot, size: 28, live: true)
            VStack(alignment: .leading, spacing: 0) {
                Text(bot.name).font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink)
                if let doing = team.doingText(bot.id) {
                    AILabelledSubtitle { Text(doing).font(.caption2).foregroundStyle(team.isWorking(bot.id) ? Palette.running : Palette.waiting) }
                } else if !bot.role.isEmpty {
                    AILabelledSubtitle { Text(bot.role).font(.caption2).foregroundStyle(Palette.secondary) }
                } else {
                    AIContentLabel()
                }
            }
        }
    }
}

/// A chat's title drawn as the button it is: glass like the bar's own buttons where those are
/// glass (iOS 26 on), a filled capsule before that, where a bare title would read as a label.
struct BotTitleCapsule: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.padding(.leading, 8).padding(.trailing, 14).frame(minHeight: 44).glassEffect(.regular.interactive(), in: .capsule)
        } else {
            content.padding(.leading, 6).padding(.trailing, 12).frame(minHeight: 36).background(Palette.control, in: Capsule())
        }
    }
}

/// What waits on the user in this chat. Tool approvals are the conversation view's own.
private struct BotPending: View {
    @EnvironmentObject private var app: AppModel
    let bot: BotInfo

    var body: some View {
        let team = app.botTeam
        VStack(spacing: 8) {
            if bot.sessionMissing { BotLostSessionCard(bot: bot) }
            if bot.waiting { BotModelPicker(bot: bot) }
            if let question = team.question(of: bot) {
                BotQuestionCard(bot: bot, question: question).id(question["id"].string)
            }
            if let view = team.pendingView(of: bot) { BotViewCard(bot: bot, pending: view).id(view["id"].string) }
            BotRequestCards(bot: bot)
            ForEach(team.pausedWork(of: bot), id: \.["id"]) { BotPausedWorkCard(work: $0) }
            if let blocked = bot.blocked, !bot.waiting {
                BotCard {
                    Text("\(bot.name)上一轮没能完成").font(.subheadline.weight(.semibold))
                    Text(Self.reason(blocked["code"].string)).font(.footnote).foregroundStyle(Palette.secondary)
                    Button("修好了，重试") {
                        Haptics.tap()
                        Task { await team.run("resume", ["botId": .string(bot.id)]) }
                    }
                    .buttonStyle(.capsule(height: 36, fill: false))
                }
            } else if BotFailureCard.shows(bot, in: team) {
                BotFailureCard(bot: bot)
            }
        }
    }
}

/// The Session of the Bot's current part is gone from DSH (`sessionMissing`): what it said there
/// cannot be read again, so the way on is a new part (`recover-session`), as ds-bot's web chat
/// offers. Its memory and its earlier parts stay.
private struct BotLostSessionCard: View {
    @EnvironmentObject private var app: AppModel
    let bot: BotInfo
    @State private var working = false

    var body: some View {
        BotCard {
            Text("这段对话找不到了").font(.subheadline.weight(.semibold))
            Text("\(bot.name)的这段对话记录不见了，读不回来。开一段新的接着聊，它的记忆和更早的对话都还在。")
                .font(.footnote).foregroundStyle(Palette.secondary)
            Button {
                Haptics.tap()
                working = true
                Task {
                    await app.botTeam.recoverSession(bot)
                    working = false
                }
            } label: {
                if working { ProgressView() } else { Text("开一段新对话") }
            }
            .buttonStyle(.capsule(height: 36, fill: false))
            .disabled(working)
        }
    }
}

/// A failed turn of the Bot's current part that ds-bot has a way out of besides a key, a sign-in
/// or a balance (those block the Bot: the card above). As its web card does (turn-error.js): a
/// fresh part when the input was refused or the chat can no longer be sent as it is (too long,
/// too large, a broken tool call in its history), Continue when the Bot paused itself, another
/// model when this one cannot take the request, Retry for a refused input. A turn that failed
/// twice or more in a row the same way a clean part can help (`consecutive`, 0.4.7) also offers
/// a clean part. The notice in the chat says what failed; this card is what to do.
private struct BotFailureCard: View {
    @EnvironmentObject private var app: AppModel
    let bot: BotInfo
    @State private var busy = false
    @State private var choosingModel = false

    /// Fixed by a fresh part (`new-part`), as ds-bot's `fixesFor` has them.
    private static let newPartCodes: Set<String> = ["INPUT_CONTENT_BLOCKED", "TOOL_HISTORY_INVALID", "INVALID_REPLAY_STATE", "CONTEXT_WINDOW_EXCEEDED", "REQUEST_TOO_LARGE"]
    /// Fixed by another model; Retry stays beside it.
    private static let modelCodes: Set<String> = ["UNKNOWN_MODEL", "MODEL_UNSUPPORTED", "UNSUPPORTED_CONTENT", "UNSUPPORTED_REASONING_EFFORT", "UNSUPPORTED_OPTION", "INVALID_CONFIG", "MODEL_SWITCH_COMPACTION_FAILED"]
    /// The codes this card is for whatever the count. Any other failure keeps the chat's own
    /// 继续生成 until it fails again (`repeated`).
    static let codes: Set<String> = newPartCodes.union(modelCodes).union(["TURN_PAUSED_LOOP", "TURN_PAUSED_SWITCH_LIMIT", "CONTENT_POLICY", "CONTENT_REFUSED"])
    /// Failures a clean part cannot fix (ds-bot's `NON_CONSECUTIVE_RECOVERY_CODES`): the key,
    /// the sign-in, the balance, the model or its settings, or a pause of its own.
    private static let notByCleanPart: Set<String> = [
        "MISSING_CREDENTIAL", "INVALID_CREDENTIAL", "AUTH", "HTTP_401", "HTTP_403",
        "ACCOUNT_SIGN_IN_REQUIRED", "ACCOUNT_SIGNED_OUT", "ACCOUNT_TOKEN_INVALID",
        "QUOTA", "ACCOUNT_QUOTA", "LOCAL_AGENT_QUOTA", "LOCAL_AGENT_SIGNIN", "LOCAL_AGENT_MISSING",
        "NO_ADAPTER", "UNKNOWN_MODEL", "MODEL_UNSUPPORTED", "INVALID_CONFIG", "CLIENT_UPGRADE_REQUIRED",
        "TURN_PAUSED_LOOP", "TURN_PAUSED_SWITCH_LIMIT",
    ]

    /// How many turns in a row failed, when a clean part may get past it and the card does not
    /// already offer a fresh part (ds-bot's `isConsecutiveRecoverableCode`).
    static func repeated(_ failure: JSON) -> Int? {
        guard let code = failure["code"].string, !code.isEmpty, !newPartCodes.contains(code), !notByCleanPart.contains(code),
              let count = failure["consecutive"].int, count >= 2 else { return nil }
        let status = failure["status"].int
        if status == 401 || status == 402 { return nil }
        if status == 403, code != "CONTENT_POLICY", code != "CONTENT_REFUSED" { return nil }
        return count
    }

    static func shows(_ bot: BotInfo, in team: BotModel) -> Bool {
        guard !bot.waiting, !team.isWorking(bot.id), let failure = bot.failure, let code = failure["code"].string else { return false }
        return codes.contains(code) || repeated(failure) != nil
    }

    var body: some View {
        let team = app.botTeam
        let code = bot.failure?["code"].string ?? ""
        let repeated = bot.failure.flatMap(Self.repeated)
        BotCard {
            Text(title(code)).font(.subheadline.weight(.semibold))
            if let detail = detail(code) {
                Text(detail).font(.footnote).foregroundStyle(Palette.secondary)
            }
            if let repeated {
                Text("已经连续失败 \(repeated) 次。开始干净的新一段，能清掉卡住的上下文或上游的拦截。").font(.footnote).foregroundStyle(Palette.secondary)
            }
            HStack(spacing: 8) {
                if Self.newPartCodes.contains(code) {
                    newPartButton(clean: false, label: code == "INPUT_CONTENT_BLOCKED" ? "开始干净的新一段" : "开始新的一段", primary: true)
                    if code == "CONTEXT_WINDOW_EXCEEDED" || code == "REQUEST_TOO_LARGE" {
                        Button("换个模型") { choosingModel = true }
                            .buttonStyle(.capsule(.outline, height: 36, fill: false))
                    }
                } else if Self.modelCodes.contains(code) {
                    Button("换个模型") { choosingModel = true }
                        .buttonStyle(.capsule(height: 36, fill: false))
                    retryButton(primary: false)
                } else {
                    // ds-bot's Retry: the Bot answers the user's last message again (its loop guard
                    // cleared when it paused itself). DSH cannot continue a refused input.
                    retryButton(primary: true)
                }
                if repeated != nil {
                    newPartButton(clean: true, label: "开始干净的新一段", primary: false)
                }
            }
            .disabled(busy)
        }
        .sheet(isPresented: $choosingModel) { CatalogModelSheet(target: .bot(bot.id)) }
    }

    private func retryButton(primary: Bool) -> some View {
        let paused = bot.failure?["code"].string?.hasPrefix("TURN_PAUSED") == true
        return Button(paused ? "继续" : "重试") { act { await app.botTeam.run("resume", ["botId": .string(bot.id)]) } }
            .buttonStyle(.capsule(primary ? .primary : .outline, height: 36, fill: false))
    }

    private func newPartButton(clean: Bool, label: LocalizedStringKey, primary: Bool) -> some View {
        Button(label) {
            act {
                var payload: [String: JSON] = ["botId": .string(bot.id), "sessionId": .string(bot.sessionId)]
                if clean { payload["clean"] = true }
                guard await app.botTeam.run("new-part", payload) else { return false }
                app.showToast(clean ? String(localized: "已开始新的一段，之前的对话在菜单的「更早的消息」里") : String(localized: "已开始新的一段，之前的对话还能往上翻到"))
                return true
            }
        }
        .buttonStyle(.capsule(primary ? .primary : .outline, height: 36, fill: false))
    }

    private func act(_ run: @escaping () async -> Bool) {
        Haptics.tap()
        busy = true
        Task {
            if await run() { Haptics.success() }
            busy = false
        }
    }

    private func title(_ code: String) -> String {
        switch code {
        case "TURN_PAUSED_LOOP", "TURN_PAUSED_SWITCH_LIMIT": String(localized: "\(bot.name)先停下了")
        default: String(localized: "\(bot.name)上一轮没能完成")
        }
    }

    /// What to do about it; none for a failure the card shows only because it repeated, whose
    /// notice in the chat already says what failed.
    private func detail(_ code: String) -> String? {
        switch code {
        case "INPUT_CONTENT_BLOCKED":
            String(localized: "模型服务拦下了这次的输入。开始干净的新一段接着聊，记忆和之前的对话都还在。")
        case "CONTEXT_WINDOW_EXCEEDED":
            String(localized: "这段对话太长，模型的上下文装不下了。开始新的一段接着聊，或者换个上下文更大的模型。")
        case "REQUEST_TOO_LARGE":
            String(localized: "这次的请求太大，模型服务不收。开始新的一段接着聊，或者少发一些内容。")
        case "TOOL_HISTORY_INVALID":
            String(localized: "这段对话的历史里有一次没完成的工具调用，没法接着发。开始新的一段接着聊。")
        case "INVALID_REPLAY_STATE":
            String(localized: "这段对话的历史没法重新读出来。开始新的一段接着聊。")
        case "TURN_PAUSED_LOOP":
            String(localized: "它的工具调用一直失败或在重复。回一句指点它，或者点「继续」。")
        case "TURN_PAUSED_SWITCH_LIMIT":
            String(localized: "它连着换了好几段对话还没停下。回一句指点它，或者点「继续」。")
        case "CONTENT_POLICY", "CONTENT_REFUSED":
            String(localized: "模型服务拒绝了这次的内容。换个说法重新发，或者点「重试」。")
        case "MODEL_SWITCH_COMPACTION_FAILED":
            String(localized: "换到新模型时，这段对话没能压缩到它装得下的长度。重试，或者换个模型。")
        case "UNKNOWN_MODEL":
            String(localized: "这个模型用不了或者找不到了。换个模型。")
        case "MODEL_UNSUPPORTED":
            String(localized: "这种连接方式不支持这个模型。换个模型。")
        case "UNSUPPORTED_CONTENT":
            String(localized: "这个模型不支持这条消息里的部分内容，比如图片或附件。换个模型，或者去掉它们重新发。")
        case "UNSUPPORTED_REASONING_EFFORT":
            String(localized: "这个模型不支持选的思考强度。换个模型或档位。")
        case "UNSUPPORTED_OPTION":
            String(localized: "这个模型不支持当前的某项请求设置。换个模型，或者重试。")
        case "INVALID_CONFIG":
            String(localized: "模型的配置有问题。换个模型，或者到模型设置里检查一下。")
        default:
            nil
        }
    }
}

/// Work this Bot handed on, or was handed, that ds-bot paused for the user (hand-offs going round
/// without progress, a restart that cut it off). As its web card does (work-pause-card.js):
/// Continue takes it up again, Cancel drops it with what it handed on in turn.
private struct BotPausedWorkCard: View {
    @EnvironmentObject private var app: AppModel
    let work: JSON
    @State private var busy = false

    var body: some View {
        let team = app.botTeam
        let from = work["from"].string.flatMap(team.bot)?.name ?? work["fromName"].string
        let to = work["to"].string.flatMap(team.bot)?.name ?? work["toName"].string
        BotCard {
            Text(title(from: from, to: to)).font(.subheadline.weight(.semibold))
            if let detail = work["question"].string ?? work["goal"].string, !detail.isEmpty {
                Text(detail).font(.footnote).foregroundStyle(Palette.secondary).lineLimit(3)
            }
            HStack(spacing: 8) {
                Button("继续") { act("resume-work") }
                    .buttonStyle(.capsule(height: 36, fill: false))
                Button("取消") { act("cancel-work") }
                    .buttonStyle(.capsule(.outline, height: 36, fill: false))
            }
            .disabled(busy)
        }
    }

    private func title(from: String?, to: String?) -> String {
        if let from, let to { return String(localized: "\(from)交给\(to)的工作暂停了") }
        return String(localized: "\(to ?? from ?? "")的工作暂停了")
    }

    private func act(_ endpoint: String) {
        Haptics.tap()
        busy = true
        Task {
            if await app.botTeam.run(endpoint, ["id": work["id"]]) { Haptics.success() }
            busy = false
        }
    }
}

extension BotPending {
    /// Why the last turn failed, for the codes ds-bot reports as fixable.
    static func reason(_ code: String?) -> String {
        switch code {
        case "MISSING_CREDENTIAL", "INVALID_CREDENTIAL", "AUTH":
            String(localized: "模型的 API Key 缺失或无效。到探索 › 模型设置检查，或者在它的资料页换个模型。")
        case "QUOTA", "ACCOUNT_QUOTA":
            String(localized: "模型的额度用完了。充值或换个模型后再试。")
        case "ACCOUNT_SIGN_IN_REQUIRED", "ACCOUNT_SIGNED_OUT", "ACCOUNT_TOKEN_INVALID":
            String(localized: "DeepSeek 账号需要重新登录。到探索 › 模型设置登录后再试。")
        default:
            String(localized: "运行出错了（\(code ?? "?")）。")
        }
    }
}

/// A rounded card above the composer.
struct BotCard<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) { content }
            .cardShell()
    }
}

/// A question the Bot asked (ds-bot's `ask_user`): its options as buttons. Every new question
/// opens expanded; tapping the title folds it to one line, so the chat above can be read first.
private struct BotQuestionCard: View {
    @EnvironmentObject private var app: AppModel
    let bot: BotInfo
    let question: JSON
    @State private var collapsed = false
    @State private var picked: Set<String> = []
    @State private var custom = ""
    @State private var sending = false

    private var options: [String] { question["options"].array.compactMap { $0["label"].string ?? $0.string } }

    var body: some View {
        let title = question["question"].string ?? ""
        BotCard {
            Button {
                collapsed.toggle()
            } label: {
                HStack(spacing: 8) {
                    if collapsed {
                        Text("等你回答：\(title)").lineLimit(1)
                    } else {
                        Text(title).multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: collapsed ? "chevron.down" : "chevron.up")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Palette.secondary)
                        .accessibilityHidden(true)
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Palette.ink)
                .hitTarget()
            }
            .buttonStyle(.plain)
            .accessibilityValue(collapsed ? Text("已收起") : Text("已展开"))
            .accessibilityHint(collapsed ? "展开问题详情" : "收起问题详情")
            if !collapsed { answerFields }
        }
    }

    @ViewBuilder private var answerFields: some View {
        let multi = question["multiSelect"].bool ?? false
        let allowsCustom = question["allowCustom"].bool == true
        let typed = custom.trimmingCharacters(in: .whitespacesAndNewlines)
        if let detail = question["detail"].string, !detail.isEmpty {
            Text(detail).font(.footnote).foregroundStyle(Palette.secondary)
        }
        // The turn came from a chat app, but ds-bot could not ask there (`imWithheld`): only here can it be answered.
        if let withheld = question["imWithheld"].nonNull {
            let platform = withheld["platform"].string.map { IMPlatform.name($0) } ?? String(localized: "聊天软件")
            Text("这个问题没有发到\(platform)，请在这里回答").font(.footnote).foregroundStyle(Palette.secondary)
        }
        VStack(alignment: .leading, spacing: 8) {
            ForEach(options, id: \.self) { label in
                Button {
                    if multi {
                        if picked.contains(label) { picked.remove(label) } else { picked.insert(label) }
                        Haptics.select()
                    } else {
                        answer([label])
                    }
                } label: {
                    HStack(spacing: 8) {
                        if multi { Image(systemName: picked.contains(label) ? "checkmark.square.fill" : "square") }
                        Text(label).multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                    }
                    .font(.subheadline)
                    .foregroundStyle(Palette.ink)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 40)
                    .background(Palette.background, in: Capsule())
                    .overlay(Capsule().strokeBorder(Palette.stroke))
                }
                .buttonStyle(.plain)
                .disabled(sending)
            }
        }
        if allowsCustom {
            TextField("也可以自己写", text: $custom, axis: .vertical).lineLimit(1...4)
                .font(.subheadline)
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(Palette.background, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Palette.stroke))
        }
        HStack(spacing: 8) {
            if multi || allowsCustom {
                Button("提交") { answer(multi ? Array(picked) : []) }
                    .buttonStyle(.capsule(height: 36, fill: false))
                    .disabled((picked.isEmpty && typed.isEmpty) || (!multi && typed.isEmpty) || sending)
            }
            Button("先不回答") { Task { await app.botTeam.dismiss(question, of: bot) } }
                .buttonStyle(.capsule(.outline, height: 36, fill: false))
        }
    }

    private func answer(_ selected: [String]) {
        sending = true
        Haptics.tap()
        Task {
            _ = await app.botTeam.answer(question, of: bot, selected: selected, custom: custom.trimmingCharacters(in: .whitespacesAndNewlines))
            sending = false
        }
    }
}

/// A Bot holds its greeting until it has a model.
private struct BotModelPicker: View {
    @EnvironmentObject private var app: AppModel
    let bot: BotInfo
    @State private var saving = false

    var body: some View {
        let models = app.botTeam.models
        BotCard {
            Text("\(bot.name)还没有模型，选一个它就会开口").font(.subheadline.weight(.semibold))
            if models.isEmpty {
                Text(app.fishPocket.available
                    ? "还没有可用的模型。登录 Fish Pocket 或 DeepSeek 账号。"
                    : "还没有可用的模型。登录 DeepSeek 账号。")
                    .font(.footnote).foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                // Only the two sign-ins, Fish Pocket first; an API key is added in settings, not offered
                // here. A longer translation shrinks to stay on the one line of its capsule.
                VStack(alignment: .leading, spacing: 10) {
                    if app.fishPocket.available {
                        Button("登录 Fish Pocket") { app.requestCredentials(.fishPocket) }
                            .buttonStyle(.capsule(.primary, height: 40))
                    }
                    Button("登录 DeepSeek") { app.requestCredentials(.signIn) }
                        .buttonStyle(.capsule(app.fishPocket.available ? .outline : .primary, height: 40))
                }
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.top, 2)
            }
            ForEach(models.compactMap { model in model["ref"].string.map { ($0, model["name"].string ?? $0) } }, id: \.0) { ref, name in
                Button {
                    saving = true
                    Haptics.tap()
                    Task {
                        // Onto a line that is not Fish Pocket (mainland edition), as in the model list.
                        let line = String(ref.split(separator: "/", maxSplits: 1).first ?? "")
                        guard await LineNotice.confirmSwitch(from: nil, to: line, name: ComposerContext.providerName(line, nil)) else {
                            saving = false
                            return
                        }
                        if await app.perform({ try await app.botTeam.call("update-bot", ["id": .string(bot.id), "model": .string(ref)]) }) {
                            await app.botTeam.refreshState()
                        }
                        saving = false
                    }
                } label: {
                    HStack {
                        Text(name)
                        Spacer()
                        if ref == app.botTeam.team["defaultModel"].string { Text("默认").font(.caption).foregroundStyle(Palette.secondary) }
                    }
                    .font(.subheadline)
                    .foregroundStyle(Palette.ink)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 40)
                    .background(Palette.background, in: Capsule())
                    .overlay(Capsule().strokeBorder(Palette.stroke))
                }
                .buttonStyle(.plain)
                .disabled(saving)
            }
        }
        // Signing in or adding a key anywhere brings the models here.
        .task(id: "\(app.revision("llm/adapters-updated", "llm/models-updated", "credentials/reference-updated", "credentials/record-updated"))-\(app.account.signedIn)-\(app.fishPocket.signedIn)") {
            if models.isEmpty { await app.botTeam.refreshState() }
        }
    }
}

/// The chat's menu in the bar: what the chat can do beyond sending a message. A Bot's starts with
/// its model and level, which open the same model list as a conversation's.
struct BotChatMenu: View {
    @EnvironmentObject private var app: AppModel
    @State private var choosingModel = false
    /// The earlier parts of a chat whose current part was started clean, in a sheet.
    @State private var earlierOf: String?
    let target: BotComposer
    @ObservedObject var model: SessionModel
    /// The conversation's tools, for a chat that has them.
    var tools: BotChatTools?

    var body: some View {
        let team = app.botTeam
        Menu {
            if let tools {
                // The browser has a line of its own besides the workbench's tab: it opens full screen, the page alone.
                Section {
                    if let toggleWorkbench = tools.toggleWorkbench {
                        Button(action: toggleWorkbench) { Label("工作台", systemImage: "apple.terminal") }
                    }
                    // A group chat's says how many members' browsers it switches between; a menu
                    // takes a second line only from a second Text set out plainly.
                    if case .room(let id) = target, case let used = GroupBrowsers.list(roomId: id, in: app).filter({ $0.owner != .group }).count, used > 0 {
                        Button(action: tools.openBrowser) {
                            Text("浏览器")
                            Text("\(used) 位成员用过")
                            Image(systemName: "globe")
                        }
                    } else {
                        Button(action: tools.openBrowser) { Label("浏览器", systemImage: "globe") }
                    }
                }
            }
            switch target {
            case .bot(let id):
                if let bot = team.bot(id) {
                    Button { choosingModel = true } label: {
                        Text("模型")
                        Text(team.modelName(bot.model).map { name in [name, team.effortName(of: bot)].compactMap { $0 }.joined(separator: " · ") } ?? String(localized: "未选择"))
                        Image(systemName: "cpu")
                    }
                    Button { team.sideChatRequest = id } label: { Label("旁支提问", systemImage: "arrow.triangle.branch") }
                    // ds-bot's `/new-part` (0.4.7): a clean part of its own chat; the earlier
                    // messages stay above and in its search. Not while it is answering.
                    Button {
                        Task {
                            guard await team.run("new-part", ["botId": .string(id), "sessionId": .string(bot.sessionId), "manual": true, "clean": true]) else { return }
                            app.showToast(String(localized: "已开始新的一段，之前的对话在菜单的「更早的消息」里"))
                        }
                    } label: {
                        Text("开始新的一段")
                        Text("之前的对话还在，菜单里的「更早的消息」和搜索都找得到")
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(bot.waiting || team.isWorking(id))
                    // A clean part draws nothing of the earlier ones above it (ds-bot's web).
                    if bot.followsCleanPart {
                        Button { earlierOf = bot.sessionId } label: { Label("更早的消息", systemImage: "clock.arrow.circlepath") }
                    }
                    Button { BotAutoRead.shared.toggle(bot.sessionId, team: team) } label: {
                        Label(BotAutoRead.shared.isOn(bot.sessionId) ? "停止自动朗读" : "自动朗读回复", systemImage: BotAutoRead.shared.isOn(bot.sessionId) ? "speaker.slash" : "speaker.wave.2")
                    }
                    let text = model.markdown(title: bot.name, team: team, botName: bot.name, hidden: team.hiddenTurns(of: bot))
                    Button { presentShareSheet(MarkdownFile(name: bot.name, text: text).shareItems) } label: {
                        Label("导出为 Markdown", systemImage: "arrow.down.doc")
                    }
                    Button { copyToPasteboard(text); app.showToast(String(localized: "已复制")) } label: {
                        Label("复制整段对话", systemImage: "doc.on.doc")
                    }
                }
            case .room(let id):
                if let room = team.room(id) {
                    let title = team.name(of: room)
                    if room.followsCleanPart {
                        Button { earlierOf = room.sessionId } label: { Label("更早的消息", systemImage: "clock.arrow.circlepath") }
                    }
                    Button { presentShareSheet(MarkdownFile(name: title, text: model.markdown(title: title, team: team, botName: nil)).shareItems) } label: {
                        Label("导出为 Markdown", systemImage: "arrow.down.doc")
                    }
                    Button { copyToPasteboard(model.markdown(title: title, team: team, botName: nil)); app.showToast(String(localized: "已复制")) } label: {
                        Label("复制整段对话", systemImage: "doc.on.doc")
                    }
                }
            }
        } label: {
            Image(systemName: "ellipsis")
        }
        .accessibilityLabel("更多操作")
        .sheet(isPresented: $choosingModel) {
            if case .bot(let id) = target { CatalogModelSheet(target: .bot(id)) }
        }
        .sheet(item: Binding(get: { earlierOf.map(EarlierSheet.init) }, set: { earlierOf = $0?.id })) { sheet in
            BotEarlierPartsSheet(sessionId: sheet.id)
        }
    }
}

/// The chat whose earlier parts the menu opens.
private struct EarlierSheet: Identifiable {
    let id: String
}
