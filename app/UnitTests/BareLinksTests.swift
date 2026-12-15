import Foundation

// Bare web addresses in a reply become links that end where the address does
// (`app/DshIOS/Core/BareLinks.swift`). Run with `scripts/test-swift-units.sh`.

@main
enum BareLinksTests {
    static func main() {
        var failures = 0
        func expect(_ ok: Bool, _ what: String) {
            if ok { print("ok   \(what)") } else { failures += 1; print("FAIL \(what)") }
        }

        /// The reply parsed as `MarkdownCache` parses it, then linked: each link's text and address.
        func links(_ markdown: String) -> [(text: String, url: String)] {
            var string = (try? AttributedString(markdown: markdown, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(markdown)
            BareLinks.link(&string)
            return string.runs[\.link].compactMap { link, range in link.map { (String(string[range].characters), $0.absoluteString) } }
        }
        func linksOnly(_ markdown: String, _ expected: [(String, String)], _ what: String) {
            let found = links(markdown)
            let ok = found.count == expected.count && zip(found, expected).allSatisfy { $0.text == $1.0 && $0.url == $1.1 }
            expect(ok, ok ? what : "\(what): \(found)")
        }

        // Chinese puts no space after the address: the punctuation and words after it are not part of it.
        linksOnly("已打开 https://www.iana.org，网页标题是 IANA。", [("https://www.iana.org", "https://www.iana.org")], "full-width comma ends the address")
        linksOnly("打开了 https://www.w3.org。页面标题是 W3C", [("https://www.w3.org", "https://www.w3.org")], "full-width full stop ends it")
        linksOnly("地址：https://example.com/a?b=1、然后", [("https://example.com/a?b=1", "https://example.com/a?b=1")], "ideographic comma ends it, the query stays")
        linksOnly("链接（https://example.com/docs）里有", [("https://example.com/docs", "https://example.com/docs")], "full-width brackets stay out")
        let www = links("见 www.example.com，然后")
        expect(www.count == 1 && www[0].text == "www.example.com" && URL(string: www[0].url)?.host == "www.example.com", "www. without a scheme: \(www)")
        linksOnly("先看https://a.com，再看https://b.com。", [("https://a.com", "https://a.com"), ("https://b.com", "https://b.com")], "two in one line, each its own")

        // As before.
        linksOnly("see https://example.com, then", [("https://example.com", "https://example.com")], "English punctuation after it")
        linksOnly("已打开 https://www.iana.org ，网页标题", [("https://www.iana.org", "https://www.iana.org")], "a space after it")
        linksOnly("服务在 `http://localhost:5173` 上", [("http://localhost:5173", "http://localhost:5173")], "an address in inline code")
        linksOnly("见 <https://example.com/x>。", [("https://example.com/x", "https://example.com/x")], "an address in angle brackets")
        linksOnly("见[文档](https://example.com/docs)。", [("文档", "https://example.com/docs")], "a link with its own text")
        linksOnly("见 [https://a.com](https://b.com)。", [("https://a.com", "https://b.com")], "a link whose text is another address stays as written")
        linksOnly("见 [https://a.com 文档](https://a.com)，然后", [("https://a.com 文档", "https://a.com")], "a link whose text starts with its address stays whole")
        linksOnly("只是 example.com，不是链接", [], "a bare name is not a link")
        linksOnly("没有网址的一句话。", [], "no address, no link")

        print(failures == 0 ? "all passed" : "\(failures) failed")
        if failures > 0 { exit(1) }
    }
}
