import SwiftUI
import UIKit
import Combine

/// Text picked out in place (#366): a double tap on a message turns its text into a text view,
/// the word under the finger selected, as a double tap does in any text on the phone; the
/// selection's menu offers 「引用」. Not in a Bot's chat or a group: a member's word is answered
/// whole there, from its long press (`ConversationView` gives them no `InlineSelection`).
/// One message at a time: every other one stays drawn as `Text`, so a long conversation costs
/// what it did before. A tap outside, or a tap that leaves nothing selected, turns it back.
///
/// A message is a group (a turn, a bubble, a member's reply); a group has blocks of text
/// (`MarkdownView`s) and is watched through its own slot, so picking in one redraws that one
/// message and no other. A block is one text view, all its paragraphs in it, so a selection runs
/// on from one paragraph into the next (`pickedBlock`).
@MainActor
final class InlineSelection {
    @MainActor
    final class Slot: ObservableObject  {
        /// The block whose text is picked from; nil when the message is drawn as usual.
        fileprivate(set) var block: String?
    }

    /// What to select once the text views are laid out: the word under the double tap, or, from
    /// `PickProbe`, given words.
    enum Target {
        case tap
        case words(String)
    }

    private var slots: [String: Slot] = [:]
    private var group: String?
    private var pending: Target?
    /// Where the last tap on the timeline was, in the window: the double tap on a message only says
    /// which message (`doubleTapToPick`).
    private var lastTap: CGPoint?
    private var views: [Weak] = []

    private struct Weak { weak var view: PickingTextView? }

    /// A message is being picked from: its text view is the first responder, and a tap that
    /// would put the keyboard away leaves it be.
    var isActive: Bool { group != nil }

    func slot(_ group: String) -> Slot {
        if let slot = slots[group] { return slot }
        let slot = Slot()
        slots[group] = slot
        return slot
    }

    /// A double tap on a block.
    func activate(group: String, block: String, target: Target) {
        // Already picking there: the text view takes the double tap itself.
        if self.group == group, slots[group]?.block == block { return }
        clear()
        self.group = group
        pending = target
        slot(group).block = block
        // A double tap off the text (on a code block, between paragraphs): nothing to select there.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self, self.group == group, self.pending != nil else { return }
            self.clear()
        }
    }

    func clear() {
        guard let group else { return }
        slots[group]?.block = nil
        for view in views.compactMap(\.view) where view.isFirstResponder { view.resignFirstResponder() }
        self.group = nil
        pending = nil
        views = []
    }

    /// A tap on the timeline: outside the text picked from, it lets go.
    func tapped(at point: CGPoint) {
        lastTap = point
        // The second tap of the double tap that started it.
        guard group != nil, pending == nil else { return }
        if views.contains(where: { $0.view.map { $0.holds($0.convert(point, from: nil)) } ?? false }) { return }
        clear()
    }

    func register(_ view: PickingTextView) {
        views.removeAll { $0.view == nil }
        views.append(Weak(view: view))
    }

    /// Laid out: the view under the double tap selects the word there.
    func laidOut(_ view: PickingTextView) {
        guard let pending, view.window != nil, !view.bounds.isEmpty else { return }
        switch pending {
        case .tap:
            guard let point = lastTap, let local = view.tapTarget(view.convert(point, from: nil)) else { return }
            self.pending = nil
            view.selectWord(at: local)
        case .words(let words):
            let range = (view.text as NSString).range(of: words)
            guard range.location != NSNotFound else { return }
            self.pending = nil
            view.selectCharacters(range)
        }
    }

    /// A view's selection went empty: the message lets go once none of its views has one.
    func emptied() {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.group != nil, self.pending == nil else { return }
            if !self.views.contains(where: { ($0.view?.selectedRange.length ?? 0) > 0 }) { self.clear() }
        }
    }
}

extension EnvironmentValues {
    /// The timeline's, where messages can be picked from in place; nil elsewhere.
    @Entry var inlineSelection: InlineSelection?
    /// The message the text below belongs to (`InlineSelection`).
    @Entry var selectionGroup: String?
    /// The block of a reply being picked from, which its runs of text say where they are to (`pickedBlock`).
    @Entry var pickedRuns: PickedRuns?
}

/// Whether the message this view belongs to is being picked from: its long-press menu steps
/// aside meanwhile, the long press being the text view's.
@MainActor
struct PickingState {
    let selection: InlineSelection?
    let group: String?

    var active: Bool {
        guard let selection, let group else { return false }
        return selection.slot(group).block != nil
    }

    func block(_ id: String?) -> Bool {
        guard let selection, let group, let id else { return false }
        return selection.slot(group).block == id
    }
}

extension View {
    /// A double tap on the text of a message starts picking from it; where in it, the timeline's
    /// own tap says (`InlineSelection.tapped`). Every message of a long conversation has one, so it
    /// is the lightest there is: always there, switched off where there is nothing to pick from (a
    /// choice between being there or not costs frames when it scrolls, and so does a tap that
    /// tracks where it is).
    func doubleTapToPick(_ selection: InlineSelection?, group: String?, block: String?) -> some View {
        simultaneousGesture(TapGesture(count: 2).onEnded {
            guard let selection, let group, let block else { return }
            selection.activate(group: group, block: block, target: .tap)
        }, including: selection != nil && group != nil && block != nil ? .all : .subviews)
    }

    /// Text picked from in place: the `Text` stays where it was, unseen, and the same words in a
    /// text view lie over it, so the message neither moves nor changes size. (Laid out on its own,
    /// a text view sets Chinese in taller lines and breaks lines around a formula differently.)
    /// `tint`: the selection's colour where the app's ink would not show (a Bot's coloured bubble).
    func pickedOver(_ text: NSAttributedString, lineLimit: Int? = nil, tint: UIColor? = nil) -> some View {
        PickedOver(content: self, text: text, lineLimit: lineLimit, tint: tint)
    }

    /// A block of a reply picked from as one (`MarkdownView`): one text view over all of it, as
    /// `pickedOver` lays one over a passage, its paragraphs one after another in it, each set where
    /// its `Text` is (`pickedRun`). What isn't text (a code block, a table, a formula on its own
    /// lines: `pickedPart`) is one character in it as big as that is, which draws nothing. So a
    /// selection runs on from one paragraph into the next, as in a page, and takes a code block
    /// whole on its way; a copy has the code as written.
    func pickedBlock(_ parts: [PickedRuns.Part]) -> some View {
        PickedBlockOver(content: self, parts: parts)
    }

    /// The `Text` of a block's run `index` (`pickedBlock`): unseen, the text view drawing its words.
    func pickedRun(_ index: Int) -> some View {
        PickedRun(content: self, index: index)
    }

    /// Text that may be picked from in place (`pickedBlock`), set in lines before it is picked as it
    /// is while picked. Picked, the `Text` is drawn by a `TextRenderer` to learn where its lines are,
    /// and laid out for a renderer, text in more than one font (inline code, a bold word, a link's
    /// icon) breaks its lines otherwise than plain `Text` does (iOS 18 to 26: a word or a comma further
    /// on, or back; iOS 27: plain `Text` balances its lines, a renderer's only in one font). Drawn so
    /// from the start, no line of a reply moves when a word in it is picked. Before iOS 18 there
    /// is no renderer.
    @ViewBuilder
    func setAsPicked(_ pickable: Bool) -> some View {
        if #available(iOS 18, *), pickable {
            textRenderer(PlainLines())
        } else {
            self
        }
    }
}

/// What isn't text in a block picked from (`pickedBlock`): it says where it is.
struct PickedPart: ViewModifier {
    let index: Int
    @Environment(\.pickedRuns) private var runs

    func body(content: Content) -> some View {
        let runs = runs
        content.onGeometryChange(for: CGRect.self) { $0.frame(in: .named(PickedRuns.space)) } action: { runs?.place(index, at: $0) }
    }
}

/// Draws the lines as `Text` would: only so that they are set as a renderer sets them (`setAsPicked`).
@available(iOS 18, *)
private struct PlainLines: TextRenderer {
    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        for line in layout { context.draw(line) }
    }
}

#if DEBUG
/// `-dshPick <words>`: four seconds after the first message with these words is drawn (the engine
/// starting and the conversation loading come first), they are picked out as a double tap would,
/// for the simulators a script can't double-tap on (before iOS 27).
@MainActor
enum PickProbe {
    static let words = UserDefaults.standard.string(forKey: "dshPick")
    private static var armed = false

    /// From the body of text that can be picked from.
    static func offer(_ text: String, selection: InlineSelection?, group: String?, block: String?) {
        guard let words, !armed, let selection, let group, let block, text.contains(words) else { return }
        armed = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { selection.activate(group: group, block: block, target: .words(words)) }
    }
}
#endif

/// The `Text` unseen and the text view over it (`pickedOver`).
private struct PickedOver<Content: View>: View {
    let content: Content
    let text: NSAttributedString
    let lineLimit: Int?
    let tint: UIColor?
    @State private var runs = PickedRuns(whole: true)

    var body: some View {
        Group {
            if #available(iOS 18, *) {
                // Drawn by a renderer that draws nothing, only to learn where its lines are.
                content.textRenderer(TextLineReader(lines: runs.textLines(0))).accessibilityHidden(true)
            } else {
                content.hidden()
            }
        }
        .overlay(alignment: .topLeading) {
            PickableText(text: text, runs: runs, layout: [.init(range: NSRange(location: 0, length: text.length))],
                         lineLimit: lineLimit, tint: tint)
        }
    }
}

/// A block's text views unseen, and one text view over all of them (`pickedBlock`).
private struct PickedBlockOver<Content: View>: View {
    let content: Content
    let parts: [PickedRuns.Part]
    @State private var runs = PickedRuns(whole: false)

    var body: some View {
        let joined = PickedRuns.join(parts)
        content
            .environment(\.pickedRuns, runs)
            .coordinateSpace(name: PickedRuns.space)
            .overlay(alignment: .topLeading) {
                PickableText(text: joined.text, runs: runs, layout: joined.runs)
            }
    }
}

/// A run of a block picked from: its `Text` unseen, and where it is and how it set its lines told.
private struct PickedRun<Content: View>: View {
    let content: Content
    let index: Int
    @Environment(\.pickedRuns) private var runs

    var body: some View {
        let runs = runs
        Group {
            if #available(iOS 18, *), let runs {
                // Drawn by a renderer that draws nothing, only to learn where its lines are.
                content.textRenderer(TextLineReader(lines: runs.textLines(index)))
            } else {
                content.hidden()
            }
        }
        .accessibilityHidden(true)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(PickedRuns.space)) } action: { runs?.place(index, at: $0) }
    }
}

/// What a text view picked from is set from: its runs of text, and where the `Text`s they stand
/// for are and set their lines. One run, the whole view, for a passage (`pickedOver`); a reply's
/// paragraphs, and what lies between them, each where it is in the block, for a block (`pickedBlock`).
@MainActor
final class PickedRuns {
    /// The coordinate space of a block picked from: where its runs are, and where its text view lies.
    nonisolated static let space = "pickedRuns"

    /// A block picked from, in order.
    enum Part {
        case text(NSAttributedString)
        /// Not text (a code block): what a copy of it gives.
        case object(String)
    }

    /// A run of the text: a paragraph, or the one character standing for what isn't text.
    struct Run: Equatable {
        var range: NSRange
        var object = false
    }

    /// One run filling the view (`pickedOver`), not runs set where they are in a block.
    let whole: Bool
    /// The text's runs, set with the text (`PickableText`).
    var runs: [Run] = []
    private var frames: [Int: CGRect] = [:]
    private var lines: [Int: TextLines] = [:]
    /// Not waited for any longer: what hasn't said where it is by now won't (drawn before, and not again).
    private var settled = false
    fileprivate weak var view: PickingTextView?

    init(whole: Bool) { self.whole = whole }

    /// The text of a block's parts, one after another with a line break between, and its runs.
    static func join(_ parts: [Part]) -> (text: NSAttributedString, runs: [Run]) {
        let text = NSMutableAttributedString()
        var runs: [Run] = []
        for part in parts {
            if text.length > 0 {
                // In the font and lines of the run before, whose last line it ends.
                var attributes = text.attributes(at: text.length - 1, effectiveRange: nil)
                for key: NSAttributedString.Key in [.attachment, .link, .backgroundColor, .strikethroughStyle,
                                                    RenderedText.source, RenderedText.drawnOnly, RenderedText.lowered] {
                    attributes[key] = nil
                }
                text.append(NSAttributedString(string: "\n", attributes: attributes))
            }
            let start = text.length
            switch part {
            case .text(let string):
                text.append(string)
                runs.append(Run(range: NSRange(location: start, length: string.length)))
            case .object(let written):
                let object = NSMutableAttributedString(attachment: BlankAttachment())
                object.addAttributes([.font: RenderedText.font(.body), RenderedText.source: RenderedText.Source(written)],
                                     range: NSRange(location: 0, length: object.length))
                text.append(object)
                runs.append(Run(range: NSRange(location: start, length: object.length), object: true))
            }
        }
        return (text, runs)
    }

    /// Where the `Text` of run `index` set its lines (`TextLineReader`).
    func textLines(_ index: Int) -> TextLines {
        if let found = lines[index] { return found }
        let made = TextLines()
        made.changed = { [weak self] in self?.view?.runsChanged() }
        lines[index] = made
        return made
    }

    func lines(of index: Int) -> [TextLines.Line]? { lines[index]?.lines }

    func frame(of index: Int) -> CGRect? { frames[index] }

    func place(_ index: Int, at frame: CGRect) {
        guard frames[index] != frame else { return }
        frames[index] = frame
        view?.runsChanged()
    }

    /// Every run is where it will stay: where it is and its lines are known, or won't be.
    var ready: Bool {
        if settled { return true }
        for (index, run) in runs.enumerated() {
            if !whole, frames[index] == nil { return false }
            if #available(iOS 18, *), !run.object, lines[index]?.lines == nil { return false }
        }
        return true
    }

    /// The text view in place: it is set from what is known, and soon from what is known by then.
    fileprivate func attach(_ view: PickingTextView) {
        self.view = view
        view.runsChanged()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self, !self.settled else { return }
            self.settled = true
            self.view?.runsChanged()
        }
    }
}

/// Draws nothing: it stands for what is drawn under it (`PickedRuns.Part.object`), as big as that is.
final class BlankAttachment: NSTextAttachment {
    private static let clear = UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1)).image { _ in }

    override func image(forBounds imageBounds: CGRect, textContainer: NSTextContainer?, characterIndex charIndex: Int) -> UIImage? {
        Self.clear
    }
}

/// Leaves the shade behind inline code out where the text is selected. TextKit 1 draws a
/// background with the text, over the selection's highlight: selected code looked unselected
/// (plain to see in dark mode). It also keeps the shade as wide as `Text` draws it.
final class PickingLayoutManager: NSLayoutManager {
    /// What is selected, as shown (`PickingTextView.selectionMoved`).
    var selected = NSRange(location: 0, length: 0)
    /// A shade as high as its glyphs, as TextKit 2 and `Text` draw it, not its whole line with the
    /// line spacing under it (「选择文本」, whose lines are TextKit's own).
    var shadesGlyphs = false
    private var origin = CGPoint.zero

    override func drawBackground(forGlyphRange glyphsToShow: NSRange, at origin: CGPoint) {
        self.origin = origin
        super.drawBackground(forGlyphRange: glyphsToShow, at: origin)
    }

    override func fillBackgroundRectArray(_ rectArray: UnsafePointer<CGRect>, count rectCount: Int,
                                          forCharacterRange charRange: NSRange, color: UIColor) {
        guard let container = textContainers.first else {
            return super.fillBackgroundRectArray(rectArray, count: rectCount, forCharacterRange: charRange, color: color)
        }
        let glyphs = glyphRange(forCharacterRange: charRange, actualCharacterRange: nil)
        let font = textStorage?.attribute(.font, at: charRange.location, effectiveRange: nil) as? UIFont
        let rects = (0..<rectCount).map { index -> CGRect in
            var rect = rectArray[index]
            var line = NSRange(location: 0, length: 0)
            let glyph = glyphIndex(for: CGPoint(x: rect.midX - origin.x, y: rect.midY - origin.y), in: container)
            let fragment = lineFragmentRect(forGlyphAt: glyph, effectiveRange: &line)
            // No wider than its glyphs on the line: TextKit fills code going on to the next line out
            // to the line's end, where `Text` stops after its last glyph.
            let onLine = NSIntersectionRange(line, glyphs)
            if onLine.length > 0 {
                let drawn = boundingRect(forGlyphRange: onLine, in: container)
                rect.size.width = max(0, min(rect.maxX, origin.x + drawn.maxX) - rect.minX)
            }
            if shadesGlyphs, let font {
                let baseline = origin.y + fragment.minY + location(forGlyphAt: glyph).y
                rect = CGRect(x: rect.minX, y: baseline - font.ascender, width: rect.width, height: font.ascender - font.descender)
            }
            return rect
        }
        let overlap = NSIntersectionRange(charRange, selected)
        var holes: [CGRect] = []
        if overlap.length > 0 {
            enumerateEnclosingRects(forGlyphRange: glyphRange(forCharacterRange: overlap, actualCharacterRange: nil),
                                    withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0), in: container) { rect, _ in
                holes.append(rect.offsetBy(dx: self.origin.x, dy: self.origin.y))
            }
        }
        // Each rect less what is selected on its line, left and right of it.
        var kept: [CGRect] = []
        for rect in rects {
            var pieces = [rect]
            for hole in holes {
                pieces = pieces.flatMap { piece -> [CGRect] in
                    guard hole.minY < piece.maxY, hole.maxY > piece.minY, hole.minX < piece.maxX, hole.maxX > piece.minX
                    else { return [piece] }
                    var left: [CGRect] = []
                    if hole.minX > piece.minX {
                        left.append(CGRect(x: piece.minX, y: piece.minY, width: hole.minX - piece.minX, height: piece.height))
                    }
                    if hole.maxX < piece.maxX {
                        left.append(CGRect(x: hole.maxX, y: piece.minY, width: piece.maxX - hole.maxX, height: piece.height))
                    }
                    return left
                }
            }
            kept += pieces
        }
        guard !kept.isEmpty else { return }
        super.fillBackgroundRectArray(kept, count: kept.count, forCharacterRange: charRange, color: color)
    }
}

/// Where the `Text` under a text view set its lines: where in the text each starts, its baseline
/// and its height. The text view sets its lines the same, and the words stay where they were.
/// TextKit would set them otherwise: it fills each line in turn, where `Text` evens out a
/// paragraph's lines (on iOS 27 it ends a Chinese line a word early rather than leave a short
/// last line), and it makes a line with a formula's picture in it less tall than `Text` does.
/// Before iOS 18 nothing reads them: the text view breaks its lines as it would, and makes each
/// as high as `Text` makes it (`PickingTextView.textHeights`).
@MainActor
final class TextLines {
    /// Where a line starts and ends is counted from the start of its paragraph, as `Text.Layout`
    /// counts it: after a line break in the text it counts from 0 again (`PickingTextView.fromStart`).
    struct Line: Equatable {
        var start: Int
        /// Just past the last character drawn on it.
        var end: Int
        var baseline: CGFloat
        var ascent: CGFloat
        var descent: CGFloat
    }

    private(set) var lines: [Line]?
    /// Told when they change.
    var changed: (() -> Void)?

    func update(_ new: [Line]) {
        guard new != lines else { return }
        lines = new
        changed?()
    }
}

@available(iOS 18, *)
private struct TextLineReader: TextRenderer {
    let lines: TextLines

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        var found: [TextLines.Line] = []
        var first: Text.Layout.CharacterIndex?
        for line in layout {
            let indices = line.flatMap(\.characterIndices)
            guard let start = indices.min(), let last = indices.max() else { continue }
            if first == nil { first = start }
            guard let first else { continue }
            let bounds = line.typographicBounds
            found.append(.init(start: first.distance(to: start), end: first.distance(to: last) + 1,
                               baseline: bounds.origin.y, ascent: bounds.ascent, descent: bounds.descent))
        }
        let lines = self.lines, settled = found
        if Thread.isMainThread {
            MainActor.assumeIsolated { lines.update(settled) }
        } else {
            DispatchQueue.main.async { lines.update(settled) }
        }
    }
}

/// Text that can be picked from, in the frame of the `Text` it stands in for (`pickedOver`), or of
/// the block whose text it is (`pickedBlock`).
struct PickableText: UIViewRepresentable {
    let text: NSAttributedString
    var runs: PickedRuns?
    /// The runs of `text` (`PickedRuns.runs`).
    var layout: [PickedRuns.Run] = []
    /// A folded message's lines, cut off as its `Text` was.
    var lineLimit: Int?
    var tint: UIColor?
    @Environment(\.inlineSelection) private var selection
    @Environment(\.conversationActions) private var actions
    @Environment(\.openURL) private var openURL

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> PickingTextView {
        // TextKit 1: it keeps to the line height given; TextKit 2 sets a line with Chinese in it
        // as tall as the fallback font's line, and the lines would drift from the `Text` below.
        // In a container that can give each line its own width and place (`LineWidthsContainer`).
        let storage = NSTextStorage()
        let manager = PickingLayoutManager()
        storage.addLayoutManager(manager)
        let container = LineWidthsContainer(size: CGSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        manager.addTextContainer(container)
        let view = PickingTextView(frame: .zero, textContainer: container)
        view.delegate = context.coordinator
        view.isEditable = false
        view.isSelectable = true
        view.isScrollEnabled = false
        view.backgroundColor = .clear
        // A line or a formula a little lower than the `Text` had it still shows.
        view.clipsToBounds = false
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.linkTextAttributes = [.foregroundColor: UIColor(Palette.link)]
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.attributedText = text
        context.coordinator.shown = text.string
        context.coordinator.pictures = Self.pictures(text)
        view.textContainer.maximumNumberOfLines = lineLimit ?? 0
        view.textContainer.lineBreakMode = lineLimit == nil ? .byWordWrapping : .byTruncatingTail
        view.tintColor = tint
        view.selection = selection
        if let runs {
            runs.runs = layout
            view.runs = runs
            view.layoutManager.delegate = view
            runs.attach(view)
        }
        selection?.register(view)
        return view
    }

    func updateUIView(_ view: PickingTextView, context: Context) {
        context.coordinator.actions = actions
        context.coordinator.openURL = openURL
        view.selection = selection
        // Set again only when the words change: each pass makes the text anew (its pictures new
        // objects), and setting it would take away what the reader has selected.
        let pictures = Self.pictures(text)
        if context.coordinator.shown != text.string {
            view.attributedText = text
            context.coordinator.shown = text.string
            context.coordinator.pictures = pictures
            runs?.runs = layout
            if view.runs != nil { view.textLinesChanged() }
        } else if context.coordinator.pictures != pictures {
            // The same words with other pictures (a site's icon arrived in place of the globe):
            // changed where they are, and what is selected stays.
            context.coordinator.pictures = pictures
            view.textStorage.beginEditing()
            text.enumerateAttributes(in: NSRange(location: 0, length: text.length)) { attributes, range, _ in
                // A block's stand-ins for what isn't text keep the size they were given.
                if attributes[.attachment] is BlankAttachment { return }
                view.textStorage.setAttributes(attributes, range: range)
            }
            view.textStorage.endEditing()
            if view.runs != nil { view.textLinesChanged() }
        }
        view.textContainer.maximumNumberOfLines = lineLimit ?? 0
        view.textContainer.lineBreakMode = lineLimit == nil ? .byWordWrapping : .byTruncatingTail
    }

    /// The size of each picture in the text: what tells one picture from the one it replaces.
    private static func pictures(_ text: NSAttributedString) -> [CGRect] {
        var pictures: [CGRect] = []
        text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.length)) { value, _, _ in
            if let attachment = value as? NSTextAttachment, !(attachment is BlankAttachment) { pictures.append(attachment.bounds) }
        }
        return pictures
    }

    /// The frame of the `Text` under it, and taller where its own lines need it: a text view
    /// leaves the line spacing under its last line too, and a line past its frame takes no touches.
    func sizeThatFits(_ proposal: ProposedViewSize, uiView view: PickingTextView, context: Context) -> CGSize? {
        let width = proposal.width.map { $0.isFinite ? $0 : CGFloat.greatestFiniteMagnitude } ?? .greatestFiniteMagnitude
        let fitted = view.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        guard width < .greatestFiniteMagnitude, let height = proposal.height, height.isFinite else { return fitted }
        return CGSize(width: width, height: max(height, ceil(fitted.height)))
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var shown = ""
        var pictures: [CGRect] = []
        var actions = ConversationActions()
        var openURL: OpenURLAction?

        func textView(_ textView: UITextView, editMenuForTextIn range: NSRange, suggestedActions: [UIMenuElement]) -> UIMenu? {
            guard let view = textView as? PickingTextView else { return nil }
            return UIMenu(children: view.quoteActions(quote: actions.quote) + suggestedActions)
        }

        func textViewDidChangeSelection(_ textView: UITextView) {
            guard let view = textView as? PickingTextView else { return }
            view.selectionMoved()
            guard view.selectedRange.length == 0 else { return }
            view.selection?.emptied()
        }

        @available(iOS 17.0, *)
        func textView(_ textView: UITextView, primaryActionFor textItem: UITextItem, defaultAction: UIAction) -> UIAction? {
            guard case .link(let url) = textItem.content, let openURL else { return defaultAction }
            return UIAction { _ in openURL(url) }
        }

        /// iOS 16：链接点按走旧 delegate（UITextItem 与 primaryActionFor 都是 iOS 17 API）。
        func textView(_ textView: UITextView, shouldInteractWith URL: URL, in characterRange: NSRange, interaction: UITextItemInteraction) -> Bool {
            guard let openURL else { return true }
            openURL(URL)
            return false
        }
    }
}

/// A text container that gives a line the width set for the character it starts with (`widths`),
/// and itself as wide as it is to any other; and that sets the lines of a run of text where the
/// run is (`columns`: a block picked from, its paragraphs one under another, a list's indented).
final class LineWidthsContainer: NSTextContainer {
    struct Column {
        /// The run's characters, and the line break after them.
        var range: NSRange
        var x: CGFloat
        var width: CGFloat
    }

    var widths: [Int: CGFloat] = [:]
    var columns: [Column] = []

    override var isSimpleRectangularTextContainer: Bool { widths.isEmpty && columns.isEmpty && super.isSimpleRectangularTextContainer }

    override func lineFragmentRect(forProposedRect proposedRect: CGRect, at characterIndex: Int,
                                   writingDirection baseWritingDirection: NSWritingDirection,
                                   remaining remainingRect: UnsafeMutablePointer<CGRect>?) -> CGRect {
        if let column = columns.first(where: { NSLocationInRange(characterIndex, $0.range) }) {
            remainingRect?.pointee = .zero
            return CGRect(x: column.x, y: proposedRect.minY, width: widths[characterIndex] ?? column.width, height: proposedRect.height)
        }
        var rect = super.lineFragmentRect(forProposedRect: proposedRect, at: characterIndex,
                                          writingDirection: baseWritingDirection, remaining: remainingRect)
        if let width = widths[characterIndex], !rect.isEmpty { rect.size.width = width }
        return rect
    }
}

/// A text view whose copy and quote give the text as written (`RenderedText.written`).
final class PickingTextView: UITextView, UIEditMenuInteractionDelegate, NSLayoutManagerDelegate {
    weak var selection: InlineSelection?
    /// Its runs of text, and where the `Text`s they stand for are (`PickedRuns`); nil in 「选择文本」.
    var runs: PickedRuns?
    /// Each run as last laid out (`textLinesChanged`). (Optional: `init(usingTextLayoutManager:)`
    /// leaves a subclass's stored properties zeroed, not at their initial values.)
    private var regions: [Region]?
    /// The lines of the `Text`s under it, by where they start, where they are of this text.
    private var placed: [Int: Placement]?
    /// The width the lines were last set at (`textLinesChanged`). (Zeroed: no width yet.)
    private var linesWidth: CGFloat = 0
    /// How much wider than the view a line is laid out that `LineWidthsContainer` has no width for
    /// (`textLinesChanged`), in a view of one run. (Zeroed: as wide as the view.)
    private var reach: CGFloat = 0
    /// The runs changed: they are set anew at the next layout pass (`runsChanged`).
    private var runsPending = false
    /// What inline code's shade was last left out of (`selectionMoved`). (Zeroed: nothing.)
    private var shownSelection = NSRange(location: 0, length: 0)
    private var menu: UIEditMenuInteraction?

    private struct Placement {
        var top: CGFloat
        /// Down to the next line: with the line spacing, as TextKit has it.
        var height: CGFloat
        var used: CGFloat
        var baseline: CGFloat
    }

    /// A run as laid out.
    private struct Region {
        var range: NSRange
        var object: Bool
        /// Where it is in the view (the view's bounds for a view of one run, as they were).
        var frame: CGRect
        /// Its lines break only where its `Text`'s do: it has more than one, and they are known.
        var follows = false
    }

    var writtenSelection: String { RenderedText.written(attributedText, range: selectedRange) }

    override func layoutSubviews() {
        super.layoutSubviews()
        // No height to keep to: lines where `Text` had them can end a little below its frame (`Text`
        // puts the first baseline on a whole pixel), and TextKit leaves out a line that would
        // reach past the container, as a text view that doesn't scroll makes it as high as itself.
        if textContainer.size.height != .greatestFiniteMagnitude { textContainer.size.height = .greatestFiniteMagnitude }
        if runsPending {
            textLinesChanged()
            return
        }
        fitContainer()
        // Its width known, or changed: the lines start again where `Text` starts them at that width.
        // Once for each width, whether or not the lines turn out to be of this text: setting them
        // lays the view out again, and each pass would set them again (the app hung on a double tap).
        if runs?.whole == true, bounds.width > 0, bounds.width != linesWidth, runs?.lines(of: 0)?.isEmpty == false,
           balances(NSRange(location: 0, length: textStorage.length)) {
            textLinesChanged()
            return
        }
        // Not before the lines are where `Text` had them: the word to select is under the finger there.
        if runs?.ready ?? true { selection?.laidOut(self) }
    }

    /// The runs, their lines or where they are changed: set anew at the next layout pass, once for
    /// all that changed by then.
    func runsChanged() {
        guard !runsPending else { return }
        runsPending = true
        setNeedsLayout()
        // Laid out or not (out of a window), soon.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.runsPending else { return }
            self.textLinesChanged()
        }
    }

    /// A view of one run: the container as wide as the view and `reach`. A block's runs have their
    /// own widths (`LineWidthsContainer.columns`), and it is as wide as the view.
    private func fitContainer() {
        guard runs != nil, bounds.width > 0 else { return }
        let width = bounds.width - textContainerInset.left - textContainerInset.right + reach
        if textContainer.size.width != width { textContainer.size.width = width }
    }

    /// A run of these characters whose lines `Text.Layout` breaks other than `Text` does (`balancedStarts`).
    /// Not in a block: its `Text` is drawn by a renderer all along (`setAsPicked`).
    private func balances(_ range: NSRange) -> Bool {
        guard #available(iOS 27, *), runs?.whole != false else { return false }
        return textContainer.maximumNumberOfLines == 0 && mixesFonts(range)
    }

    /// Text in more than one font: inline code, a bold word.
    private func mixesFonts(_ range: NSRange) -> Bool {
        var first: UIFont?, mixed = false
        textStorage.enumerateAttribute(.font, in: range) { value, _, stop in
            guard let font = value as? UIFont else { return }
            if let first, first != font { mixed = true; stop.pointee = true }
            if first == nil { first = font }
        }
        return mixed
    }

    /// Where a run's lines start, as `Text` draws them, when `Text.Layout` says otherwise. Since
    /// iOS 27 `Text` balances its lines (a short last line takes a word or two from the line above),
    /// and so does TextKit 2; laid out for a `TextRenderer`, `Text` balances only text in one font.
    /// Balancing only moves words down: a line starting later than in `Text.Layout` is TextKit 2
    /// breaking elsewhere for its own reasons (inside a word `Text` keeps whole: 「较长的 / 资源」,
    /// not 「较长的资 / 源」), and then `Text.Layout` is kept. Nil where the two agree.
    private func balancedStarts(_ region: Region, lines: [TextLines.Line]) -> [Int]? {
        guard region.frame.width > 0, balances(region.range) else { return nil }
        let content = NSTextContentStorage()
        content.attributedString = textStorage.attributedSubstring(from: region.range)
        let manager = NSTextLayoutManager()
        content.addTextLayoutManager(manager)
        // A point wider: TextKit measures a line a fraction of a point wider than `Text` does, and
        // would push the last word of a full line down where `Text` has it fit.
        let container = NSTextContainer(size: CGSize(width: region.frame.width + 1, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        manager.textContainer = container
        var starts: [Int] = []
        manager.enumerateTextLayoutFragments(from: manager.documentRange.location, options: [.ensuresLayout]) { fragment in
            let from = content.offset(from: content.documentRange.location, to: fragment.rangeInElement.location)
            starts += fragment.textLineFragments.map { region.range.location + from + $0.characterRange.location }
            return true
        }
        // The same lines, only broken earlier: else `Text` laid them out some other way still.
        guard starts.count == lines.count, zip(starts, lines).allSatisfy({ $0 <= $1.start }) else { return nil }
        return starts
    }

    /// The run the character at `index` is in, or ends with (the line break after it).
    private func region(at index: Int) -> Region? {
        guard let regions, !regions.isEmpty else { return nil }
        var low = 0, high = regions.count - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if regions[middle].range.location <= index { low = middle } else { high = middle - 1 }
        }
        let found = regions[low]
        return index >= found.range.location && index <= NSMaxRange(found.range) ? found : nil
    }

    /// Where a run is: in a view of one run, the view.
    private func frame(of region: Region) -> CGRect {
        runs?.whole == false ? region.frame : bounds
    }

    /// Breaks only where `Text` started a line; anywhere it may when that isn't known.
    func layoutManager(_ layoutManager: NSLayoutManager, shouldBreakLineByWordBeforeCharacterAt charIndex: Int) -> Bool {
        guard let placed, let region = region(at: charIndex), region.follows else { return true }
        return placed[charIndex] != nil
    }

    /// Each line as high, and its baseline as low, as `Text` had them; a block's runs where they are.
    func layoutManager(_ layoutManager: NSLayoutManager, shouldSetLineFragmentRect lineFragmentRect: UnsafeMutablePointer<CGRect>,
                       lineFragmentUsedRect: UnsafeMutablePointer<CGRect>, baselineOffset: UnsafeMutablePointer<CGFloat>,
                       in textContainer: NSTextContainer, forGlyphRange glyphRange: NSRange) -> Bool {
        let start = layoutManager.characterIndexForGlyph(at: glyphRange.location)
        let region = region(at: start)
        if let region, region.object {
            // What isn't text: its one character over all of it.
            lineFragmentRect.pointee = region.frame
            lineFragmentUsedRect.pointee = region.frame
            baselineOffset.pointee = region.frame.height
            return true
        }
        guard let placement = placed?[start] else {
            var set = false
            if #unavailable(iOS 18), runs != nil {
                // Nothing says where `Text` set its lines: each as high as `Text` makes it.
                let range = layoutManager.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)
                let (ascent, descent) = textHeights(range, in: region?.range ?? NSRange(location: 0, length: textStorage.length))
                let spacing = (textStorage.attribute(.paragraphStyle, at: min(start, max(textStorage.length - 1, 0)), effectiveRange: nil) as? NSParagraphStyle)?.lineSpacing ?? 0
                lineFragmentRect.pointee.size.height = ascent + descent + spacing
                lineFragmentUsedRect.pointee.origin.y = lineFragmentRect.pointee.origin.y
                lineFragmentUsedRect.pointee.size.height = ascent + descent
                baselineOffset.pointee = ascent
                set = true
            }
            // A block's run: its first line at the top of where the run is, the others after it.
            if let region, runs?.whole == false, start == region.range.location {
                let shift = region.frame.minY - lineFragmentRect.pointee.minY
                lineFragmentRect.pointee.origin.y += shift
                lineFragmentUsedRect.pointee.origin.y += shift
                set = true
            }
            return set
        }
        lineFragmentRect.pointee.origin.y = placement.top
        lineFragmentRect.pointee.size.height = placement.height
        // As wide as the run: it was laid out as wide as its words (`lineWidths`), or wider
        // (`reach`), and a selection to the end of the line ends there.
        let width = region.map { frame(of: $0).width } ?? bounds.width
        lineFragmentRect.pointee.size.width = max(width, lineFragmentUsedRect.pointee.maxX - lineFragmentRect.pointee.minX)
        lineFragmentUsedRect.pointee.origin.y = placement.top
        lineFragmentUsedRect.pointee.size.height = placement.used
        baselineOffset.pointee = placement.baseline
        return true
    }

    /// How far a line of this text reaches above and below its baseline in `Text`: as far as its
    /// fonts' lines, the Chinese in it included (TextKit would make room for the fallback font's
    /// taller line). A picture lowered below the baseline (a formula, a site icon) reaches as high
    /// above it as its whole height (TextKit counts it from where it is drawn, and sets the line
    /// higher). Below, `Text` with a link in it reaches as far down as the picture; `Text` without
    /// one reaches that much further than its font's line, and makes no room above for the pictures
    /// a line ends with when it ends between a formula's pieces (each picture before a zero-width
    /// space): those reach up into the line above. `run`: the characters of the line's `Text`.
    private func textHeights(_ range: NSRange, in run: NSRange) -> (CGFloat, CGFloat) {
        var linked = false
        textStorage.enumerateAttribute(.link, in: run) { value, _, stop in
            if value != nil { linked = true; stop.pointee = true }
        }
        // From here on, the pictures that end a line broken between a formula's pieces.
        var unraised = NSMaxRange(range)
        if !linked {
            let string = textStorage.string as NSString
            var index = NSMaxRange(range) - 1
            while index > range.location, string.character(at: index) == 0x200B,
                  textStorage.attribute(.attachment, at: index - 1, effectiveRange: nil) != nil {
                unraised = index - 1
                index -= 2
            }
        }
        var ascent: CGFloat = 0, descent: CGFloat = 0
        textStorage.enumerateAttributes(in: range) { attributes, part, _ in
            let font = attributes[.font] as? UIFont
            let fontDescent = font.map { $0.lineHeight - $0.ascender } ?? 0
            if let font {
                ascent = max(ascent, font.ascender)
                descent = max(descent, fontDescent)
            }
            if let attachment = attributes[.attachment] as? NSTextAttachment {
                let bounds = attachment.bounds
                let raised = part.location < unraised
                if attributes[RenderedText.lowered] != nil {
                    if raised { ascent = max(ascent, bounds.height) }
                    descent = max(descent, linked ? -bounds.minY : fontDescent - bounds.minY)
                } else {
                    if raised { ascent = max(ascent, bounds.maxY) }
                    descent = max(descent, -bounds.minY)
                }
            }
        }
        return (ascent, descent)
    }

    /// `Text` set its lines anew (or for the first time), or a block's runs moved: set them the same.
    func textLinesChanged() {
        runsPending = false
        placed = nil
        linesWidth = bounds.width
        guard let runs else { return }
        let length = textStorage.length
        let whole = runs.whole
        var regions: [Region] = []
        var indices: [Int] = []
        for (index, run) in runs.runs.enumerated() where NSMaxRange(run.range) <= length {
            // A run not yet laid out, or not shown (`ViewThatFits` measures what it doesn't show):
            // its lines follow the lines before.
            guard let frame = whole ? CGRect(origin: .zero, size: bounds.size) : runs.frame(of: index) else { continue }
            regions.append(Region(range: run.range, object: run.object, frame: frame))
            indices.append(index)
        }
        var placed: [Int: Placement] = [:]
        for (number, index) in indices.enumerated() where !regions[number].object {
            let region = regions[number], end = NSMaxRange(region.range)
            // Only lines of this very text: all of it drawn (bar a closing space or line break), or a
            // folded message's first lines.
            guard let found = runs.lines(of: index), !found.isEmpty, let counted = fromStart(found, in: region.range), counted.end <= end,
                  textContainer.maximumNumberOfLines > 0 || end - counted.end <= 2 else { continue }
            var lines = counted.lines
            if let starts = balancedStarts(region, lines: lines) {
                for line in lines.indices { lines[line].start = starts[line] }
            }
            let spacing = region.range.length > 0
                ? (textStorage.attribute(.paragraphStyle, at: region.range.location, effectiveRange: nil) as? NSParagraphStyle)?.lineSpacing ?? 0 : 0
            let origin = region.frame.minY
            for (line, set) in lines.enumerated() {
                let top = origin + set.baseline - set.ascent
                let next = line + 1 < lines.count ? origin + lines[line + 1].baseline - lines[line + 1].ascent : origin + set.baseline + set.descent + spacing
                placed[set.start] = Placement(top: top, height: next - top, used: set.ascent + set.descent, baseline: set.ascent)
            }
            regions[number].follows = lines.count > 1
        }
        self.placed = placed.isEmpty ? nil : placed
        self.regions = regions
        // Each line as wide as TextKit sets the words `Text` put in it, and half the next line's first
        // character: by its own rules TextKit can end a line short of where `Text` ended it (`Text` fits
        // a closing 「，」 in at the end, TextKit would not) or go on past it, and then breaks there
        // all the same. So wide, the next line's first character is the one that doesn't fit, and
        // the line breaks before it, as in `Text`. A run's last line a little wider than the run,
        // unless it ends a folded message (cut off there): it has all the room it may need.
        var widths: [Int: CGFloat] = [:]
        if placed.count > 1 { widths = lineWidths(placed.keys.sorted()) }
        let container = textContainer as? LineWidthsContainer
        container?.widths = widths
        func roomy(_ region: Region) -> CGFloat {
            guard textContainer.maximumNumberOfLines == 0, widths.keys.contains(where: { NSLocationInRange($0, region.range) }) else { return 0 }
            return 2 * ((textStorage.attribute(.font, at: region.range.location, effectiveRange: nil) as? UIFont)?.pointSize ?? 17)
        }
        if whole {
            reach = regions.first.map(roomy) ?? 0
            container?.columns = []
            textContainer.widthTracksTextView = reach == 0
        } else {
            reach = 0
            container?.columns = regions.map { region in
                .init(range: NSRange(location: region.range.location, length: region.range.length + 1),
                      x: region.frame.minX, width: region.object ? region.frame.width : region.frame.width + roomy(region))
            }
            textContainer.widthTracksTextView = false
            // What isn't text: its character as big as it, drawing nothing.
            for region in regions where region.object {
                (textStorage.attribute(.attachment, at: region.range.location, effectiveRange: nil) as? NSTextAttachment)?.bounds =
                    CGRect(x: 0, y: 0, width: max(region.frame.width - 1, 1), height: max(region.frame.height, 1))
            }
        }
        fitContainer()
        // As an edit of the text's attributes: invalidating the layout alone leaves the glyphs where they were.
        textStorage.beginEditing()
        textStorage.edited(.editedAttributes, range: NSRange(location: 0, length: length), changeInLength: 0)
        textStorage.endEditing()
        setNeedsLayout()
    }

    /// How wide TextKit sets each line starting at `starts` (where `Text` started its lines): up to
    /// where the next line starts, and half that line's first character more. None for the last
    /// line of a paragraph.
    private func lineWidths(_ starts: [Int]) -> [Int: CGFloat] {
        let storage = NSTextStorage(attributedString: textStorage)
        let manager = NSLayoutManager()
        storage.addLayoutManager(manager)
        // Each paragraph in one line.
        let container = NSTextContainer(size: CGSize(width: 1e7, height: 1e7))
        container.lineFragmentPadding = 0
        manager.addTextContainer(container)
        let string = storage.string as NSString
        // Where the character at `index` starts, and on which line.
        func place(_ index: Int) -> (x: CGFloat, line: CGFloat) {
            let glyph = manager.glyphIndexForCharacter(at: index)
            let line = manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            return (line.minX + manager.location(forGlyphAt: glyph).x, line.minY)
        }
        var widths: [Int: CGFloat] = [:]
        for (start, next) in zip(starts, starts.dropFirst()) where next < string.length {
            let from = place(start), to = place(next)
            // The next line in another paragraph: this one ends where its own does.
            guard to.line == from.line, to.x > from.x else { continue }
            let after = NSMaxRange(string.rangeOfComposedCharacterSequence(at: next))
            let past: (x: CGFloat, line: CGFloat) = after < string.length ? place(after)
                : (manager.lineFragmentUsedRect(forGlyphAt: manager.glyphIndexForCharacter(at: next), effectiveRange: nil).maxX, to.line)
            widths[start] = to.x - from.x + (past.line == to.line ? max(past.x - to.x, 0) / 2 : 0)
        }
        return widths
    }

    /// The lines of the run `range` with their starts counted from the start of the text, and just
    /// past the last character drawn. `Text.Layout` counts from the start of each paragraph: after a
    /// line break in the text (「查看：⏎**探索** → …」 in a reply) a line starts at 0 again, not past
    /// the line before. Nil where a line can't be placed in this run.
    private func fromStart(_ lines: [TextLines.Line], in range: NSRange) -> (lines: [TextLines.Line], end: Int)? {
        let string = textStorage.string as NSString
        let limit = NSMaxRange(range)
        var counted = lines
        var paragraph = range.location, end = range.location
        for index in lines.indices {
            if index > 0, lines[index].start <= lines[index - 1].start {
                // The next paragraph: past the line break (or breaks: a blank line draws nothing) after the line before.
                let previous = counted[index - 1].start
                guard previous < limit else { return nil }
                let found = string.rangeOfCharacter(from: .newlines, options: [], range: NSRange(location: previous, length: limit - previous))
                guard found.location != NSNotFound else { return nil }
                paragraph = NSMaxRange(found)
                while paragraph < limit, let scalar = UnicodeScalar(string.character(at: paragraph)),
                      CharacterSet.newlines.contains(scalar) {
                    paragraph += 1
                }
            }
            counted[index].start = paragraph + lines[index].start
            end = max(end, paragraph + lines[index].end)
        }
        return (counted, end)
    }

    /// What a touch at `point` is for: the text, or the ends of what is selected. A block's view
    /// lets touches by where it has no words (a code block's buttons, a table scrolling sideways).
    func holds(_ point: CGPoint) -> Bool {
        guard runs?.whole == false, let regions else { return bounds.contains(point) }
        if regions.contains(where: { !$0.object && $0.frame.insetBy(dx: -8, dy: -8).contains(point) }) { return true }
        guard let range = selectedTextRange, !range.isEmpty else { return false }
        return [range.start, range.end].contains { caretRect(for: $0).insetBy(dx: -24, dy: -24).contains(point) }
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        runs?.whole == false ? holds(point) : super.point(inside: point, with: event)
    }

    /// Where a double tap at `point` picks a word: the nearest text within a few points of it (a tap
    /// lands a little off the glyphs it was meant for: at the edge of a line, in a bubble's padding).
    /// Nil off the text (on a code block, a table).
    func tapTarget(_ point: CGPoint) -> CGPoint? {
        let frames = runs?.whole == false ? (regions ?? []).filter { !$0.object }.map(\.frame) : [bounds]
        func distance(_ frame: CGRect) -> CGFloat {
            hypot(max(frame.minX - point.x, 0, point.x - frame.maxX), max(frame.minY - point.y, 0, point.y - frame.maxY))
        }
        guard let frame = frames.filter({ !$0.isEmpty && $0.insetBy(dx: -10, dy: -10).contains(point) }).min(by: { distance($0) < distance($1) })
        else { return nil }
        return CGPoint(x: min(max(point.x, frame.minX), frame.maxX - 1), y: min(max(point.y, frame.minY), frame.maxY - 1))
    }

    override func copy(_ sender: Any?) {
        UIPasteboard.general.string = writtenSelection
    }

    /// The selection as shown changed: inline code's shade is left out of it, as the shade is
    /// drawn over the selection's highlight and selected code would look unselected.
    func selectionMoved() {
        let shown = isFirstResponder ? selectedRange : NSRange(location: 0, length: 0)
        guard shown != shownSelection else { return }
        let was = shownSelection
        shownSelection = shown
        // Only in TextKit 1, where it is drawn by `PickingLayoutManager`: a TextKit 2 view asked for
        // its `layoutManager` would turn to TextKit 1.
        guard textLayoutManager == nil, let manager = textContainer.layoutManager as? PickingLayoutManager else { return }
        manager.selected = shown
        let all = NSRange(location: 0, length: textStorage.length)
        for range in [was, shown] {
            let drawn = NSIntersectionRange(range, all)
            if drawn.length > 0 { manager.invalidateDisplay(forCharacterRange: drawn) }
        }
    }

    @discardableResult
    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        selectionMoved()
        return resigned
    }

    /// 「引用」 for what is selected; it lets the message go back to drawn text.
    func quoteActions(quote: ((String) -> Void)?) -> [UIMenuElement] {
        let text = writtenSelection
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        var items: [UIMenuElement] = []
        if let quote {
            items.append(UIAction(title: String(localized: "引用"), image: UIImage(systemName: "quote.opening")) { [weak self] _ in
                quote(text)
                self?.selection?.clear()
            })
        }
        return items
    }

    /// The word at `point` selected, with its menu, as a double tap in text does.
    func selectWord(at point: CGPoint) {
        // On a link the first of the two taps opened it already, in a sheet over the timeline:
        // picking under it would put the menu over the sheet.
        if let hit = characterRange(at: point) {
            let at = offset(from: beginningOfDocument, to: hit.start)
            if at < textStorage.length, textStorage.attribute(.link, at: at, effectiveRange: nil) != nil {
                selection?.clear()
                return
            }
        }
        guard let position = closestPosition(to: point) else { return }
        let range = tokenizer.rangeEnclosingPosition(position, with: .word, inDirection: .storage(.forward))
            ?? tokenizer.rangeEnclosingPosition(position, with: .word, inDirection: .storage(.backward))
            ?? textRange(from: position, to: self.position(from: position, offset: 1) ?? position)
        guard let range else { return }
        selectWithMenu(range)
    }

    /// These characters selected, with the menu.
    func selectCharacters(_ range: NSRange) {
        guard let start = position(from: beginningOfDocument, offset: range.location),
              let end = position(from: start, offset: range.length), let range = textRange(from: start, to: end) else { return }
        selectWithMenu(range)
    }

    private func selectWithMenu(_ range: UITextRange) {
        guard !range.isEmpty else { return }
        becomeFirstResponder()
        selectedTextRange = range
        selectionMoved()
        if menu == nil {
            let menu = UIEditMenuInteraction(delegate: self)
            addInteraction(menu)
            self.menu = menu
        }
        let rect = firstRect(for: range)
        menu?.presentEditMenu(with: UIEditMenuConfiguration(identifier: nil, sourcePoint: CGPoint(x: rect.midX, y: rect.minY)))
    }

    func editMenuInteraction(_ interaction: UIEditMenuInteraction, menuFor configuration: UIEditMenuConfiguration, suggestedActions: [UIMenuElement]) -> UIMenu? {
        let actions = (delegate as? PickableText.Coordinator)?.actions
        return UIMenu(children: quoteActions(quote: actions?.quote) + suggestedActions)
    }

    func editMenuInteraction(_ interaction: UIEditMenuInteraction, targetRectFor configuration: UIEditMenuConfiguration) -> CGRect {
        selectedTextRange.map { firstRect(for: $0) } ?? .null
    }
}
