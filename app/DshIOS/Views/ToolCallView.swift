import SwiftUI

/// A tool call row: icon and one line of what it did, 44 pt tall. Tap for the sheet with its
/// command, output and card, built from `tool/result.meta` (C-56…C-79); press for the copies.
struct ToolCallView: View {
    let call: ToolCall
    let live: Bool
    @Environment(\.fileLinkScope) private var scope
    @Environment(\.sessionModel) private var model
    @Environment(\.conversationActions) private var actions
    @Environment(\.openURL) private var openURL

    var body: some View {
        let row = ToolPresentation(call: call, live: live, cwd: scope?.root)
        let ask = call.displayName == "ask_user_question" ? AskStatus(call: call, model: model) : nil
        let state = ask?.state ?? row.state
        let outcome = row.outcome(state)
        HStack(spacing: 8) {
            Button {
                actions.present(.tool(call))
            } label: {
                WorkRowLabel(
                    systemImage: ToolStyle.icon(for: call.name),
                    text: line(row, ask: ask, outcome: outcome),
                    truncation: row.showsPath ? .middle : .tail,
                    tint: ask == nil ? row.tint(state) : state == .error ? Palette.removed : state == .stopped ? Palette.waiting : Palette.secondary,
                    outcome: outcome,
                    busy: state == .preparing || state == .running
                )
            }
            .buttonStyle(.plain)
            .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contextMenu { menu(row) }
            if call.displayName == "browser" {
                // What the agent did in the browser is easier to see than to read about.
                Button { actions.openBrowser() } label: {
                    Text("查看")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Palette.ink)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 30)
                        .overlay(Capsule().strokeBorder(Palette.stroke))
                        .hitTarget()
                }
                .buttonStyle(.plain)
            }
            if ask?.answerable == true {
                Button { actions.revealQuestion(call.id) } label: {
                    Text("回答")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Palette.ink)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 30)
                        .overlay(Capsule().strokeBorder(Palette.stroke))
                        .hitTarget()
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func line(_ row: ToolPresentation, ask: AskStatus?, outcome: String?) -> String {
        guard let ask else { return outcome == nil ? row.line : row.subjectOrTitle }
        return outcome == nil ? "\(row.title) \(ask.summary)" : row.title
    }

    @ViewBuilder
    private func menu(_ row: ToolPresentation) -> some View {
        ForEach(row.copies) { copy in
            Button { copyToPasteboard(copy.text) } label: { Label(copy.title, systemImage: copy.systemImage) }
        }
        if let path = row.filePath, scope != nil, let url = LinkTarget.fileURL(path, line: call.arguments["offset"].int) {
            Button { openURL(url) } label: { Label("打开文件", systemImage: "doc.text.magnifyingglass") }
        }
    }
}

/// A line of the turn's work: icon, one line of words, how it ended, and the chevron of
/// something that opens. Tool calls and reasoning look the same.
struct WorkRowLabel: View {
    let systemImage: String
    let text: String
    var truncation: Text.TruncationMode = .tail
    var tint: Color = Palette.secondary
    var outcome: String?
    var busy = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: systemImage).frame(width: 20).foregroundStyle(tint)
            Text(text).foregroundStyle(Palette.secondary).lineLimit(1).truncationMode(truncation)
            Spacer(minLength: 0)
            if let outcome { Text(outcome).font(.footnote.weight(.medium)).foregroundStyle(tint).fixedSize() }
            if busy { ProgressView().controlSize(.mini) }
            Image(systemName: "chevron.right")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(Palette.faint)
        }
        .font(.subheadline)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}

enum ToolStyle {
    static func icon(for name: String) -> String {
        let tool = name.components(separatedBy: "__").last ?? name
        switch tool {
        case "bash", "pwsh", "terminal", "bash_output", "terminal_send", "terminal_open", "terminal_read", "terminal_list", "terminal_signal", "terminal_close": return "terminal"
        case "read", "read_file", "view": return "doc.text"
        case "read_image": return "photo"
        case "write", "write_file", "create": return "doc.badge.plus"
        case "edit", "str_replace", "str_replace_editor", "multi_edit", "apply_patch": return "pencil.line"
        case "glob", "ls", "list": return "folder"
        case "grep", "search": return "magnifyingglass"
        case "web_search", "search_web", "domain_search", "advanced_search": return "globe"
        case "web_fetch", "fetch": return "arrow.down.doc"
        case "browser": return "safari"
        case "todo_write", "todo", "todos": return "checklist"
        case "subagent", "subagent_fork", "task", "list_agents", "send_message", "interrupt_agent", "wait_agent": return "person.2"
        case "ask_user_question": return "questionmark.bubble"
        case "skill", "create_skill": return "sparkles"
        case "create_goal", "get_goal", "update_goal": return "flag"
        case "exit_plan_mode": return "list.bullet.clipboard"
        case "present", "present_files": return "shippingbox"
        case "send_voice_message": return "waveform"
        case "open_in_agent": return "arrow.right"
        case "schedule", "create_schedule", "schedule_create", "schedule_list", "schedule_delete", "schedule_update": return "clock"
        case "job_list", "job_output", "job_kill": return "gearshape.2"
        case "run_code", "workflow", "ralph": return "chevron.left.forwardslash.chevron.right"
        // ds-bot's team tools.
        case "message_bot", "delegate_work", "list_bots", "list_bot_models": return "arrow.up.message"
        case "answer_work": return "arrowshape.turn.up.left"
        case "cancel_work": return "xmark.circle"
        case "note_bot": return "note.text"
        case "stop_bot": return "stop.circle"
        case "create_bot", "update_bot": return "person.badge.plus"
        case "create_group", "update_group", "delete_group", "post_to_group", "read_group_chat", "group_relay", "group_goal", "group_task": return "person.2"
        case "group_todo": return "checklist"
        case "read_own_chat": return "text.bubble"
        case "ask_user", "ask_back": return "questionmark.bubble"
        case "show_view": return "rectangle.on.rectangle"
        case "remember", "forget", "recall", "bot_remember", "bot_forget", "bot_recall": return "brain"
        case "request_secret", "list_secrets": return "key"
        case "request_connector", "list_connectors", "retry_connector": return "point.3.connected.trianglepath.dotted"
        case "mail_send", "mail_search", "mail_read": return "envelope"
        case "list_capabilities", "save_capability", "delete_capability", "attach_capability", "detach_capability", "use_pack", "drop_pack": return "puzzlepiece"
        case "read_browser": return "safari"
        case "read_document": return "doc.text.viewfinder"
        case "prepare_ds_bot_issue": return "ladybug"
        // dsh-image-gen.
        case "generate_image", "generate_images": return "photo.badge.plus"
        case "edit_image": return "wand.and.stars"
        case "find_inspiration": return "lightbulb"
        case "canvas_state", "view_canvas": return "scribble"
        default: return name.hasPrefix("mcp__") ? "server.rack" : "wrench.and.screwdriver"
        }
    }

    /// The web's row titles; they stay the same while running and once done.
    private static let titles: [String: String] = [
        "bash": String(localized: "运行命令"), "pwsh": String(localized: "运行命令"), "read": String(localized: "读取"), "read_file": String(localized: "读取"), "read_image": String(localized: "读取图片"),
        "write": String(localized: "写入"), "write_file": String(localized: "写入"), "edit": String(localized: "编辑"), "str_replace": String(localized: "编辑"), "str_replace_editor": String(localized: "编辑"), "multi_edit": String(localized: "编辑"), "apply_patch": String(localized: "编辑"),
        "glob": String(localized: "查找文件"), "grep": String(localized: "搜索文件内容"), "web_search": String(localized: "网页搜索"), "web_fetch": String(localized: "网页获取"),
        "todo_write": String(localized: "更新任务清单"), "ask_user_question": String(localized: "提问"), "skill": String(localized: "加载技能"),
        "exit_plan_mode": String(localized: "计划"), "present": String(localized: "交付文件"), "send_voice_message": String(localized: "语音消息"), "open_in_agent": String(localized: "换到 Agent"), "run_code": String(localized: "代码"),
        "subagent": String(localized: "创建子智能体"), "subagent_fork": String(localized: "派生子智能体"), "list_subagent_models": String(localized: "查看可用模型"), "list_agents": String(localized: "查看子智能体"), "send_message": String(localized: "发送消息"),
        "interrupt_agent": String(localized: "中断智能体"), "wait_agent": String(localized: "等待消息"),
        "team_task_create": String(localized: "创建团队任务"), "team_task_get": String(localized: "读取团队任务"), "team_task_update": String(localized: "更新团队任务"), "team_task_list": String(localized: "查看团队任务"),
        "job_list": String(localized: "查看后台任务"), "job_output": String(localized: "读取任务输出"), "job_kill": String(localized: "取消后台任务"),
        "create_goal": String(localized: "创建目标"), "get_goal": String(localized: "查看目标"), "update_goal": String(localized: "更新目标"),
        "schedule_create": String(localized: "创建定时任务"), "schedule_list": String(localized: "查看定时任务"), "schedule_delete": String(localized: "删除定时任务"), "schedule_update": String(localized: "修改定时任务"),
        "workflow": String(localized: "运行工作流"), "ralph": String(localized: "运行循环工作流"), "lsp": String(localized: "查询代码符号"),
        "session_event_read": String(localized: "读取事件"), "session_event_search": String(localized: "搜索事件"), "session_event_trace": String(localized: "追踪事件"),
        "session_search": String(localized: "搜索会话"), "session_trace": String(localized: "追踪会话"),
        "message_bot": String(localized: "给 Bot 发消息"), "stop_bot": String(localized: "让 Bot 停下"), "list_bots": String(localized: "查看团队"), "list_bot_models": String(localized: "查看可用模型"),
        "delegate_work": String(localized: "交给 Bot 去做"), "ask_back": String(localized: "向 Bot 提问"), "answer_work": String(localized: "回答 Bot"),
        "cancel_work": String(localized: "取消交出去的事"), "note_bot": String(localized: "给 Bot 留话"),
        "create_bot": String(localized: "创建 Bot"), "update_bot": String(localized: "修改 Bot"),
        "create_group": String(localized: "创建群聊"), "update_group": String(localized: "修改群聊"), "delete_group": String(localized: "删除群聊"), "post_to_group": String(localized: "在群里发言"),
        "read_group_chat": String(localized: "看群聊记录"), "group_relay": String(localized: "群聊发言"), "group_goal": String(localized: "推进群目标"),
        "group_todo": String(localized: "更新群待办"), "group_task": String(localized: "更新群任务"), "read_own_chat": String(localized: "翻自己的聊天记录"),
        "ask_user": String(localized: "提问"), "show_view": String(localized: "展示卡片"),
        "remember": String(localized: "记下来"), "forget": String(localized: "从记忆里去掉"), "recall": String(localized: "翻记忆"),
        "bot_remember": String(localized: "记下来"), "bot_forget": String(localized: "从记忆里去掉"), "bot_recall": String(localized: "翻记忆"),
        "request_secret": String(localized: "请求密钥"), "list_secrets": String(localized: "查看密钥"), "request_connector": String(localized: "请求连接服务"), "list_connectors": String(localized: "查看连接器"),
        "retry_connector": String(localized: "重新连接服务"),
        "mail_send": String(localized: "发邮件"), "list_capabilities": String(localized: "查看能力"), "save_capability": String(localized: "保存能力"), "delete_capability": String(localized: "删除能力"),
        "attach_capability": String(localized: "装上能力"), "detach_capability": String(localized: "卸下能力"), "use_pack": String(localized: "加载能力组合"), "drop_pack": String(localized: "卸下能力组合"),
        "read_browser": String(localized: "读取浏览器页面"), "read_document": String(localized: "识别文档"), "prepare_ds_bot_issue": String(localized: "准备问题反馈"),
        "generate_image": String(localized: "生成图片"), "generate_images": String(localized: "批量生成图片"), "edit_image": String(localized: "编辑图片"),
        "find_inspiration": String(localized: "查找灵感"), "canvas_state": String(localized: "查看画布"), "view_canvas": String(localized: "查看画布选区"),
        "terminal_open": String(localized: "创建终端"), "terminal_read": String(localized: "读取终端"), "terminal_list": String(localized: "查看终端"), "terminal_signal": String(localized: "发送终端信号"), "terminal_close": String(localized: "关闭终端"),
    ]

    static func title(for call: ToolCall) -> String { titles[call.displayName] ?? String(localized: "工具调用") }
    static func hasOwnTitle(_ call: ToolCall) -> Bool { titles[call.displayName] != nil }
    /// For sentences: the title, or the tool's own name when it has none.
    static func name(of call: ToolCall) -> String { titles[call.displayName] ?? call.displayName }
}

extension View {
    /// A timeline detail: half the screen, pulled up for the rest.
    func detailSheet() -> some View {
        presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
            .dshPresentationCornerRadius(36)
            .dshPresentationBackground(Palette.background)
    }
}

/// One call in full, at the full width of the screen. Follows the call while it runs;
/// `call` is what the row knew, for a call the timeline no longer holds.
struct ToolDetailSheet: View {
    let call: ToolCall
    var model: SessionModel?
    /// The call as it stands now, where no session model holds it (a remote session).
    var current: ((String) -> ToolCall?)?
    @Environment(\.fileLinkScope) private var scope
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let call = model?.toolCall(call.id) ?? current?(call.id) ?? call
        let row = ToolPresentation(call: call, live: false, cwd: scope?.root)
        let ask = call.displayName == "ask_user_question" ? AskStatus(call: call, model: model) : nil
        NavigationStack {
            ScrollView {
                ToolDetail(call: call, row: row, ask: ask)
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .modifier(LinkOpening())
            }
            .background(Palette.background)
            .navigationTitle(ToolStyle.name(of: call))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) { copyButton(row.copies) }
            }
            .closeButton(dismiss)
        }
        .detailSheet()
    }

    @ViewBuilder
    private func copyButton(_ copies: [ToolPresentation.Copy]) -> some View {
        if copies.count == 1, let only = copies.first {
            Button { copyToPasteboard(only.text) } label: { Image(systemName: "doc.on.doc") }
                .accessibilityLabel(only.title)
        } else if !copies.isEmpty {
            Menu {
                ForEach(copies) { copy in
                    Button { copyToPasteboard(copy.text) } label: { Label(copy.title, systemImage: copy.systemImage) }
                }
            } label: {
                Image(systemName: "doc.on.doc")
            }
            .accessibilityLabel("复制")
        }
    }
}

/// The body of the sheet: the card of its tool, or its arguments and result.
private struct ToolDetail: View {
    let call: ToolCall
    let row: ToolPresentation
    let ask: AskStatus?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if call.autoReviewDenied {
                // The call never ran: only why, not its arguments.
                Text("工具未执行。原因：\(call.autoReviewReason ?? String(localized: "Auto review 未授权此次操作"))")
                    .font(.footnote)
                    .foregroundStyle(Palette.removed)
            } else {
                card
            }
        }
    }

    @ViewBuilder
    private var card: some View {
        switch call.displayName {
        case "bash", "pwsh":
            TerminalCard(call: call, status: row.exit, state: row.state, cwd: row.cwd)
        case "run_code":
            if (call.arguments["code"].string ?? "").isEmpty, (call.result ?? "").isEmpty, call.subCalls.isEmpty {
                generic
            } else {
                RunCodeCard(call: call, cwd: row.cwd)
            }
        case "read":
            if row.state == .ok, let read = ReadMeta(call.meta) { ReadCard(call: call, read: read) } else { generic }
        case "read_image":
            if !call.resultImages.isEmpty || (row.state == .ok && (!call.meta["path"].isNull || !call.arguments["file_path"].isNull)) {
                ReadImageCard(call: call)
            } else {
                generic
            }
        case "write", "write_file", "edit", "str_replace", "str_replace_editor", "multi_edit", "create":
            if let lines = row.diff, row.state != .error, row.state != .stopped {
                DiffCard(call: call, lines: lines)
            } else {
                generic
            }
        case "grep", "glob":
            if row.state == .ok, let search = SearchMeta(call.meta) { SearchCard(search: search, recovery: call.result ?? "") } else { generic }
        case "web_search":
            if row.state == .ok, let search = WebSearchCard(call.meta) { search } else { generic }
        case "web_fetch":
            if row.state == .ok, let page = WebFetchCard(call.meta) { page } else { generic }
        case "todo_write":
            if row.state == .error || row.state == .stopped { generic } else { TodoDiffCard(diff: TodoDiff(call: call)) }
        case "ask_user_question":
            if let ask { AskCard(call: call, status: ask) }
        case "skill":
            if let result = call.result, !result.isEmpty {
                OutputBlock(title: call.isError ? "错误" : "说明", text: result, tint: call.isError ? Palette.removed : nil)
            }
        default:
            generic
        }
    }

    @ViewBuilder
    private var generic: some View {
        if !row.argumentsText.isEmpty { OutputBlock(title: "参数", text: row.argumentsText) }
        // `error.reason` is what a card may show beyond the result text (C-60).
        if call.isError, let reason = call.errorReason, !reason.isEmpty {
            OutputBlock(title: "错误", text: reason, tint: Palette.removed)
        }
        if let result = call.result, !result.isEmpty {
            OutputBlock(title: call.isError ? "错误" : "结果", text: result, tint: call.isError ? Palette.removed : nil)
        }
    }
}

/// A titled block of output.
struct OutputBlock: View {
    let title: LocalizedStringKey
    let text: String
    var tint: Color?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption).foregroundStyle(tint ?? Palette.secondary)
            WrappedOutput(text: text, tint: tint)
        }
    }
}

/// Monospaced output on the page's full width: lines wrap instead of scrolling sideways
/// inside a sheet that scrolls down. A very long one opens on request, and only so far: laid out
/// in one piece, a few megabytes of output (a minified file is a single line) held the app for
/// seconds each time the sheet was drawn. All of it is still there to copy.
struct WrappedOutput: View {
    let text: String
    var tint: Color?
    @State private var full = false
    /// The text as shown, worked out once for each text rather than on every redraw.
    @State private var cut = OutputCut.Memo()

    var body: some View {
        let shown = cut.of(text)
        VStack(alignment: .leading, spacing: 4) {
            Text(full ? shown.full : shown.folded)
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(tint ?? Palette.ink)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            if shown.folds {
                Button { full.toggle() } label: {
                    Text(full ? "收起" : "展开全部（\(shown.lines) 行）").font(.caption).foregroundStyle(Palette.secondary).hitTarget()
                }
                .buttonStyle(.plain)
            }
            if full, shown.clipped {
                Text("只显示前 \(OutputCut.fullLimit) 个字，完整内容请复制查看").font(.caption).foregroundStyle(Palette.secondary)
            }
        }
        .padding(12)
        .background(Palette.field, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

struct TodoRow: View {
    let item: TodoItem

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: item.status == "completed" ? "checkmark.circle.fill" : item.status == "in_progress" ? "circle.dotted.circle" : "circle")
                .foregroundStyle(item.status == "completed" ? Palette.running : item.status == "in_progress" ? Palette.ink : Palette.faint)
            Text(item.content)
                .strikethrough(item.status == "completed")
                .foregroundStyle(item.status == "completed" ? Palette.secondary : Palette.ink)
        }
        .font(.subheadline)
    }
}
