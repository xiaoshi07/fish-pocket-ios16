import Foundation

/// Web addresses written bare in a reply, as links that end where the address does (`MarkdownCache`).
enum BareLinks {
    private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    /// Makes the bare addresses in parsed Markdown links, and only the addresses.
    ///
    /// Foundation's parser links a bare address itself (GFM's autolinks), up to the next space and
    /// less the ASCII punctuation at its end. Chinese puts no space after it: 「https://example.com，然后」
    /// became one link, to an address that does not exist. Such a link goes, and the data detector,
    /// which ends an address at the first character that cannot be in it, finds the address again.
    /// It also finds the addresses the parser leaves alone, those in inline code
    /// (`http://localhost:5173`). A link written `[text](address)` stays as written.
    static func link(_ string: inout AttributedString) {
        guard let detector else { return }
        unlinkOverlong(&string, detector: detector)
        let plain = String(string.characters)
        for match in detector.matches(in: plain, range: NSRange(plain.startIndex..., in: plain)) {
            guard let url = match.url, let range = Range(match.range, in: plain), isWeb(plain[range]) else { continue }
            let lower = string.characters.index(string.startIndex, offsetBy: plain.distance(from: plain.startIndex, to: range.lowerBound))
            let upper = string.characters.index(lower, offsetBy: plain[range].count)
            guard !string[lower..<upper].runs.contains(where: { $0.link != nil }) else { continue }
            string[lower..<upper].link = url
        }
    }

    /// An address as written in the text, not just a name that looks like one (`example.com`).
    private static func isWeb<S: StringProtocol>(_ text: S) -> Bool {
        let lower = text.lowercased()
        return lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("www.")
    }

    /// The parser's links of bare addresses that took in what came after: text that starts with an
    /// address and runs on past its end with no space, as the parser's do and a link written with
    /// its own text hardly ever does. The address is told apart from the rest by the detector, not
    /// by the link: the parser encodes the whole text into it, Chinese and all.
    private static func unlinkOverlong(_ string: inout AttributedString, detector: NSDataDetector) {
        let overlong = string.runs[\.link].compactMap { link, range -> Range<AttributedString.Index>? in
            guard link != nil else { return nil }
            let text = String(string[range].characters)
            guard isWeb(text), !text.contains(where: \.isWhitespace),
                  let address = detector.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  address.range.location == 0, address.range.length < (text as NSString).length else { return nil }
            return range
        }
        for range in overlong { string[range].link = nil }
    }
}
