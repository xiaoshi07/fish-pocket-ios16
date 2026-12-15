import Foundation

/// The cells of a row of a table in a reply, cut as the web client cuts them (GFM, as micromark
/// reads it): at each `|` that is not escaped. `\|` is a `|` in the cell, inside a code span too,
/// where GFM unescapes it as well; `\\` is an escaped backslash, so a `|` right after it still
/// divides. The pipes at the two ends of the row are optional.
enum MarkdownTable {
    static func cells(_ row: String) -> [String] {
        var cells: [String] = []
        var cell = ""
        var rest = Substring(row.trimmingCharacters(in: .whitespaces))
        while let character = rest.popFirst() {
            if character == "\\", rest.first == "|" {
                cell.append(rest.removeFirst())
            } else if character == "\\", rest.first == "\\" {
                // Both stay: the text in the cell reads them as one backslash.
                cell.append(character)
                cell.append(rest.removeFirst())
            } else if character == "|" {
                cells.append(cell)
                cell = ""
            } else {
                cell.append(character)
            }
        }
        cells.append(cell)
        var parts = cells.map { $0.trimmingCharacters(in: .whitespaces) }
        if parts.first == "" { parts.removeFirst() }
        if parts.last == "" { parts.removeLast() }
        return parts
    }
}
