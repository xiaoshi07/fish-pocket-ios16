import SwiftUI

/// A finished reply's actions: a long press anywhere on the turn, no row of icons under every
/// reply. The preview is the start of the reply, not a snapshot of a turn taller than the screen.
struct TurnMenu: ViewModifier {
    let enabled: Bool
    let turn: Int?
    let info: TurnInfo?
    let fallbackText: String
    var regeneratePrompt: String?
    @Environment(\.conversationActions) private var actions
    /// A Bot's chat or a group: a reply is the Bot's word, not a draft to redo or branch from.
    @Environment(\.botComposer) private var bot
    @Environment(\.botTimeline) private var botTimeline
    @Environment(\.inlineSelection) private var selection
    @Environment(\.selectionGroup) private var group

    private static let cutShort: Set<String> = ["aborted", "interrupted", "error"]

    private var closing: String { info?.closingText.isEmpty == false ? info?.closingText ?? "" : fallbackText }
    private var usage: TurnUsage? { info?.usageBroken == true ? nil : info?.usage }

    func body(content: Content) -> some View {
        if enabled {
            // While its text is picked from in place, a long press is the text view's.
            let picking = PickingState(selection: selection, group: group).active
            content.contextMenu { if !picking { items } } preview: { preview }
        } else {
            content
        }
    }

    @ViewBuilder
    private var items: some View {
        if !closing.isEmpty {
            Button { copyToPasteboard(closing) } label: { Label("复制", systemImage: "doc.on.doc") }
            Button { actions.present(.text(closing, markdown: true)) } label: { Label("选择文本", systemImage: "selection.pin.in.out") }
        }
        // A reply cut short (stopped, interrupted, failed) is not one to quote, as on the web.
        if !closing.isEmpty, let quote = actions.quote, !Self.cutShort.contains(info?.closedKind ?? "") {
            Button { quote(closing) } label: { Label("引用", systemImage: "quote.opening") }
        }
        if bot != nil, !closing.isEmpty {
            if let botTimeline, let turn { BotReactionMenu(key: BotReactions.key(session: botTimeline.sessionId, turn: turn)) }
            Button { presentShareSheet([closing]) } label: { Label("分享", systemImage: "square.and.arrow.up") }
            Button { presentShareSheet(MarkdownFile(name: String(closing.prefix(24)), text: closing).shareItems) } label: {
                Label("存为 Markdown 文件", systemImage: "arrow.down.doc")
            }
        }
        if !closing.isEmpty {
            Button { ReadAloud.shared.toggle(closing) } label: {
                ReadAloud.shared.speaking ? Label("停止朗读", systemImage: "speaker.slash") : Label("朗读", systemImage: "speaker.wave.2")
            }
        }
        if let regeneratePrompt, bot == nil {
            Button { actions.regenerate(regeneratePrompt) } label: { Label("重新生成", systemImage: "arrow.clockwise") }
        }
        if let turn, bot == nil, let share = actions.shareImage {
            Button { share(turn) } label: { Label("分享为图片", systemImage: "photo.on.rectangle") }
        }
        if let turn, bot == nil {
            Button { actions.fork(turn) } label: { Label("从这里分叉", systemImage: "arrow.triangle.branch") }
        }
        if !closing.isEmpty {
            let kind: ContentReports.Kind = switch bot { case nil: .chat; case .bot?: .bot; case .room?: .group }
            // The provider and model the turn ran on, as its usage names them, so a report says
            // what made it (a picture's report already does).
            let model = info?.usage?.routes.joined(separator: ", ").nonEmpty
            ContentReportButton { ContentReports.Subject(kind: kind, text: closing, model: model) }
        }
        if let usage {
            Section(info?.closingTime.map { TimelineFormat.clock($0) } ?? "") {
                Button { actions.present(.usage(usage)) } label: {
                    Label("用量 \(TimelineFormat.compact(usage.total))", systemImage: "chart.bar")
                }
            }
        }
    }

    private var preview: some View {
        Group {
            if closing.isEmpty {
                Text("这一轮没有文字回复").font(.callout).foregroundStyle(Palette.secondary)
            } else {
                // Laid out at its own height and cut by the frame below. Held to the preview's height, its
                // paragraphs share that out and one is cut short (`RoomMessage`); even a two-line reply came
                // out as one line and an ellipsis over a blank line. More text than the frame can show,
                // so it's the frame that cuts it: cut short of that, the cut shows, and one inside inline
                // code or a link leaves its opening mark standing (「、`pytho」).
                MarkdownView(text: String(closing.prefix(2000)), selectable: false)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(width: 340, alignment: .topLeading)
        .frame(maxHeight: 420, alignment: .topLeading)
        .clipped()
        .background(Palette.background)
    }
}

/// Text to pick from: a real text view, as SwiftUI's selection only takes a `Text` whole. A reply
/// shows as laid out, not as its Markdown (`RenderedText.document`), so what is quoted or copied is
/// what was read, as on the web.
struct SelectTextSheet: View {
    let text: String
    /// A reply's Markdown; a user's message is shown as written.
    var markdown = false
    /// Offered on the selection's menu (the web's 「引用文本」); nil where nothing can be sent.
    var quote: ((String) -> Void)?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        NavigationStack {
            SelectableTextView(
                text: markdown ? RenderedText.document(text, dark: colorScheme == .dark)
                    : RenderedText.plain(text, .init(font: RenderedText.font(.body), color: UIColor(Palette.ink), lineSpacing: 4, dark: colorScheme == .dark)),
                quote: quote.map { quote in { quote($0); dismiss() } }
            )
            .background(Palette.background)
            .navigationTitle("选择文本")
            .navigationBarTitleDisplayMode(.inline)
            .closeButton(dismiss)
        }
        .detailSheet()
    }
}

private struct SelectableTextView: UIViewRepresentable {
    let text: NSAttributedString
    var quote: ((String) -> Void)?

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> PickingTextView {
        // TextKit 1, as a reply picked from in place: its `PickingLayoutManager` leaves inline
        // code's shade out of what is selected (TextKit 2 draws it over the selection).
        let storage = NSTextStorage()
        let manager = PickingLayoutManager()
        manager.shadesGlyphs = true
        storage.addLayoutManager(manager)
        let container = NSTextContainer(size: CGSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        manager.addTextContainer(container)
        let view = PickingTextView(frame: .zero, textContainer: container)
        view.delegate = context.coordinator
        view.isEditable = false
        view.backgroundColor = .clear
        view.adjustsFontForContentSizeCategory = true
        view.linkTextAttributes = [.foregroundColor: UIColor(Palette.link)]
        view.textContainerInset = UIEdgeInsets(top: 16, left: 12, bottom: 16, right: 12)
        return view
    }

    func updateUIView(_ view: PickingTextView, context: Context) {
        context.coordinator.quote = quote
        if !view.attributedText.isEqual(to: text) { view.attributedText = text }
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var quote: ((String) -> Void)?

        func textView(_ textView: UITextView, editMenuForTextIn range: NSRange, suggestedActions: [UIMenuElement]) -> UIMenu? {
            guard let view = textView as? PickingTextView, range.length > 0 else { return nil }
            return UIMenu(children: view.quoteActions(quote: quote) + suggestedActions)
        }

        func textViewDidChangeSelection(_ textView: UITextView) {
            (textView as? PickingTextView)?.selectionMoved()
        }
    }
}

/// 「本轮用量」 (C-41).
struct TurnUsageSheet: View {
    let usage: TurnUsage

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("本轮用量").font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
            Text("\(TimelineFormat.exact(usage.total)) tok").font(.title2.monospacedDigit())
            VStack(spacing: 8) {
                if !usage.routes.isEmpty { row("提供方 / 模型", usage.routes.joined(separator: ", ")) }
                if let hit = cacheHit { row("缓存命中", hit) }
                row("未缓存输入", count(usage.uncachedInput))
                if let read = usage.cacheRead { row("缓存读取", count(read)) }
                if let write = usage.cacheWrite { row("缓存写入", count(write)) }
                row("输出", count(usage.output) + (usage.reasoning.map { String(localized: "（其中推理 \(TimelineFormat.exact($0))）") } ?? ""))
            }
        }
        .padding(EdgeInsets(top: 28, leading: 22, bottom: 22, trailing: 22))
        .frame(maxWidth: .infinity, alignment: .leading)
        .fittedSheet()
    }

    private func count(_ value: Int) -> String { "\(TimelineFormat.exact(value)) tok" }

    private func row(_ label: LocalizedStringKey, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).foregroundStyle(Palette.secondary)
            Spacer(minLength: 12)
            Text(value).multilineTextAlignment(.trailing).monospacedDigit()
        }
        .font(.subheadline)
    }

    /// One decimal; a partial hit never reads as 100 %.
    private var cacheHit: String? {
        guard let read = usage.cacheRead, usage.total > usage.output else { return nil }
        let share = Double(read) / Double(usage.total - usage.output) * 100
        let rounded = (share * 10).rounded() / 10
        let shown = rounded >= 100 && read < usage.total - usage.output ? 99.9 : rounded
        return String(format: "%.1f%%", shown)
    }
}

/// The plan an `exit_plan_mode` call submitted, at the end of its turn (C-130).
struct PlanCard: View {
    let title: String
    let plan: String
    @State private var open = false

    /// Title from the plan's `# H1`; a plan without one has no card.
    static func title(of plan: String) -> String? {
        plan.trimmingCharacters(in: .whitespacesAndNewlines).firstMatch(of: #/^#\s+(\S[^\r\n]*)/#).map { String($0.output.1) }
    }

    var body: some View {
        Button { open = true } label: {
            HStack(spacing: 12) {
                Image(systemName: "list.bullet.clipboard").font(.body).foregroundStyle(Palette.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.subheadline.weight(.medium)).foregroundStyle(Palette.ink).lineLimit(1)
                    Text("计划 · Markdown").font(.caption).foregroundStyle(Palette.secondary)
                }
                Spacer(minLength: 8)
                Text("打开").font(.subheadline).foregroundStyle(Palette.ink)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.stroke))
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("打开计划：\(title)"))
        .sheet(isPresented: $open) { PlanSheet(markdown: plan) }
    }
}

/// Files the agent presented (C-127). Pictures show as themselves, tapped into the image viewer:
/// the web's card names the file only, which on a phone reads as a list of names where the agent
/// meant to put the pictures in front of the user. Other files tap into the preview, whose toolbar
/// has QuickLook and sharing: the Host's "open with default app" would need a process the phone
/// cannot start.
struct DeliverableCards: View {
    let files: [Deliverable]
    @Environment(\.fileLinkScope) private var scope
    @State private var showAll = false
    @State private var preview: Deliverable?

    var body: some View {
        let shown = showAll ? files : Array(files.prefix(4))
        let pictures = shown.filter { FileRenderer.isPicture($0.path) }
        VStack(alignment: .leading, spacing: 8) {
            if pictures.count == 1, let only = pictures.first {
                picture(only, fills: false)
            } else if !pictures.isEmpty {
                // Two to a row, square: enough to tell pictures apart and pick one.
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8, alignment: .top), GridItem(.flexible(), spacing: 8, alignment: .top)],
                          alignment: .leading, spacing: 10) {
                    ForEach(pictures, id: \.path) { picture($0, fills: true) }
                }
                .frame(maxWidth: 400, alignment: .leading)
            }
            ForEach(shown.filter { !FileRenderer.isPicture($0.path) }, id: \.path) { file in
                Button { preview = file } label: { row(file) }
                    .buttonStyle(.plain)
                    .disabled(scope == nil)
            }
            if files.count > 4 {
                Button(showAll ? "收起" : "全部 \(files.count) 个文件") { showAll.toggle() }
                    .font(.footnote)
            }
        }
        .sheet(item: $preview) { file in
            if let scope { FilePreviewSheet(scope: scope, path: file.path) }
        }
    }

    /// One picture keeps its own shape, as a reply's image does; a file that does not read as a
    /// picture falls back to the plain card. Several are square tiles, each with the file name
    /// under it, the name the reply calls it by.
    @ViewBuilder
    private func picture(_ file: Deliverable, fills: Bool) -> some View {
        let name = URL(fileURLWithPath: file.path).lastPathComponent
        if fills {
            VStack(alignment: .leading, spacing: 4) {
                Color.clear
                    .aspectRatio(1, contentMode: .fit)
                    .overlay { ReplyImage(alt: name, destination: file.path, fills: true, fallback: AnyView(unreadable(file))) }
                Text(verbatim: name)
                    .font(.caption)
                    .foregroundStyle(Palette.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .accessibilityHidden(true)
            }
        } else {
            ReplyImage(alt: name, destination: file.path,
                       fallback: AnyView(Button { preview = file } label: { row(file) }.buttonStyle(.plain).disabled(scope == nil)))
        }
    }

    /// A grid cell whose file did not read as a picture: the page glyph, still tapping into the preview.
    private func unreadable(_ file: Deliverable) -> some View {
        Button { preview = file } label: {
            FileGlyph(name: file.path)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Palette.field, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(scope == nil)
        .accessibilityLabel(Text("在侧边栏预览 \(URL(fileURLWithPath: file.path).lastPathComponent)"))
    }

    /// The page glyph labelled with the file's extension, as the web shows each file's type and
    /// as the app's other file cards do.
    private func row(_ file: Deliverable) -> some View {
        let name = URL(fileURLWithPath: file.path).lastPathComponent
        return HStack(spacing: 10) {
            FileGlyph(name: name)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.subheadline.weight(.medium)).foregroundStyle(Palette.ink).lineLimit(1).truncationMode(.middle)
                Text(Self.caption(file)).font(.caption).foregroundStyle(Palette.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, 10)
        .padding(.trailing, 14)
        .padding(.vertical, 10)
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.stroke))
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityLabel(Text("在侧边栏预览 \(name)"))
    }

    /// The description without its trailing `(…)`, else the extension.
    private static func caption(_ file: Deliverable) -> String {
        let description = (file.description ?? "").replacing(#/\s*[（(][^（）()]*[）)]\s*$/#, with: "").trimmingCharacters(in: .whitespaces)
        if !description.isEmpty { return description }
        let ext = URL(fileURLWithPath: file.path).pathExtension.uppercased()
        return ext.isEmpty ? String(localized: "文件") : ext
    }
}

extension Deliverable: Identifiable {
    var id: String { path }
}

/// Which step a tool call is, as the web groups them for its titles (C-29).
enum StepKind: String {
    case thinking, read, readImage, write, search, edit, commands, code, webSearch, webFetch, subagents, plan, questions, tools

    init(tool name: String) {
        switch name.components(separatedBy: "__").last ?? name {
        case "read": self = .read
        case "read_image": self = .readImage
        case "grep", "glob": self = .search
        case "write": self = .write
        case "edit", "apply_patch": self = .edit
        case "bash", "pwsh", "exec_command", "write_stdin": self = .commands
        case "run_code": self = .code
        case "web_search": self = .webSearch
        case "web_fetch": self = .webFetch
        case "todo_write", "create_goal", "update_goal", "get_goal": self = .plan
        case "ask_user_question", "request_user_input": self = .questions
        case let tool where tool.hasPrefix("subagent") || tool == "subagent": self = .subagents
        case let tool where tool.hasPrefix("terminal_"): self = .commands
        case let tool where tool.hasSuffix("_inspect"): self = .search
        default: self = .tools
        }
    }

    var running: String {
        switch self {
        case .thinking: String(localized: "正在分析请求")
        case .read: String(localized: "正在读取文件")
        case .readImage: String(localized: "正在读取图片")
        case .write: String(localized: "正在写入文件")
        case .search: String(localized: "正在搜索代码")
        case .edit: String(localized: "正在编辑文件")
        case .commands: String(localized: "正在运行命令")
        case .code: String(localized: "正在运行代码")
        case .webSearch: String(localized: "正在搜索网页")
        case .webFetch: String(localized: "正在访问网页")
        case .subagents: String(localized: "正在协调子智能体")
        case .plan: String(localized: "正在更新计划")
        case .questions: String(localized: "等待你的操作")
        case .tools: String(localized: "正在调用工具")
        }
    }

    var preparing: String {
        switch self {
        case .thinking, .tools: String(localized: "准备调用工具")
        case .read: String(localized: "准备读取文件")
        case .readImage: String(localized: "准备读取图片")
        case .write: String(localized: "准备写入文件")
        case .search: String(localized: "准备搜索代码")
        case .edit: String(localized: "准备编辑文件")
        case .commands: String(localized: "准备运行命令")
        case .code: String(localized: "准备运行代码")
        case .webSearch: String(localized: "准备搜索网页")
        case .webFetch: String(localized: "准备访问网页")
        case .subagents: String(localized: "准备协调子智能体")
        case .plan: String(localized: "准备更新计划")
        case .questions: String(localized: "准备提问")
        }
    }

    var done: String {
        switch self {
        case .thinking: String(localized: "已完成分析")
        case .read: String(localized: "已读取文件")
        case .readImage: String(localized: "已读取图片")
        case .write: String(localized: "已写入文件")
        case .search: String(localized: "已搜索代码")
        case .edit: String(localized: "修改了文件")
        case .commands: String(localized: "执行了命令")
        case .code: String(localized: "运行了代码")
        case .webSearch: String(localized: "已搜索网页")
        case .webFetch: String(localized: "已访问网页")
        case .subagents: String(localized: "已协调子智能体")
        case .plan: String(localized: "更新了计划")
        case .questions: String(localized: "向用户提出了问题")
        case .tools: String(localized: "已调用工具")
        }
    }

    /// A closed group's title: the three commonest kinds, 「已读取文件并搜索代码」 style.
    static func title(calls: [ToolCall]) -> String {
        var counts: [StepKind: Int] = [:]
        var order: [StepKind] = []
        for call in calls {
            let kind = StepKind(tool: call.name)
            if counts[kind] == nil { order.append(kind) }
            counts[kind, default: 0] += 1
        }
        // Stable: ties keep the order they first appeared in.
        let ranked = order.enumerated().sorted { lhs, rhs in
            let (l, r) = (counts[lhs.element] ?? 0, counts[rhs.element] ?? 0)
            return l == r ? lhs.offset < rhs.offset : l > r
        }.map(\.element)
        let labels = ranked.prefix(3).map(\.done)
        var title: String
        switch labels.count {
        case 0: return StepKind.thinking.done
        case 1: title = labels[0]
        case 2:
            let shared = String(localized: "已")
            let second = labels[0].hasPrefix(shared) && labels[1].hasPrefix(shared) ? String(labels[1].dropFirst(shared.count)) : labels[1]
            title = String(localized: "\(labels[0])并\(second)")
        default:
            title = labels.joined(separator: String(localized: "，"))
        }
        if ranked.count > 3 { title = String(localized: "\(title)等") }
        return title
    }
}

/// The line a reasoning block folds to (C-25).
enum ReasoningSummary {
    /// Finished: the first line. Streaming: the first line of the latest paragraph whose first line has ended.
    static func make(_ text: String, live: Bool) -> String {
        let line: String
        if live {
            let paragraphs = text.split(separator: #/\r?\n(?:[\t ]*\r?\n)+/#, omittingEmptySubsequences: true)
            line = paragraphs.last { paragraph in
                guard let end = paragraph.firstIndex(of: "\n") else { return false }
                return !paragraph[..<end].trimmingCharacters(in: .whitespaces).isEmpty
            }.flatMap { paragraph in
                paragraph.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).first.map { $0.trimmingCharacters(in: .whitespaces) }
            } ?? ""
        } else {
            line = text.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
        }
        return line.replacingOccurrences(of: "**", with: "")
    }
}

/// Credentials in a user's text are drawn masked (C-132): only what is shown changes,
/// the copy menu and the message itself keep the original.
enum SecretMask {
    private struct Format {
        let regex: NSRegularExpression
        /// The capture to mask entirely; nil for prefixed tokens, which keep their first 8 characters.
        var group: Int? = nil
        var digitRequired = false
    }

    private static func format(_ pattern: String, group: Int? = nil, digit: Bool = false, caseless: Bool = false) -> Format? {
        (try? NSRegularExpression(pattern: pattern, options: caseless ? [.caseInsensitive] : [])).map { Format(regex: $0, group: group, digitRequired: digit) }
    }

    private static let formats: [Format] = [
        format(#"\b[a-z][a-z0-9+.-]{1,15}://[^\s/:@?#]{0,256}:([^\s/@?#]+)@"#, group: 1, caseless: true),
        format(#"(?<!\w)sk-[A-Za-z0-9_-]{20,}"#, digit: true),
        format(#"(?<!\w)AIza[A-Za-z0-9_-]{35}"#),
        format(#"(?<!\w)gh[pousr]_[A-Za-z0-9]{36,}"#),
        format(#"(?<!\w)github_pat_\w{22,}"#),
        format(#"(?<!\w)glpat-[A-Za-z0-9_-]{20,}"#),
        format(#"(?<!\w)npm_[A-Za-z0-9]{36,}"#),
        format(#"(?<!\w)hf_[A-Za-z0-9]{30,}"#),
        format(#"(?<!\w)(?:AKIA|ASIA)[A-Z0-9]{16}\b"#),
        format(#"(?<!\w)LTAI[A-Za-z0-9]{12,20}\b"#),
        format(#"(?<!\w)AKID[A-Za-z0-9]{28,36}\b"#),
        format(#"(?<!\w)xox[abprs]-[A-Za-z0-9-]{10,}"#),
        format(#"(?<!\w)(?:sk|rk)_(?:live|test)_[A-Za-z0-9]{16,}"#),
        format(#"(?<!\w)whsec_[A-Za-z0-9]{24,}"#),
        format(#"(?<!\w)eyJ[A-Za-z0-9_-]{8,2048}\.eyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}"#),
    ].compactMap { $0 }

    private static let privateKey = try? NSRegularExpression(pattern: #"-----BEGIN [A-Z0-9 ]{0,40}PRIVATE KEY-----([\s\S]*?)(?:-----END [A-Z0-9 ]{0,40}PRIVATE KEY-----|\z)"#)

    /// The text with secrets drawn as dots; nil when it has none.
    static func masked(_ text: String) -> String? {
        var ranges: [NSRange] = []
        let source = text as NSString
        let whole = NSRange(location: 0, length: source.length)
        for match in privateKey?.matches(in: text, range: whole) ?? [] { ranges.append(match.range(at: 1)) }
        for format in formats {
            for match in format.regex.matches(in: text, range: whole) {
                if let group = format.group {
                    ranges.append(match.range(at: group))
                } else {
                    if format.digitRequired, !source.substring(with: match.range).dropFirst(3).prefix(256).contains(where: \.isNumber) { continue }
                    let kept = min(8, match.range.length)
                    ranges.append(NSRange(location: match.range.location + kept, length: match.range.length - kept))
                }
            }
        }
        guard !ranges.isEmpty else { return nil }
        var result = ""
        var position = 0
        // Overlapping candidates merge into the earliest.
        for range in ranges.sorted(by: { $0.location < $1.location }) where range.location + range.length > position {
            let start = max(range.location, position)
            result += source.substring(with: NSRange(location: position, length: start - position))
            let secret = source.substring(with: NSRange(location: start, length: range.location + range.length - start))
            // Line breaks stay, so a key keeps its shape.
            result += String(secret.map { $0.isNewline ? $0 : "•" })
            position = range.location + range.length
        }
        return result + source.substring(from: position)
    }
}
