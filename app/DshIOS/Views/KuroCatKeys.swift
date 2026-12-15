import Foundation

/// Row order matches the key atlases rendered from the KuroCat keyboard.
struct KuroCatKey: Equatable {
    static let rows = [
        ["ESC", "1", "2", "3", "4", "5", "6", "7", "8", "9", "0", "-", "=", "⌫"],
        ["⇥", "Q", "W", "E", "R", "T", "Y", "U", "I", "O", "P", "[", "]", "\\"],
        ["A", "S", "D", "F", "G", "H", "J", "K", "L", ";", "'", "↵"],
        ["Z", "X", "C", "V", "B", "N", "M", ",", ".", "/", "↑"],
        ["space", "←", "↓", "→"]
    ]
    static let frames = 6
    private static let shifted: [Character: String] = [
        "!": "1", "@": "2", "#": "3", "$": "4", "%": "5", "^": "6", "&": "7", "*": "8", "(": "9", ")": "0",
        "_": "-", "+": "=", "{": "[", "}": "]", "|": "\\", ":": ";", "\"": "'", "<": ",", ">": ".", "?": "/"
    ]

    let row: Int
    let slot: Int
    var label: String { Self.rows[row][slot] == "space" ? "SPACE" : Self.rows[row][slot] }

    init?(legend: String) {
        for (row, legends) in Self.rows.enumerated() {
            if let slot = legends.firstIndex(of: legend) {
                self.row = row
                self.slot = slot
                return
            }
        }
        return nil
    }

    init?(character: Character) {
        guard character.isASCII else { return nil }
        switch character {
        case " ": self.init(legend: "space")
        case "\r", "\n": self.init(legend: "↵")
        case "\t": self.init(legend: "⇥")
        default: self.init(legend: Self.shifted[character] ?? String(character).uppercased())
        }
    }

    /// TextKit ranges index the updated text in UTF-16. A one-unit insertion or
    /// replacement maps to a key even when the draft's length stays the same.
    static func edited(in text: NSString, range: NSRange, changeInLength: Int) -> Self? {
        if range.length == 0, changeInLength < 0 {
            return Self(legend: "⌫")
        }
        guard range.length == 1, range.location >= 0, range.location < text.length,
              let scalar = Unicode.Scalar(text.character(at: range.location)) else { return nil }
        return Self(character: Character(scalar))
    }
}

/// The input method can rewrite syllable separators or deliver several letters in one update.
/// Compare only the letters in the marked text that the editor exposes.
struct KuroCatComposition {
    private var letters: [Character] = []

    mutating func update(_ text: String?) -> [KuroCatKey] {
        guard let text, !text.isEmpty else {
            letters.removeAll()
            return []
        }
        let compact = text.filter { !$0.isWhitespace && $0 != "'" && $0 != "’" }
        // Some keyboards leave a selected word at the front of the marked range.
        let next = compact.reversed().prefix { character in
            character.isASCII && character.isLetter
        }.reversed()
        guard !next.isEmpty else {
            letters.removeAll()
            return []
        }
        let previous = letters
        letters = Array(String(next).lowercased())
        let prefix = zip(previous, letters).prefix { $0.0 == $0.1 }.count
        let oldTail = previous.dropFirst(prefix)
        let newTail = letters.dropFirst(prefix)
        let suffix = zip(oldTail.reversed(), newTail.reversed()).prefix { $0.0 == $0.1 }.count
        let inserted = newTail.dropLast(suffix)
        if inserted.isEmpty, oldTail.count - suffix == 1 {
            return KuroCatKey(legend: "⌫").map { [$0] } ?? []
        }
        return inserted.compactMap { KuroCatKey(character: $0) }
    }
}

struct KuroCatStroke: Equatable {
    private(set) var revision = 0
    private var key: KuroCatKey?
    private var time: ContinuousClock.Instant?

    var recentKey: KuroCatKey? {
        guard let time, time.duration(to: ContinuousClock().now) <= .milliseconds(120) else { return nil }
        return key
    }

    mutating func append(_ key: KuroCatKey) {
        revision &+= 1
        self.key = key
        time = ContinuousClock().now
    }
}
