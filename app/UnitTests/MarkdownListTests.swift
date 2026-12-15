import Foundation

// How a list in a reply is marked (`app/DshIOS/Core/MarkdownList.swift`): as the web client numbers it.
// Run with `scripts/test-swift-units.sh`.

@main
enum MarkdownListTests {
    static func main() {
        var failures = 0
        func expect(_ ok: Bool, _ what: String) {
            if ok { print("ok   \(what)") } else { failures += 1; print("FAIL \(what)") }
        }
        /// The marks of the lines read as one list, each after its depth: "0:1." "1:•".
        func marks(_ text: String) -> [String] {
            let items = text.components(separatedBy: "\n").map { line -> MarkdownList.Item in
                guard let item = MarkdownList.item(line) else { fatalError("not an item: \(line)") }
                return item
            }
            return MarkdownList.numbered(items).map { "\($0.indent):\($0.mark)" }
        }

        expect(marks("1. 第一步\n   - 子项 a\n   - 子项 b\n2. 第二步") == ["0:1.", "1:•", "1:•", "0:2."],
               "bullets under a numbered item are bullets, and the numbers go on past them")
        expect(marks("1. a\n2. b\n3. c\n   - x\n   - y\n   - z\n4. d") == ["0:1.", "0:2.", "0:3.", "1:•", "1:•", "1:•", "0:4."],
               "the numbers around a bulleted list inside are not taken by it")
        expect(marks("- a\n  1. x\n  2. y\n- b") == ["0:•", "1:1.", "1:2.", "0:•"],
               "a numbered list under a bullet is numbered")
        expect(marks("1. a\n   1. x\n   2. y\n2. b\n   1. z") == ["0:1.", "1:1.", "1:2.", "0:2.", "1:1."],
               "a numbered list inside counts from its own start, again under the next item")
        expect(marks("1. a\n   - x\n      1. deep\n      2. deeper\n   - y\n2. b") == ["0:1.", "1:•", "3:1.", "3:2.", "1:•", "0:2."],
               "three deep, each list keeps its own kind and count")
        expect(marks("1. a\n1. b\n1. c") == ["0:1.", "0:2.", "0:3."],
               "a list goes on from its first number, whatever the later ones say")
        expect(marks("3. c\n4. d") == ["0:3.", "0:4."], "a list starts at the number it is written with")
        expect(marks("1. a\n- b\n2. c") == ["0:1.", "0:•", "0:2."],
               "a bullet at the same depth ends the numbered list; the next one starts at its written number")
        expect(marks("1. [ ] task\n2. [x] done\n3. plain") == ["0:☐", "0:☑︎", "0:3."], "a task item shows its box, and is counted")
        expect(marks("   - x\n2. b") == ["1:•", "0:2."], "a list that begins deeper than it goes on")

        // Reading one line.
        expect(MarkdownList.item("12. twelve")?.number == 12 && MarkdownList.item("12. twelve")?.text == "twelve", "a number of two digits")
        expect(MarkdownList.item("1234567890. too long") == nil, "more than nine digits is text, as CommonMark has it")
        expect(MarkdownList.item("1.5 is a number") == nil, "a decimal is not an item")
        expect(MarkdownList.item("１. full width") == nil, "full-width digits are not an item")
        expect(MarkdownList.item("* star")?.number == nil && MarkdownList.item("+ plus")?.text == "plus", "other bullet characters")
        expect(MarkdownList.item("    - four spaces")?.indent == 2, "two spaces a step")
        expect(MarkdownList.item("-no space") == nil, "a bullet needs a space after it")

        if failures > 0 { print("\(failures) failed"); exit(1) }
        print("all passed")
    }
}
