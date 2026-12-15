import Foundation

/// The items of a list in a reply, with the mark each is shown with. Numbered as the web client
/// shows them (CommonMark, as an HTML `<ol start>` counts): a list goes on from its first item's
/// number, whatever the later ones say, and a list inside an item is a list of its own, numbered
/// or bulleted by its own items and counted from its own first one. One whose items start with
/// `- ` under `1. ` is bulleted, and the numbers around it go on past it.
enum MarkdownList {
    struct Item: Equatable {
        var text: String
        /// How deep it sits: two spaces a step.
        var indent: Int
        var checked: Bool?
        /// The number it is shown with; nil for a bullet.
        var number: Int?

        /// What goes before the text: a box for a task, the number, or a bullet.
        var mark: String { checked.map { $0 ? "☑︎" : "☐" } ?? number.map { "\($0)." } ?? "•" }
    }

    /// A line that is a list item, with the number written before it (nil for a bullet).
    static func item(_ line: String) -> Item? {
        let indent = line.prefix(while: { $0 == " " }).count / 2
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        var rest: Substring
        var number: Int?
        if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("+ ") {
            rest = trimmed.dropFirst(2)
        } else if let dot = trimmed.firstIndex(of: "."), case let digits = trimmed[..<dot],
                  (1...9).contains(digits.count), digits.allSatisfy(\.isASCII), digits.allSatisfy(\.isNumber),
                  trimmed.index(after: dot) < trimmed.endIndex, trimmed[trimmed.index(after: dot)] == " " {
            // CommonMark takes nine digits at most; a longer run is text, and would not fit an Int.
            rest = trimmed[trimmed.index(dot, offsetBy: 2)...]
            number = Int(digits)
        } else {
            return nil
        }
        var checked: Bool?
        if rest.hasPrefix("[ ] ") { checked = false; rest = rest.dropFirst(4) }
        else if rest.hasPrefix("[x] ") || rest.hasPrefix("[X] ") { checked = true; rest = rest.dropFirst(4) }
        return Item(text: String(rest), indent: indent, checked: checked, number: number)
    }

    /// Items one after another, as `item` read them, with the numbers they are shown with.
    static func numbered(_ items: [Item]) -> [Item] {
        // The lists open at each depth, shallowest first: the number the next item takes (nil
        // where it is bulleted).
        var open: [(indent: Int, next: Int?)] = []
        return items.map { item in
            var item = item
            open.removeAll { $0.indent > item.indent }
            if let last = open.last, last.indent == item.indent, (last.next != nil) == (item.number != nil) {
                item.number = last.next
                open[open.count - 1].next = last.next.map { $0 + 1 }
            } else {
                // A list begins here, or one of the other kind takes over at this depth.
                if open.last?.indent == item.indent { open.removeLast() }
                open.append((item.indent, item.number.map { $0 + 1 }))
            }
            return item
        }
    }
}
