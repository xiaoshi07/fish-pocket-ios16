import SwiftUI

/// A group round: what each member said, under its name and mark, with the lines in
/// between that say what else happened (someone stopped, did not answer, waits for the user).
struct RoomRelayView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.botTimeline) private var timeline
    let relay: RoomRelay
    let running: Bool

    /// A member's messages in a row read as one block under its name.
    private struct Block: Identifiable {
        let id: Int
        let reply: JSON
        var texts: [String]
    }

    private static func stack(_ replies: [JSON]) -> [Block] {
        var blocks: [Block] = []
        for (index, reply) in replies.enumerated() {
            let plain = reply["kind"].isNull
            let text = reply["text"].string ?? ""
            if plain, let last = blocks.last, last.reply["kind"].isNull, last.reply["botId"] == reply["botId"] {
                blocks[blocks.count - 1].texts.append(text)
            } else {
                blocks.append(Block(id: index, reply: reply, texts: plain ? (reply["texts"].array.compactMap(\.string).isEmpty ? [text] : reply["texts"].array.compactMap(\.string)) : []))
            }
        }
        return blocks
    }

    var body: some View {
        let team = app.botTeam
        // ds-bot 0.3.8 settles the call at once and keeps the round's rows in the group's book.
        let book = relay.range == nil ? nil : team.relayRows[relay.call.id]
        // An older round's replies come from its progress until it settles, one as each member speaks.
        let live = relay.range != nil || relay.settled ? nil : team.round(relay.call.id)
        let replies = live?["replies"].array ?? team.replies(of: relay)
        let speaking = (book?["speaking"].array ?? live?["speaking"].array ?? []).compactMap { $0.string.flatMap(team.bot) }
        let working = book.map { $0["active"].bool == true } ?? (running && !relay.settled)
        // A round nobody spoke in (a notice the group took in) draws nothing, as an older empty one.
        let roomId = timeline?.sessionId
        let refused = roomId.map { id in replies.contains { $0["kind"].isNull && team.refusedLine($0, roomId: id) } } ?? false
        if !team.rowsEmpty(relay) {
            rows(replies, speaking: speaking, working: working, animated: live != nil || working)
                // The refusals are in the members' own Sessions: read them as the round's lines change.
                .task(id: replies.count) {
                    if let roomId, !replies.isEmpty { await team.loadModerationMarks(roomId: roomId) }
                }
                .dshOnChangeInitial(of: refused) { _ in if refused { team.markModerated(relay: relay.call.id) } }
                // A closed round's rows do not change. The open one is read again on every team
                // revision, and every second while its members work.
                .task(id: relay.range == nil ? nil : team.team["revision"].double) {
                    guard relay.range != nil, let roomId = timeline?.sessionId, team.relayRows[relay.call.id]?["open"].bool != false else { return }
                    repeat {
                        await team.loadRows(of: relay, roomId: roomId)
                        try? await Task.sleep(for: .seconds(1))
                    } while !Task.isCancelled && team.relayRows[relay.call.id]?["active"].bool == true
                }
        }
    }

    private func rows(_ replies: [JSON], speaking: [BotInfo], working: Bool, animated: Bool) -> some View {
        let team = app.botTeam
        return VStack(alignment: .leading, spacing: 16) {
            ForEach(Self.stack(replies)) { block in
                let reply = block.reply
                let bot = reply["botId"].string.flatMap(team.bot)
                switch reply["kind"].string {
                case nil where timeline.map { team.refusedLine(reply, roomId: $0.sessionId) } == true:
                    // The member's answer was the Fish Pocket service's refusal of the user's message.
                    ModeratedNotice(name: bot?.name ?? reply["name"].string ?? "?")
                case nil:
                    RoomMessage(bot: bot, name: bot?.name ?? reply["name"].string ?? "?", texts: block.texts,
                                reactionKey: timeline.map { BotReactions.key(session: $0.sessionId, call: relay.call.id, index: block.id) })
                        .transition(.asymmetric(insertion: .offset(y: 14).combined(with: .opacity), removal: .identity))
                case "user":
                    // What the user added while the round ran.
                    VStack(alignment: .trailing, spacing: 4) {
                        QuotedText(text: reply["text"].string ?? "").font(.callout)
                            .padding(.horizontal, 16).padding(.vertical, 10)
                            .userBubble()
                        if let via = reply["via"].string {
                            Label("来自\(IMPlatform.name(via))", systemImage: "arrow.down.left.circle").font(.caption2).foregroundStyle(Palette.faint)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.leading, 60)
                default:
                    if let line = Self.event(reply, name: bot?.name ?? reply["name"].string ?? String(localized: "有个 Bot")) {
                        RoomEventLine(symbol: line.symbol, text: line.text, tone: line.failed ? Palette.removed : Palette.secondary, bot: bot,
                                      detail: reply["kind"].string == "failed" ? Self.failureDetail(reply) : nil)
                    }
                }
            }
            if relay.broken && replies.isEmpty {
                Text("这一轮的回复显示不出来").font(.footnote).foregroundStyle(Palette.secondary)
            }
            if working {
                if speaking.isEmpty {
                    BotShimmer(text: String(localized: "成员正在发言…")).frame(minHeight: 28)
                }
                ForEach(speaking) { member in BotSpeakingLine(bot: member).transition(.scale(scale: 0.6, anchor: .leading).combined(with: .opacity)) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // While the round runs, a reply rises in where its member was typing.
        .animation(animated ? .spring(response: 0.4, dampingFraction: 0.8) : nil, value: replies.count)
        .animation(animated ? .spring(response: 0.4, dampingFraction: 0.8) : nil, value: speaking.map(\.id))
    }

    /// What a reply that is not a message says (ds-bot's group round kinds).
    private static func event(_ reply: JSON, name: String) -> (symbol: String, text: String, failed: Bool)? {
        switch reply["kind"].string {
        case "failed":
            let code = reply["code"].string, status = reply["status"].int
            let reason = failure(code: code, status: status, text: reply["text"].string)
            return ("exclamationmark.triangle", String(localized: "\(name)停下了：\(reason)。\(failureHint(code))"), true)
        case "lookup":
            let text = reply["text"].string ?? ""
            return ("magnifyingglass", text.isEmpty ? String(localized: "\(name)翻了翻自己的聊天记录") : String(localized: "\(name)在自己的聊天记录里查了「\(text)」"), false)
        case "missed":
            return ("clock.badge.exclamationmark", String(localized: "\(name)没有及时回复"), false)
        case "admin-passed":
            return ("person.crop.circle.badge.questionmark", String(localized: "\(name)没有回答，也没有点名别人。用 @名字 直接叫某个成员"), false)
        case "paused":
            let names = ([name] + reply["names"].array.compactMap(\.string)).joined(separator: String(localized: "、"))
            return ("pause.circle", reply["idle"].bool == true
                    ? String(localized: "\(names)来回说了 \(reply["count"].int ?? 0) 轮没有进展，先停下了。在这里说句话让它们继续")
                    : String(localized: "Bot 之间接力了 \(reply["count"].int ?? 0) 次，先停下了"), false)
        case "resumed": return ("arrow.clockwise", String(localized: "\(name)的工作被重启打断，已经接着做了"), false)
        case "cut": return ("xmark.circle", String(localized: "\(name)的工作又被重启打断，停下了"), false)
        case "approval": return ("hand.raised", String(localized: "\(name)停下来等你批准"), false)
        case "working": return ("play.circle", String(localized: "\(name)开始做了"), false)
        case "folder": return ("folder", reply["text"].string ?? "", false)
        case "stopped": return ("stop.circle", String(localized: "你让\(name)停下了"), false)
        case "done": return ("checkmark.circle", String(localized: "\(name)做完了"), false)
        case "goal": return ("flag", reply["text"].string ?? String(localized: "群目标有了进展"), false)
        default: return nil
        }
    }

    /// Why a member's turn failed, as ds-bot's `failureLabelWithStatus` (0.4.7) says it: the
    /// words for a code it knows, else the provider's own reason, then the HTTP status. A
    /// rejected key never shows the provider's message, which may echo the key.
    static func failure(code: String?, status: Int? = nil, text: String?) -> String {
        let base: String
        if authLike(code, status) {
            base = String(localized: "模型的 API Key 缺失或无效")
        } else if let known = known(code) {
            base = known
        } else if let reason = providerReason(text, code: code, status: status) {
            base = reason
        } else {
            base = text.flatMap { $0.isEmpty ? nil : String($0.prefix(120)) } ?? String(localized: "运行出错了（\(code ?? "?")）")
        }
        guard let status, !base.contains("(\(status))") else { return base }
        return "\(base) (\(status))"
    }

    /// What to do about it, as ds-bot's `groupFailureHint` (0.4.7) suggests.
    static func failureHint(_ code: String?) -> String {
        switch code {
        case "MISSING_CREDENTIAL", "INVALID_CREDENTIAL", "AUTH": String(localized: "检查它所用模型的 API Key。")
        case "ACCOUNT_SIGN_IN_REQUIRED", "ACCOUNT_SIGNED_OUT", "ACCOUNT_TOKEN_INVALID": String(localized: "重新登录 DeepSeek 账号。")
        case "QUOTA", "ACCOUNT_QUOTA", "LOCAL_AGENT_QUOTA": String(localized: "充值，或者给它换个模型。")
        case "CONTEXT_WINDOW_EXCEEDED": String(localized: "给它换个上下文更大的模型，或者开始新的一段。")
        case "REQUEST_TOO_LARGE": String(localized: "少发一些内容，或者给它换个模型。")
        case "TOOL_HISTORY_INVALID", "INVALID_REPLAY_STATE": String(localized: "让它开始新的一段再继续。")
        case "INPUT_CONTENT_BLOCKED", "CONTENT_POLICY", "CONTENT_REFUSED": String(localized: "换个说法，或者让它开始干净的新一段。")
        case "UNKNOWN_MODEL", "MODEL_UNSUPPORTED", "NO_ADAPTER", "UNSUPPORTED_CONTENT", "UNSUPPORTED_OPTION",
             "UNSUPPORTED_REASONING_EFFORT", "INVALID_CONFIG", "LOCAL_AGENT_MODEL": String(localized: "在 Bot 设置里给它换个模型。")
        case "RATE_LIMIT", "LOCAL_AGENT_BUSY": String(localized: "等一会儿，再让它继续。")
        case "TIMEOUT", "TRANSPORT", "SERVER", "STREAM_CLOSED", "EMPTY_RESPONSE", "MALFORMED_RESPONSE",
             "INTERRUPTED", "LOCAL_AGENT_EXIT", "LOCAL_AGENT_ERROR": String(localized: "让它继续，或者给它换个模型。")
        default: String(localized: "给它换个模型，或者让它继续。")
        }
    }

    /// The provider's own reason under the line, for the codes where it says more than the
    /// words above (ds-bot's `shouldShowProviderReason`); none when the line already says it.
    static func failureDetail(_ reply: JSON) -> String? {
        let code = reply["code"].string, status = reply["status"].int
        if authLike(code, status) { return nil }
        if let code, !code.isEmpty, known(code) != nil, !detailBearing.contains(code), !code.hasPrefix("HTTP_") { return nil }
        guard let reason = providerReason(reply["text"].string, code: code, status: status),
              reason != failure(code: code, status: status, text: reply["text"].string),
              reason != failure(code: code, text: reply["text"].string) else { return nil }
        return reason
    }

    /// The codes whose provider message explains more than their words do.
    private static let detailBearing: Set<String> = [
        "INVALID_REQUEST", "BAD_REQUEST", "PI_AI_ERROR", "UNKNOWN", "SERVER", "UNSUPPORTED_CONTENT", "UNSUPPORTED_OPTION",
        "UNSUPPORTED_REASONING_EFFORT", "INVALID_CONFIG", "INVALID_REPLAY_STATE", "LOCAL_AGENT_ERROR", "LOCAL_AGENT_EXIT",
        "LOCAL_AGENT_MODEL", "LOCAL_AGENT_MODE", "COORDINATION", "SESSION", "SESSION_RESET",
    ]

    /// A rejected key, by code or status: the provider's message may echo it.
    private static func authLike(_ code: String?, _ status: Int?) -> Bool {
        if code == "AUTH" || code == "HTTP_401" || code == "HTTP_403" { return true }
        if code == "CONTENT_POLICY" || code == "CONTENT_REFUSED" { return false }
        return status == 401 || status == 403
    }

    /// The words for a code a person can do something about.
    private static func known(_ code: String?) -> String? {
        switch code {
        case "MISSING_CREDENTIAL", "INVALID_CREDENTIAL", "AUTH": String(localized: "模型的 API Key 缺失或无效")
        case "QUOTA", "ACCOUNT_QUOTA": String(localized: "模型的额度用完了")
        case "ACCOUNT_SIGN_IN_REQUIRED", "ACCOUNT_SIGNED_OUT", "ACCOUNT_TOKEN_INVALID": String(localized: "DeepSeek 账号需要重新登录")
        case "RATE_LIMIT", "RATE_LIMITED": String(localized: "请求太频繁")
        case "NETWORK", "TIMEOUT", "TRANSPORT": String(localized: "网络不通")
        case "CONTENT_POLICY": String(localized: "模型服务拦下了这次的内容")
        case "CONTENT_REFUSED": String(localized: "内容没有通过 DeepSeek 的安全审核")
        case "INPUT_CONTENT_BLOCKED": String(localized: "模型服务拦下了这次的输入")
        case "CONTEXT_WINDOW_EXCEEDED": String(localized: "对话太长，模型的上下文装不下了")
        case "REQUEST_TOO_LARGE": String(localized: "请求太大，模型服务不收")
        case "TOOL_HISTORY_INVALID": String(localized: "对话历史里有一次没完成的工具调用")
        case "INVALID_REPLAY_STATE": String(localized: "对话历史没法重新读出来")
        case "UNKNOWN_MODEL": String(localized: "这个模型用不了或者找不到了")
        case "MODEL_UNSUPPORTED": String(localized: "这种连接方式不支持这个模型")
        case "UNSUPPORTED_CONTENT": String(localized: "这个模型不支持消息里的部分内容")
        case "UNSUPPORTED_OPTION": String(localized: "这个模型不支持某项请求设置")
        case "UNSUPPORTED_REASONING_EFFORT": String(localized: "这个模型不支持选的思考强度")
        case "INVALID_CONFIG": String(localized: "模型的配置有问题")
        case "INVALID_REQUEST", "BAD_REQUEST": String(localized: "模型服务拒绝了这次请求")
        case "SERVER": String(localized: "模型服务出错了")
        case "EMPTY_RESPONSE": String(localized: "模型回了一条空回复")
        case "STREAM_CLOSED": String(localized: "模型还没说完连接就断了")
        case "MALFORMED_RESPONSE": String(localized: "模型的回复读不出来")
        case "INTERRUPTED": String(localized: "引擎在这一轮结束前停了")
        case "NO_ADAPTER": String(localized: "它设置的模型服务已经不在了")
        case "MODEL_SWITCH_COMPACTION_FAILED": String(localized: "换模型时没能压缩对话")
        case "TURN_PAUSED_LOOP": String(localized: "工具调用一直失败或在重复，先停下了")
        case "TURN_PAUSED_SWITCH_LIMIT": String(localized: "连着换了好几段对话，先暂停了")
        case "COORDINATION": String(localized: "团队协作服务出错了")
        case "SESSION": String(localized: "它在群里的对话打不开")
        case "SESSION_RESET": String(localized: "它在群里的对话打不开，下次会开一段新的")
        default: nil
        }
    }

    /// A short reason out of a provider's raw error, as ds-bot's `extractProviderReason` finds
    /// it: past the code and status prefixes, inside a JSON body or an HTML error page. None for
    /// a rejected key or a message that only repeats the status.
    static func providerReason(_ raw: String?, code: String?, status: Int?) -> String? {
        guard !authLike(code, status), var text = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        func strip(_ pattern: String, options: NSString.CompareOptions = .regularExpression) {
            if let range = text.range(of: pattern, options: options) { text.removeSubrange(range) }
        }
        strip(#"^[A-Z][A-Z0-9_]{2,}(?:\s+\d{3})?\s*:\s*"#)
        strip(#"^(?:(?:HTTP\s*)?\d{3})(?::\s*|\s+)"#, options: [.regularExpression, .caseInsensitive])
        strip(#"^(?:BadRequestError|APIError|LlmError|Error)\s*:\s*"#, options: [.regularExpression, .caseInsensitive])
        text = text.trimmingCharacters(in: .whitespaces)
        if let start = text.firstIndex(where: { $0 == "{" || $0 == "[" }),
           start == text.startIndex || text[text.index(before: start)].isWhitespace || text[text.index(before: start)] == ":" {
            let candidate = String(text[start...])
            if let data = candidate.data(using: .utf8), let parsed = try? JSONSerialization.jsonObject(with: data), let picked = pick(parsed, depth: 0) {
                text = picked
            } else if let match = candidate.range(of: #""(?:message|msg|detail)"\s*:\s*"((?:[^"\\]|\\.)+)""#, options: .regularExpression) {
                let field = String(candidate[match])
                if let colon = field.range(of: #":\s*""#, options: .regularExpression) {
                    text = String(field[colon.upperBound...].dropLast())
                }
            }
        }
        if text.range(of: #"^\s*<(?:!doctype|html|head|body)\b"#, options: [.regularExpression, .caseInsensitive]) != nil {
            if let open = text.range(of: #"<title[^>]*>"#, options: [.regularExpression, .caseInsensitive]),
               let close = text.range(of: "</title>", options: .caseInsensitive, range: open.upperBound..<text.endIndex) {
                text = String(text[open.upperBound..<close.lowerBound]).trimmingCharacters(in: .whitespaces)
            } else {
                text = text.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
            }
        }
        strip(#"\s*[(\[]\s*(?:request[-_ ]?id|x-request-id)\s*[:=]\s*[^\])]+[)\]]\s*$"#, options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        let noise = #"^(?:(?:http\s*)?\d{3}(?:\s*[:\-–]\s*|\s+)?)?(?:bad request|invalid request|payload too large|request entity too large|content too large|internal server error|bad gateway|service unavailable|gateway timeout|forbidden|unauthorized|not found|too many requests|status code(?:\s*\(no body\))?|request failed|the model call failed|unknown error|error)\.?$"#
        if text.isEmpty || text.range(of: noise, options: [.regularExpression, .caseInsensitive]) != nil
            || text.range(of: #"^\d{3}\s+status\s+code\b(?:\s*\(no body\))?$"#, options: [.regularExpression, .caseInsensitive]) != nil {
            return nil
        }
        return text.count > 180 ? String(text.prefix(179)).trimmingCharacters(in: .whitespaces) + "…" : text
    }

    private static func pick(_ value: Any, depth: Int) -> String? {
        guard depth <= 4 else { return nil }
        if let text = value as? String { let trimmed = text.trimmingCharacters(in: .whitespaces); return trimmed.isEmpty ? nil : trimmed }
        if let list = value as? [Any] { return list.lazy.compactMap { pick($0, depth: depth + 1) }.first }
        guard let object = value as? [String: Any] else { return nil }
        if let nested = object["error"].flatMap({ pick($0, depth: depth + 1) }) { return nested }
        if let errors = object["errors"] as? [Any], let nested = pick(errors, depth: depth + 1) { return nested }
        for key in ["message", "msg", "detail", "error_description", "reason"] {
            if let text = (object[key] as? String)?.trimmingCharacters(in: .whitespaces), !text.isEmpty { return text }
        }
        if let code = (object["code"] as? String)?.trimmingCharacters(in: .whitespaces), !code.isEmpty, code.lowercased() != "invalid_request_error" { return code }
        if let type = (object["type"] as? String)?.trimmingCharacters(in: .whitespaces), !type.isEmpty, !["error", "invalid_request_error"].contains(type.lowercased()) { return type }
        return nil
    }
}

/// A line of a group round that is not a message.
struct RoomEventLine: View {
    let symbol: String
    let text: String
    var tone: Color = Palette.secondary
    var bot: BotInfo?
    /// The provider's own words under a failure, set out as they came.
    var detail: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol).font(.footnote).foregroundStyle(tone).frame(width: 18)
            VStack(alignment: .leading, spacing: 3) {
                Text(text).font(.footnote).foregroundStyle(tone).fixedSize(horizontal: false, vertical: true)
                if let detail {
                    Text(verbatim: detail).font(.caption.monospaced()).foregroundStyle(Palette.secondary)
                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, 2)
    }
}

/// One member's message in a group: its mark opens its own chat; a long press has the same
/// actions a reply has in a Bot's own chat.
struct RoomMessage: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.conversationActions) private var actions
    let bot: BotInfo?
    let name: String
    let texts: [String]
    var reactionKey: String?
    /// A post that came as a file with only its start: the file and the whole length.
    var file: JSON?
    var length: Int?
    @State private var whole: String?
    @State private var loading = false

    private var text: String { whole ?? texts.map(BotEarlierParts.withoutLongNote).joined(separator: "\n\n") }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Button {
                guard let bot else { return }
                Haptics.tap()
                app.botTeam.openRequest = BotOpenRequest(route: .bot(bot.id), push: true)
            } label: { BotAvatar(bot: bot, name: name, size: 28) }
                .buttonStyle(.plain)
                .disabled(bot == nil)
                .accessibilityLabel("打开\(name)的私聊")
            VStack(alignment: .leading, spacing: 6) {
                Text(name).font(.caption.weight(.semibold)).foregroundStyle(Palette.secondary)
                if let whole {
                    MarkdownView(text: whole)
                } else {
                    ForEach(Array(texts.enumerated()), id: \.offset) { _, text in MarkdownView(text: BotEarlierParts.withoutLongNote(text)) }
                }
                if let file, whole == nil {
                    Button {
                        loading = true
                        Task {
                            if let value = try? await app.botTeam.call("file-text", ["file": file]), let read = value["text"].string {
                                whole = value["whole"].bool == false ? read + "\n\n…" : read
                            } else {
                                app.showToast(String(localized: "这条消息读不出完整内容"), tone: .warning)
                            }
                            loading = false
                        }
                    } label: {
                        HStack(spacing: 6) {
                            if loading { ProgressView().controlSize(.mini) }
                            Text(length.map { String(localized: "展开全部（\($0) 字）") } ?? String(localized: "展开全部"))
                        }
                        .font(.footnote)
                    }
                    .disabled(loading)
                }
                if let reactionKey { BotReactionChip(key: reactionKey) }
            }
            // The column is as tall as its messages need. The row places it at the row's own height, and
            // a stack held to a height shares it out from its least flexible part up, each an even share
            // of what is left: a message of two short paragraphs (little to give, but taller than its
            // share) came out as one line and an ellipsis, a line left blank under it (iPhone Duo's outer
            // screen), while the longer messages after it did not use theirs.
            .fixedSize(horizontal: false, vertical: true)
        }
        .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 16, style: .continuous))
        .contextMenu {
            if let reactionKey { BotReactionMenu(key: reactionKey) }
            Button { copyToPasteboard(text) } label: { Label("复制", systemImage: "doc.on.doc") }
            Button { actions.present(.text(text, markdown: true)) } label: { Label("选择文本", systemImage: "selection.pin.in.out") }
            if let quote = actions.quote {
                Button { quote(text) } label: { Label("引用", systemImage: "quote.opening") }
            }
            Button { presentShareSheet([text]) } label: { Label("分享", systemImage: "square.and.arrow.up") }
            Button { presentShareSheet(MarkdownFile(name: name, text: text).shareItems) } label: { Label("存为 Markdown 文件", systemImage: "arrow.down.doc") }
            Button { ReadAloud.shared.toggle(text, owner: bot.map { .bot($0.id) }) } label: {
                ReadAloud.shared.speaking ? Label("停止朗读", systemImage: "speaker.slash") : Label("朗读", systemImage: "speaker.wave.2")
            }
            if let bot {
                Button { app.botTeam.openRequest = BotOpenRequest(route: .bot(bot.id), push: true) } label: { Label("打开\(bot.name)的私聊", systemImage: "bubble.left") }
            }
            ContentReportButton { ContentReports.Subject(kind: .group, text: text) }
        }
    }
}

/// A Bot's post into the group from outside a round (it was asked to post, or reports back).
struct RoomPostView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.botTimeline) private var timeline
    let trigger: TurnTrigger

    var body: some View {
        let bot = trigger.senderId.flatMap(app.botTeam.bot)
        RoomMessage(bot: bot, name: bot?.name ?? trigger.senderName ?? String(localized: "有个 Bot"),
                    texts: [Self.withoutHeader(trigger.body)],
                    reactionKey: timeline.map { BotReactions.key(session: $0.sessionId, call: "post", index: trigger.seq) },
                    file: trigger.file, length: trigger.length)
    }

    /// A delivered message starts with a bracketed line saying who it is from.
    static func withoutHeader(_ text: String) -> String {
        guard text.hasPrefix("["), let match = text.firstMatch(of: #/^\[(Message from|Reply from|Group chat|Group post from|Bot team setup|Handoff · part|Secret card)[^\r\n]*\]\r?\n/#) else { return text }
        return String(text[match.range.upperBound...])
    }
}
