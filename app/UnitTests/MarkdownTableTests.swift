import Foundation

// How a row of a table in a reply is cut into cells (`app/DshIOS/Core/MarkdownTable.swift`): as the
// web client cuts it. Run with `scripts/test-swift-units.sh`.

@main
enum MarkdownTableTests {
    static func main() {
        var failures = 0
        func expect(_ cells: [String], _ wanted: [String], _ what: String) {
            if cells == wanted { print("ok   \(what)") } else { failures += 1; print("FAIL \(what): \(cells)") }
        }

        expect(MarkdownTable.cells("| # | 命令 | 输出 |"), ["#", "命令", "输出"], "a row is cut at its pipes, the ones at the ends dropped")
        expect(MarkdownTable.cells(#"| 1 | `echo hi \| sed 's/hi/ok/'` | ok |"#), ["1", "`echo hi | sed 's/hi/ok/'`", "ok"],
               "an escaped pipe in a code span stays in its cell, unescaped")
        expect(MarkdownTable.cells(#"| a \| b | c |"#), ["a | b", "c"], "an escaped pipe in text stays in its cell")
        expect(MarkdownTable.cells(#"| `a | b` | c |"#), ["`a", "b`", "c"], "a pipe not escaped divides, inside a code span too, as GFM has it")
        expect(MarkdownTable.cells(#"| a \\| b |"#), [#"a \\"#, "b"], "an escaped backslash leaves the pipe after it a divider")
        expect(MarkdownTable.cells(#"| a \\\| b |"#), [#"a \\| b"#], "an escaped backslash, then an escaped pipe")
        expect(MarkdownTable.cells(#"| C:\dir | x |"#), [#"C:\dir"#, "x"], "a backslash before anything else is kept")
        expect(MarkdownTable.cells(#"| ends with \|"#), ["ends with |"], "an escaped pipe at the end is no closing pipe")
        expect(MarkdownTable.cells("| a |  | c |"), ["a", "", "c"], "an empty cell in the middle stays")
        expect(MarkdownTable.cells("| a | b"), ["a", "b"], "the closing pipe is optional")
        expect(MarkdownTable.cells("  |  spaced  |  out  |  "), ["spaced", "out"], "spaces around the row and the cells go")
        expect(MarkdownTable.cells("|---|:---:|"), ["---", ":---:"], "the delimiter row")

        if failures > 0 { print("\(failures) failed"); exit(1) }
        print("all passed")
    }
}
