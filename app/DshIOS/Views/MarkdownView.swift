import SwiftUI

/// Block-level Markdown for assistant replies: headings, paragraphs, lists,
/// quotes, fenced code, tables, rules, formulas and images of files. Inline
/// styling (bold, code, links) comes from Foundation's Markdown parser.
struct MarkdownView: View {
    let text: String
    /// Streaming text changes every frame; caching each version would only evict finished replies.
    var cached = true
    /// A closing message: inline code naming a file the turn produced links to it (C-24).
    var linksFiles = false
    /// Off in the timeline: there a long press is the reply's menu, which has 「选择文本」.
    var selectable = true
    /// In the timeline: the block's id, under which a double tap picks text from it in place (`InlineSelection`).
    var pickId: String?
    @Environment(\.fileMentions) private var fileMentions
    /// A remote session: code spans naming a file on the computer open it, as in its own clients.
    @Environment(\.fileLinkScope) private var linkScope
    /// Formulas are drawn at the text's size, so they are redrawn when it changes.
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// A formula with colours of its own is drawn for each.
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.inlineSelection) private var selection
    @Environment(\.selectionGroup) private var group

    var body: some View {
        // Text being written is not picked from: it changes under the finger.
        let pickable = cached && pickId != nil
        #if DEBUG
        let _ = pickable ? PickProbe.offer(text, selection: selection, group: group, block: pickId) : ()
        #endif
        // Picked from or not is decided once for the whole block: a choice made for each run of text
        // would weigh on every reply in a long conversation, picked from or not (scrolling drops frames).
        Group {
            if pickable, PickingState(selection: selection, group: group).block(pickId) {
                // One text view over the whole block, so a selection runs on from one paragraph into the next.
                let list = MarkdownCache.blocks(text)
                blocks(list, starts: Self.partStarts(list), pickedInline) { PickedPart(index: $0) }
                    .pickedBlock(pickParts(list))
            } else {
                blocks(cached ? MarkdownCache.blocks(text) : MarkdownBlock.parse(text), starts: nil) { text, style, bold, secondary, _ in
                    inline(text, style, bold, secondary)
                } part: { _ in EmptyModifier() }
            }
        }
        .font(.body)
        .lineSpacing(4)
        .foregroundStyle(Palette.ink)
        .modifier(TextSelecting(enabled: selectable))
        .doubleTapToPick(pickable ? selection : nil, group: group, block: pickId)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The blocks, their runs of text drawn by `inline`, what isn't text marked by `part` (`pickedBlock`).
    /// `starts`: where each block's runs start among the parts of a block picked from (`partStarts`).
    private func blocks<Inline: View, Part: ViewModifier>(_ list: [MarkdownBlock], starts: [Int]?,
                                                         _ inline: @escaping (String, UIFont.TextStyle, Bool, Bool, Int) -> Inline,
                                                         part: @escaping (Int) -> Part) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(list.enumerated()), id: \.offset) { index, block in
                view(for: block, at: starts?[index] ?? 0, inline, part)
            }
        }
    }

    /// `inline(text, style, bold, secondary, part)`: `bold` and `secondary` say for a text view what the
    /// modifiers around say for the `Text`; `part` is the run's place among the block's parts, from `first`.
    @ViewBuilder
    private func view<Inline: View, Part: ViewModifier>(for block: MarkdownBlock, at first: Int,
                                                       _ inline: @escaping (String, UIFont.TextStyle, Bool, Bool, Int) -> Inline,
                                                       _ part: @escaping (Int) -> Part) -> some View {
        switch block {
        case .heading(let level, let text):
            flowing(text, level == 1 ? .title2 : level == 2 ? .title3 : .headline, level <= 2, false, first, inline)
                .font(level == 1 ? .title2.bold() : level == 2 ? .title3.bold() : .headline)
                .padding(.top, 4)
        case .paragraph(let text):
            if let linked = MiniAppCard.linkedApp(text) {
                MiniAppCard(id: linked.id, title: linked.title).modifier(part(first))
            } else {
                flowing(text, .body, false, false, first, inline)
            }
        case .list(let items):
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(item.mark)
                            .foregroundStyle(Palette.secondary)
                            .monospacedDigit()
                        flowing(item.text, .body, false, false, first + index, inline)
                    }
                    .padding(.leading, CGFloat(item.indent) * 14)
                }
            }
        case .quote(let text):
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 1.5).fill(Palette.stroke).frame(width: 3)
                flowing(text, .body, false, true, first, inline).foregroundStyle(Palette.secondary)
            }
        case .code(let language, let code):
            Group {
                if language == "schemaJson", let node = GenUIView.parse(code) {
                    GenUIView(node: node)
                } else {
                    CodeBlockView(language: language, code: code)
                }
            }
            .modifier(part(first))
        case .table(let rows):
            SidewaysScroll {
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                        GridRow {
                            ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                                self.inline(cell, .callout).font(index == 0 ? .callout.bold() : .callout)
                            }
                        }
                        if index == 0 { Divider() }
                    }
                }
                .padding(10)
                .background(Palette.field, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .modifier(part(first))
        case .rule:
            Divider()
        case .math(let latex):
            MathBlockView(latex: latex).modifier(part(first))
        case .image(let alt, let destination):
            ReplyImage(alt: alt, destination: destination).modifier(part(first))
        }
    }

    /// Where each block's parts start among a block picked from (`pickParts`): a list has one for
    /// each item, a rule none, and every other block one.
    private static func partStarts(_ list: [MarkdownBlock]) -> [Int] {
        var starts: [Int] = [], next = 0
        for block in list {
            starts.append(next)
            switch block {
            case .list(let items): next += items.count
            case .rule: break
            default: next += 1
            }
        }
        return starts
    }

    /// The text of a block picked from, part by part as `view(for:at:)` lays it out (`partStarts`):
    /// each run of text as the text view sets it; what isn't text as a copy of it gives it, as
    /// 「选择文本」 does (`RenderedText.document`): code as written, a table's cells set apart by tabs.
    private func pickParts(_ list: [MarkdownBlock]) -> [PickedRuns.Part] {
        let dark = colorScheme == .dark
        func run(_ text: String, _ style: UIFont.TextStyle, bold: Bool = false, secondary: Bool = false) -> PickedRuns.Part {
            .text(RenderedText.inline(attributed(text), .init(font: RenderedText.font(style, bold: bold),
                                                              color: UIColor(secondary ? Palette.secondary : Palette.ink), lineSpacing: 4, dark: dark)))
        }
        var parts: [PickedRuns.Part] = []
        for block in list {
            switch block {
            case .heading(let level, let text):
                parts.append(run(text, level == 1 ? .title2 : level == 2 ? .title3 : .headline, bold: level <= 2))
            case .paragraph(let text):
                parts.append(MiniAppCard.linkedApp(text).map { .object($0.title) } ?? run(text, .body))
            case .list(let items):
                parts += items.map { run($0.text, .body) }
            case .quote(let text):
                parts.append(run(text, .body, secondary: true))
            case .code(_, let code):
                parts.append(.object(code))
            case .table(let rows):
                parts.append(.object(RenderedText.table(rows, dark: dark)))
            case .rule:
                continue
            case .math(let latex):
                parts.append(.object("$$\(latex)$$"))
            case .image(let alt, let destination):
                parts.append(.object(alt.isEmpty ? URL(fileURLWithPath: destination).lastPathComponent : alt))
            }
        }
        return parts
    }

    /// Running text, drawn by `inline`. A formula that no line can hold (nowhere in it to break) would
    /// run past the edge, cut off: then the passage is set as wide as that formula and scrolls
    /// sideways, as a table or a displayed formula too wide for the screen does.
    @ViewBuilder
    private func flowing<Inline: View>(_ text: String, _ style: UIFont.TextStyle, _ bold: Bool, _ secondary: Bool, _ part: Int,
                                       _ inline: @escaping (String, UIFont.TextStyle, Bool, Bool, Int) -> Inline) -> some View {
        let widest = MathText.widest(parsed(text), size: UIFont.preferredFont(forTextStyle: style).pointSize, dark: colorScheme == .dark)
        if widest == 0 {
            inline(text, style, bold, secondary, part)
        } else {
            ViewThatFits(in: .horizontal) {
                inline(text, style, bold, secondary, part).frame(idealWidth: widest, alignment: .leading)
                SidewaysScroll {
                    inline(text, style, bold, secondary, part).frame(width: widest, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func inline(_ text: String, _ style: UIFont.TextStyle = .body, _ bold: Bool = false, _ secondary: Bool = false) -> some View {
        // Links are blue, as in every chat app; the app's own tint is the text's ink.
        // Where it may be picked from in place, set in lines as it will be when picked (written out
        // too: the lines don't move when the reply is done).
        MathText.text(attributed(text), size: UIFont.preferredFont(forTextStyle: style).pointSize, dark: colorScheme == .dark, linkMarks: true)
            .setAsPicked(pickId != nil && selection != nil)
            .tint(Palette.link)
    }

    /// The same run, unseen under the block's text view (`pickedBlock`), whose words it is in `pickParts`.
    private func pickedInline(_ text: String, _ style: UIFont.TextStyle, _ bold: Bool, _ secondary: Bool, _ part: Int) -> some View {
        MathText.text(attributed(text), size: UIFont.preferredFont(forTextStyle: style).pointSize, dark: colorScheme == .dark, linkMarks: true)
            .pickedRun(part)
    }

    private func parsed(_ text: String) -> AttributedString {
        cached ? MarkdownCache.inline(text) : MarkdownCache.render(text)
    }

    private func attributed(_ text: String) -> AttributedString {
        var string = parsed(text)
        if linksFiles && !fileMentions.isEmpty { string = Self.linkMentions(string, fileMentions) }
        if linkScope?.isRemote == true { string = Self.linkRemotePaths(string) }
        return string
    }

    /// Links code spans that exactly name a path or its unique basename.
    private static func linkMentions(_ source: AttributedString, _ mentions: [String: String]) -> AttributedString {
        var string = source
        for run in source.runs where run.inlinePresentationIntent?.contains(.code) == true && run.link == nil {
            let value = String(source[run.range].characters).replacingOccurrences(of: "\n", with: " ")
            if let path = mentions[value] {
                string[run.range].link = LinkTarget.fileURL(path)
                string[run.range].backgroundColor = nil
            }
        }
        return string
    }
}

extension MarkdownView {
    /// Code spans that name a file on a remote session's computer (`` `out/报告.docx` ``) link to it.
    static func linkRemotePaths(_ source: AttributedString) -> AttributedString {
        var string = source
        for run in source.runs where run.inlinePresentationIntent?.contains(.code) == true && run.link == nil {
            let value = String(source[run.range].characters)
            guard let reference = RemoteFileLinks.reference(code: value), let url = RemoteFileLinks.url(reference) else { continue }
            string[run.range].link = url
            string[run.range].backgroundColor = nil
        }
        return string
    }
}

private struct TextSelecting: ViewModifier {
    let enabled: Bool

    func body(content: Content) -> some View {
        if enabled { content.textSelection(.enabled) } else { content.textSelection(.disabled) }
    }
}

/// Produced paths and their basenames, for the closing message; an ambiguous name stays plain text.
enum FileMentions {
    static func make(_ paths: [String]) -> [String: String] {
        var mentions: [String: String] = [:]
        var ambiguous: Set<String> = []
        for path in Set(paths) {
            mentions[path] = path
            let name = URL(fileURLWithPath: path).lastPathComponent
            if name == path { continue }
            if mentions[name] != nil { ambiguous.insert(name) } else { mentions[name] = path }
        }
        ambiguous.forEach { mentions[$0] = nil }
        return mentions
    }
}

/// Parsed Markdown by source text. Lazy rows are rebuilt whenever they scroll back
/// into view, and parsing (above all `AttributedString(markdown:)`) is the costly part.
@MainActor
enum MarkdownCache {
    private final class Box<Value>: NSObject {
        let value: Value
        init(_ value: Value) { self.value = value }
    }

    private static let blockCache: NSCache<NSString, Box<[MarkdownBlock]>> = {
        let cache = NSCache<NSString, Box<[MarkdownBlock]>>()
        cache.countLimit = 500
        return cache
    }()

    private static let inlineCache: NSCache<NSString, Box<AttributedString>> = {
        let cache = NSCache<NSString, Box<AttributedString>>()
        cache.countLimit = 4000
        return cache
    }()

    static func blocks(_ text: String) -> [MarkdownBlock] {
        let key = text as NSString
        if let hit = blockCache.object(forKey: key) { return hit.value }
        let blocks = MarkdownBlock.parse(text)
        blockCache.setObject(Box(blocks), forKey: key)
        return blocks
    }

    static func inline(_ text: String) -> AttributedString {
        let key = text as NSString
        if let hit = inlineCache.object(forKey: key) { return hit.value }
        let value = render(text)
        inlineCache.setObject(Box(value), forKey: key)
        return value
    }

    static func render(_ text: String) -> AttributedString {
        let math = MathSyntax.extract(text)
        var string = parse(math.masked)
        let marks = string.characters.indices.filter { string.characters[$0] == MathSyntax.placeholder }
        if marks.count == math.formulas.count {
            for (mark, formula) in zip(marks, math.formulas).reversed() {
                string[mark..<string.characters.index(after: mark)][MathFormulaKey.self] = formula
            }
        } else {
            // Markdown swallowed a placeholder (a formula inside a link's address): no formulas then.
            string = parse(text)
        }
        // Inline code: a shade behind it, as in the design's `spawn` chip.
        for run in string.runs where run.inlinePresentationIntent?.contains(.code) == true {
            string[run.range].backgroundColor = Palette.bubble
            string[run.range].font = .system(.callout, design: .monospaced)
        }
        BareLinks.link(&string)
        // A link is blue text on nothing, in the reply's own font, even an address written as code.
        for run in string.runs where run.link != nil {
            string[run.range].backgroundColor = nil
            string[run.range].font = nil
            if var intent = run.inlinePresentationIntent {
                intent.remove(.code)
                string[run.range].inlinePresentationIntent = intent
            }
        }
        return string
    }

    private static func parse(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
    }
}

/// The session whose files relative links in a reply resolve against.
struct FileLinkScope: Equatable {
    let sessionId: String
    let root: String?
    /// A remote session's computer: its files are read from there, not from this phone's engine.
    var deviceId: String? = nil

    var isRemote: Bool { deviceId != nil }
}

extension EnvironmentValues {
    @Entry var fileLinkScope: FileLinkScope?
    @Entry var fileMentions: [String: String] = [:]
    /// Drawn into a picture (「分享为图片」): nothing scrolls or folds away, and nothing is there to tap.
    @Entry var drawnAsPicture = false
}

/// Where a conversation's web links open: its own browser (S-87), the page the agent drives too.
struct BrowserLinks: Equatable {
    /// The session the links are in; whose browser that is, `BrowserOwnership` says.
    let sessionId: String
    let origin: URL
    /// The workbench shows that browser beside the conversation, so the page opens there.
    var beside = false
    /// A group chat's links: its browser switches between the group's own and its members'.
    var roomId: String?
}

extension EnvironmentValues {
    @Entry var browserLinks: BrowserLinks?
}

/// Opens links tapped in replies the way the Web UI's chat does (C-23). In a
/// conversation, web links open in its own browser, as the Web UI's sidebar
/// browser: sign-ins made there count, and `localhost` is the engine on this
/// phone. Elsewhere (a remote session, a page with no conversation) they open
/// in an in-app Safari sheet. Either way the app stays in the foreground, so
/// servers started in the engine on 127.0.0.1 keep answering (switching to
/// Safari suspends the app and them).
/// File links open the file preview at their `#L24` / `#L24-L30` lines.
struct LinkOpening: ViewModifier {
    @Environment(\.fileLinkScope) private var scope
    @Environment(\.browserLinks) private var browserLinks
    @State private var target: LinkTarget?
    @OptionalObservedObject private var browser: BrowserModel? = nil

    func body(content: Content) -> some View {
        content
            .environment(\.openURL, OpenURLAction { url in
                guard let target = LinkTarget(url, scope: scope) else { return .systemAction }
                switch target {
                case .web(let url):
                    // Minor mode: a page outside the app waits for the guardian.
                    Task { if await GuardianPrompt.ask("未成年人模式下，打开网页链接要监护人输入密码。") { open(url) } }
                case .app(let id): MiniAppPresenter.open(id)
                case .file: self.target = target
                }
                return .handled
            })
            // From here, not from the conversation: a link can be tapped in a sheet over it. A sheet,
            // not full screen: a glance at a page, with the chat still showing behind it.
            .sheet(isPresented: Binding(get: { browser != nil }, set: { if !$0 { browser = nil } })) {
                if let browser {
                    FullScreenBrowser(model: browser, roomId: browserLinks?.roomId) { self.browser = nil }
                        .presentationDragIndicator(.visible)
                }
            }
            .sheet(item: $target) { target in
                switch target {
                case .web, .app:
                    EmptyView()
                case .file(let path, let lines, let scope):
                    FilePreviewSheet(scope: scope, path: path, lines: lines)
                }
            }
    }

    /// The browser refuses the app's own address; that one, and every link outside a conversation, goes to Safari.
    private func open(_ url: URL) {
        guard let links = browserLinks, case .success = BrowserPage.parse(url.absoluteString, applicationOrigin: links.origin) else {
            InAppSafari.open(url)
            return
        }
        guard let app = EngineConnection.shared.app else {
            InAppSafari.open(url)
            return
        }
        if !links.beside { dismissKeyboard() }
        BrowserOwnership.open(links.sessionId, in: app) { model in
            // A tab of its own: the page the user or the agent had open stays as it was.
            model.openLink(url.absoluteString)
            if !links.beside { browser = model }
        }
    }
}

enum LinkTarget: Identifiable {
    case web(URL)
    case file(path: String, lines: ClosedRange<Int>?, scope: FileLinkScope)
    /// `fishapp://<id>`: an app of 我的应用.
    case app(String)

    var id: String {
        switch self {
        case .web(let url): url.absoluteString
        case .file(let path, let lines, _): "\(path)#\(lines.map { "\($0)" } ?? "")"
        case .app(let id): "app:\(id)"
        }
    }

    /// http(s) is a web page; a link without a scheme (the model writes paths
    /// relative to the working directory or absolute) or a file URL is a file.
    init?(_ url: URL, scope: FileLinkScope?) {
        switch url.scheme?.lowercased() {
        case "http", "https":
            self = .web(url)
        case MiniAppServer.scheme:
            guard let id = url.host(), !id.isEmpty else { return nil }
            self = .app(id)
        case nil, "file":
            guard let scope else { return nil }
            if scope.isRemote {
                guard let reference = RemoteFileLinks.reference(url) else { return nil }
                self = .file(path: reference.path, lines: reference.lines, scope: scope)
                return
            }
            let path = url.path(percentEncoded: false)
            guard !path.isEmpty else { return nil }
            self = .file(path: path, lines: Self.lines(url.fragment(percentEncoded: false)), scope: scope)
        case let scheme? where scheme.count == 1 && scope?.isRemote == true:
            // A Windows path on the computer (`C:\…`): the drive letter reads as a scheme.
            guard let scope, let reference = RemoteFileLinks.reference(url) else { return nil }
            self = .file(path: reference.path, lines: reference.lines, scope: scope)
        default:
            return nil
        }
    }

    /// A link to a file; `path` may be relative to the session's working directory.
    static func fileURL(_ path: String, line: Int? = nil) -> URL? {
        var components = URLComponents()
        components.scheme = "file"
        components.path = path
        components.fragment = line.map { "L\($0)" }
        return components.url
    }

    /// `L24` or `L24-L30`; anything else opens the file at the top.
    static func lines(_ fragment: String?) -> ClosedRange<Int>? {
        guard let fragment, fragment.hasPrefix("L") else { return nil }
        let bounds = fragment.split(separator: "-").map { Int($0.drop(while: { $0 == "L" })) }
        guard let start = bounds.first ?? nil, start > 0 else { return nil }
        let end = bounds.count > 1 ? bounds[1] ?? start : start
        return start...max(start, end)
    }
}

struct CodeBlockView: View {
    let language: String?
    let code: String
    @State private var copied = false
    @State private var expanded = false
    /// In a picture the code is whole and wraps, with nothing to tap.
    @Environment(\.drawnAsPicture) private var picture
    private var cap: Int { picture ? .max : 24 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(language?.isEmpty == false ? language! : "code").font(.caption).foregroundStyle(Palette.secondary)
                Spacer()
                if !picture {
                    Button {
                        copyToPasteboard(code)
                        copied = true
                        Task { try? await Task.sleep(for: .seconds(1.5)); copied = false }
                    } label: {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc").font(.caption).foregroundStyle(Palette.secondary).hitTarget()
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("复制代码")
                }
            }
            .padding(.leading, 14)
            .padding(.trailing, 2)
            .padding(.vertical, picture ? 10 : 0)
            let lines = code.components(separatedBy: "\n")
            // Long lines wrap, as in the web app, rather than scrolling sideways.
            Text(expanded || lines.count <= cap ? code : lines.prefix(cap).joined(separator: "\n"))
                // A size down in a picture.
                .font(.system(picture ? .footnote : .subheadline, design: .monospaced))
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14)
                .padding(.bottom, lines.count > cap ? 4 : 12)
            if lines.count > cap {
                Button { expanded.toggle() } label: {
                    Text(expanded ? "收起" : "展开全部（\(lines.count) 行）").font(.caption).foregroundStyle(Palette.secondary).hitTarget()
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 14)
            }
        }
        .background(Palette.field, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

/// Wide content (a table, code) scrolls sideways on screen. In a picture it wraps instead: a
/// scroll view draws nothing into one.
struct SidewaysScroll<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.drawnAsPicture) private var picture

    var body: some View {
        if picture {
            content.fixedSize(horizontal: false, vertical: true)
        } else {
            ScrollView(.horizontal, showsIndicators: false) { content }
        }
    }
}

enum MarkdownBlock {
    typealias Item = MarkdownList.Item
    case heading(Int, String)
    case paragraph(String)
    /// The items of a list and of the lists inside it, each with its depth and mark.
    case list([Item])
    case quote(String)
    case code(String?, String)
    case table([[String]])
    case rule
    /// `$$ … $$` or `\[ … \]` on lines of its own.
    case math(String)
    /// `![alt](path)` naming a file, as the engine's prompt tells the model to show one.
    case image(alt: String, destination: String)

    static func parse(_ source: String) -> [MarkdownBlock] {
        var blocks: [MarkdownBlock] = []
        var lines = source.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")[...]
        var paragraph: [String] = []

        func flush() {
            if !paragraph.isEmpty { blocks.append(.paragraph(paragraph.joined(separator: "\n"))) }
            paragraph = []
        }

        while let line = lines.first {
            lines = lines.dropFirst()
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                flush()
                let fence = String(trimmed.prefix(3))
                let language = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                var code: [String] = []
                while let next = lines.first {
                    lines = lines.dropFirst()
                    if next.trimmingCharacters(in: .whitespaces).hasPrefix(fence) { break }
                    code.append(next)
                }
                blocks.append(.code(language.isEmpty ? nil : language, code.joined(separator: "\n")))
            } else if trimmed.isEmpty {
                flush()
            } else if let latex = MathSyntax.displayBlock(trimmed, &lines) {
                flush()
                blocks.append(.math(latex))
            } else if let hashes = trimmed.firstIndex(where: { $0 != "#" }), trimmed.hasPrefix("#"), trimmed[hashes] == " ", trimmed.distance(from: trimmed.startIndex, to: hashes) <= 6 {
                flush()
                blocks.append(.heading(trimmed.distance(from: trimmed.startIndex, to: hashes), String(trimmed[hashes...]).trimmingCharacters(in: .whitespaces)))
            } else if ["---", "***", "___"].contains(trimmed) {
                flush()
                blocks.append(.rule)
            } else if trimmed.hasPrefix(">") {
                flush()
                var quote = [String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)]
                while let next = lines.first, next.trimmingCharacters(in: .whitespaces).hasPrefix(">") {
                    lines = lines.dropFirst()
                    quote.append(String(next.trimmingCharacters(in: .whitespaces).dropFirst()).trimmingCharacters(in: .whitespaces))
                }
                blocks.append(.quote(quote.joined(separator: "\n")))
            } else if trimmed.hasPrefix("|"), let next = lines.first, next.contains("---") && next.contains("|") {
                flush()
                lines = lines.dropFirst()
                var rows = [MarkdownTable.cells(trimmed)]
                while let row = lines.first, row.trimmingCharacters(in: .whitespaces).hasPrefix("|") {
                    lines = lines.dropFirst()
                    rows.append(MarkdownTable.cells(row))
                }
                blocks.append(.table(rows))
            } else if let item = MarkdownList.item(line) {
                flush()
                var items = [item]
                while let next = lines.first, let more = MarkdownList.item(next) {
                    lines = lines.dropFirst()
                    items.append(more)
                }
                blocks.append(.list(MarkdownList.numbered(items)))
            } else if line.contains("!["), let pieces = splitImages(line) {
                for piece in pieces {
                    if case .paragraph(let text) = piece { paragraph.append(text) } else { flush(); blocks.append(piece) }
                }
            } else {
                paragraph.append(line)
            }
        }
        flush()
        return blocks
    }

    /// `![alt](path)`, `![alt](<path with spaces>)`, either with an optional "title".
    private static let imagePattern = try! NSRegularExpression(pattern: #"!\[([^\]\n]*)\]\(\s*(?:<([^>\n]+)>|([^()\s]+))(?:\s+"[^"\n]*")?\s*\)"#)

    /// A paragraph line cut at the file images in it: `.paragraph` for the text around
    /// them, `.image` for each. Nil when it has none. An image at a web address is left
    /// as text, so nothing is fetched just because a reply names a URL; so is one inside
    /// a code span, where the syntax is being quoted rather than used.
    private static func splitImages(_ line: String) -> [MarkdownBlock]? {
        let source = line as NSString
        var pieces: [MarkdownBlock] = []
        var cursor = 0
        for match in imagePattern.matches(in: line, range: NSRange(location: 0, length: source.length)) {
            let bracketed = match.range(at: 2)
            let destination = source.substring(with: bracketed.location != NSNotFound ? bracketed : match.range(at: 3))
            let scheme = destination.range(of: #"^[A-Za-z][A-Za-z0-9+.-]*:"#, options: .regularExpression).map { destination[$0].lowercased() }
            guard scheme == nil || scheme == "file:",
                  source.substring(to: match.range.location).filter({ $0 == "`" }).count.isMultiple(of: 2) else { continue }
            let before = source.substring(with: NSRange(location: cursor, length: match.range.location - cursor)).trimmingCharacters(in: .whitespaces)
            if !before.isEmpty { pieces.append(.paragraph(before)) }
            pieces.append(.image(alt: source.substring(with: match.range(at: 1)), destination: destination))
            cursor = match.range.location + match.range.length
        }
        guard cursor > 0 else { return nil }
        let rest = source.substring(from: cursor).trimmingCharacters(in: .whitespaces)
        if !rest.isEmpty { pieces.append(.paragraph(rest)) }
        return pieces
    }
}
