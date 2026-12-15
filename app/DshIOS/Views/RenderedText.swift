import SwiftUI
import UIKit

/// A reply's text as UIKit draws it, run for run as the timeline's `Text` does (`MathText`): for
/// text picked out in place (`InlineSelection`) and for 「选择文本」. What is copied or quoted from
/// it is the text as shown, as on the web, which quotes from the page and not from the Markdown:
/// no `**`, `#` or table bars, and a formula as its source.
@MainActor
enum RenderedText {
    /// On what stands for written text drawn otherwise (a formula's pictures): that text, once.
    static let source = NSAttributedString.Key("dsh.renderedSource")
    /// Drawn only, never copied: a link's site icon, the breaks between a formula's pieces.
    static let drawnOnly = NSAttributedString.Key("dsh.drawnOnly")
    /// On a picture `Text` draws lowered by `baselineOffset` (a formula's, a site icon): its line
    /// in `Text` still reaches its whole height above the baseline (`PickingTextView`, before iOS 18).
    static let lowered = NSAttributedString.Key("dsh.lowered")

    /// One formula's source: the pieces of one formula share it, so a selection through them gives it once.
    final class Source: NSObject {
        let text: String
        init(_ text: String) { self.text = text }
    }

    struct Style {
        var font: UIFont
        var color: UIColor
        var lineSpacing: CGFloat
        var dark: Bool
        /// The site's icon before each web link, as the replies have (`LinkIcons`).
        var linkMarks = true
    }

    /// The font of a reply's text at this style, as `Font` would pick it.
    static func font(_ style: UIFont.TextStyle, bold: Bool = false) -> UIFont {
        let font = UIFont.preferredFont(forTextStyle: style)
        guard bold, let descriptor = font.fontDescriptor.withSymbolicTraits(font.fontDescriptor.symbolicTraits.union(.traitBold)) else { return font }
        return UIFont(descriptor: descriptor, size: font.pointSize)
    }

    /// Lines as `Text` sets them: each as high as the font's own line, however the text view would
    /// set the Chinese in it (the fallback font's taller lines). A formula taller than that line
    /// makes its line taller, as in `Text`.
    static func lines(_ style: Style, tall: Bool = false) -> NSParagraphStyle {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = style.lineSpacing
        // Where `Text` breaks: Chinese words kept whole, as it does.
        paragraph.lineBreakStrategy = .standard
        paragraph.minimumLineHeight = style.font.lineHeight
        if !tall { paragraph.maximumLineHeight = style.font.lineHeight }
        return paragraph
    }

    /// Inline Markdown already parsed (`MarkdownCache.inline`), drawn as `MathText.text` draws it.
    static func inline(_ string: AttributedString, _ style: Style) -> NSMutableAttributedString {
        let result = NSMutableAttributedString()
        let base: [NSAttributedString.Key: Any] = [.font: style.font, .foregroundColor: style.color, .paragraphStyle: lines(style)]
        let size = style.font.pointSize
        var previousLink: URL?
        for run in string.runs {
            if style.linkMarks, let link = run.link, link != previousLink, let mark = linkMark(link, size: size, base: base) {
                result.append(mark)
            }
            previousLink = run.link
            if let formula = run[MathFormulaKey.self] {
                for _ in string[run.range].characters { result.append(self.formula(formula, size: size, style: style, base: base)) }
                continue
            }
            var attributes = base
            let intent = run.inlinePresentationIntent ?? []
            var traits: UIFontDescriptor.SymbolicTraits = []
            if intent.contains(.stronglyEmphasized) { traits.insert(.traitBold) }
            if intent.contains(.emphasized) { traits.insert(.traitItalic) }
            var font = intent.contains(.code)
                ? UIFont.monospacedSystemFont(ofSize: UIFont.preferredFont(forTextStyle: .callout).pointSize, weight: .regular)
                : style.font
            if !traits.isEmpty, let descriptor = font.fontDescriptor.withSymbolicTraits(font.fontDescriptor.symbolicTraits.union(traits)) {
                font = UIFont(descriptor: descriptor, size: font.pointSize)
            }
            attributes[.font] = font
            if intent.contains(.strikethrough) { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            if let background = run.backgroundColor { attributes[.backgroundColor] = UIColor(background) }
            if let link = run.link { attributes[.link] = link }
            result.append(NSAttributedString(string: String(string[run.range].characters), attributes: attributes))
        }
        // A formula taller than the line: its line grows.
        var tall = false
        result.enumerateAttribute(.attachment, in: NSRange(location: 0, length: result.length)) { value, _, stop in
            if let attachment = value as? NSTextAttachment, attachment.bounds.height > style.font.lineHeight { tall = true; stop.pointee = true }
        }
        if tall { result.addAttribute(.paragraphStyle, value: lines(style, tall: true), range: NSRange(location: 0, length: result.length)) }
        return result
    }

    /// Plain text (a user's message), in the style given.
    static func plain(_ text: String, _ style: Style) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [.font: style.font, .foregroundColor: style.color, .paragraphStyle: lines(style)])
    }

    /// A whole reply for 「选择文本」: its blocks one after another as text, laid out as text can be
    /// (lists indented, code in its own font, a table's cells set apart by tabs). Pictures of
    /// files and Mini App cards are left as their names.
    static func document(_ markdown: String, dark: Bool) -> NSAttributedString {
        let ink = UIColor(Palette.ink), secondary = UIColor(Palette.secondary)
        let result = NSMutableAttributedString()
        let body = Style(font: font(.body), color: ink, lineSpacing: 4, dark: dark)
        func add(_ block: NSAttributedString, indent: CGFloat = 0, hanging: CGFloat = 0, spacing: CGFloat = 10) {
            if result.length > 0 { result.append(NSAttributedString(string: "\n", attributes: [.font: body.font])) }
            let start = result.length
            result.append(block)
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = 4
            paragraph.paragraphSpacing = spacing
            paragraph.firstLineHeadIndent = indent
            paragraph.headIndent = indent + hanging
            result.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: start, length: result.length - start))
        }
        for block in MarkdownCache.blocks(markdown) {
            switch block {
            case .heading(let level, let text):
                let style = level == 1 ? UIFont.TextStyle.title2 : level == 2 ? .title3 : .headline
                add(inline(MarkdownCache.inline(text), Style(font: font(style, bold: level <= 2), color: ink, lineSpacing: 4, dark: dark)))
            case .paragraph(let text):
                if let app = MiniAppCard.linkedApp(text) {
                    add(NSAttributedString(string: app.title, attributes: [.font: body.font, .foregroundColor: ink]))
                } else {
                    add(inline(MarkdownCache.inline(text), body))
                }
            case .list(let items):
                for (index, item) in items.enumerated() {
                    let mark = item.mark
                    let line = NSMutableAttributedString(string: mark + " ", attributes: [.font: body.font, .foregroundColor: secondary, drawnOnly: true])
                    line.append(inline(MarkdownCache.inline(item.text), body))
                    let markWidth = (mark + " " as NSString).size(withAttributes: [.font: body.font]).width
                    add(line, indent: CGFloat(item.indent) * 14, hanging: markWidth, spacing: index == items.count - 1 ? 10 : 4)
                }
            case .quote(let text):
                add(inline(MarkdownCache.inline(text), Style(font: body.font, color: secondary, lineSpacing: 4, dark: dark)), indent: 12)
            case .code(_, let code):
                let mono = UIFont.monospacedSystemFont(ofSize: UIFont.preferredFont(forTextStyle: .footnote).pointSize, weight: .regular)
                add(NSAttributedString(string: code, attributes: [.font: mono, .foregroundColor: ink, .backgroundColor: UIColor(Palette.field)]))
            case .table(let rows):
                let cell = font(.callout)
                let table = NSMutableAttributedString()
                for (index, row) in rows.enumerated() {
                    if index > 0 { table.append(NSAttributedString(string: "\n")) }
                    for (column, text) in row.enumerated() {
                        if column > 0 { table.append(NSAttributedString(string: "\t")) }
                        table.append(inline(MarkdownCache.inline(text), Style(font: index == 0 ? font(.callout, bold: true) : cell, color: ink, lineSpacing: 4, dark: dark, linkMarks: false)))
                    }
                }
                add(table)
            case .rule:
                continue
            case .math(let latex):
                add(formula(.init(latex: latex, display: true, source: "$$\(latex)$$"), size: body.font.pointSize, style: body, base: [.font: body.font, .foregroundColor: ink]))
            case .image(let alt, let destination):
                let name = alt.isEmpty ? URL(fileURLWithPath: destination).lastPathComponent : alt
                add(NSAttributedString(string: name, attributes: [.font: body.font, .foregroundColor: secondary]))
            }
        }
        return result
    }

    /// A table as a copy gives it: its cells as written, a tab between them, a line for each row.
    static func table(_ rows: [[String]], dark: Bool) -> String {
        let style = Style(font: font(.callout), color: .label, lineSpacing: 4, dark: dark, linkMarks: false)
        return rows.map { row in
            row.map { cell in
                let shown = inline(MarkdownCache.inline(cell), style)
                return written(shown, range: NSRange(location: 0, length: shown.length))
            }
            .joined(separator: "\t")
        }
        .joined(separator: "\n")
    }

    /// The text of a range as written: a formula as its source, icons left out.
    static func written(_ text: NSAttributedString, range: NSRange) -> String {
        var out = ""
        var last: Source?
        text.enumerateAttributes(in: range) { attributes, part, _ in
            if attributes[drawnOnly] != nil { return }
            if let source = attributes[source] as? Source {
                if source !== last { out += source.text }
                last = source
                return
            }
            last = nil
            out += (text.string as NSString).substring(with: part)
        }
        return out
    }

    private static func formula(_ formula: MathSyntax.Formula, size: CGFloat, style: Style, base: [NSAttributedString.Key: Any]) -> NSAttributedString {
        guard let math = MathTypesetter.typeset(formula, size: size) else {
            var attributes = base
            attributes[.font] = UIFont.monospacedSystemFont(ofSize: size * 0.9, weight: .regular)
            return NSAttributedString(string: formula.source, attributes: attributes)
        }
        let source = Source(formula.source)
        let result = NSMutableAttributedString()
        for (index, piece) in math.picture(dark: style.dark).parts.enumerated() {
            // A zero-width space: the line may end there, as in the timeline.
            if index > 0 {
                var space = base
                space[drawnOnly] = true
                result.append(NSAttributedString(string: "\u{200B}", attributes: space))
            }
            let attachment = NSTextAttachment()
            attachment.image = math.tinted ? piece.withTintColor(style.color, renderingMode: .alwaysOriginal) : piece
            attachment.bounds = CGRect(x: 0, y: -math.descent, width: piece.size.width, height: piece.size.height)
            let picture = NSMutableAttributedString(attachment: attachment)
            picture.addAttributes(base, range: NSRange(location: 0, length: picture.length))
            picture.addAttribute(self.source, value: source, range: NSRange(location: 0, length: picture.length))
            picture.addAttribute(lowered, value: true, range: NSRange(location: 0, length: picture.length))
            result.append(picture)
        }
        return result
    }

    private static func linkMark(_ url: URL, size: CGFloat, base: [NSAttributedString.Key: Any]) -> NSAttributedString? {
        guard url.scheme == "https" || url.scheme == "http" else { return nil }
        let attachment = NSTextAttachment()
        let tile = LinkIcons.shared.tile(for: url)
        if let tile {
            let side = (size * 1.05).rounded()
            attachment.image = tile
            attachment.bounds = CGRect(x: 0, y: -side * 0.18, width: side, height: side)
        } else {
            let symbol = UIImage(systemName: "globe", withConfiguration: UIImage.SymbolConfiguration(pointSize: size * 0.85))?
                .withTintColor(UIColor(Palette.link), renderingMode: .alwaysOriginal)
            attachment.image = symbol
            if let symbol { attachment.bounds = CGRect(x: 0, y: -(symbol.baselineOffsetFromBottom ?? 0), width: symbol.size.width, height: symbol.size.height) }
        }
        let mark = NSMutableAttributedString(attachment: attachment)
        mark.append(NSAttributedString(string: "\u{2009}"))
        var attributes = base
        attributes[drawnOnly] = true
        mark.addAttributes(attributes, range: NSRange(location: 0, length: mark.length))
        if tile != nil { mark.addAttribute(lowered, value: true, range: NSRange(location: 0, length: 1)) }
        return mark
    }
}
