import CoreGraphics
import Foundation

// The connector list from the Fish Pocket service (`app/DshIOS/Core/ConnectorList.swift`) and the
// marks it carries (`app/DshIOS/Core/SVGPath.swift`): the copies that ship with the app read, every
// mark draws inside its 24×24 box, rows map to entries. Run with `scripts/test-swift-units.sh`.

private func json(_ text: String) -> JSON {
    try! JSONDecoder().decode(JSON.self, from: Data(text.utf8))
}

@main
enum ConnectorListTests {
    static func main() {
        var failures = 0
        func expect<T: Equatable>(_ value: T, _ wanted: T, _ what: String) {
            if value == wanted { print("ok   \(what)") } else { failures += 1; print("FAIL \(what): \(value) ≠ \(wanted)") }
        }
        func near(_ rect: CGRect?, _ wanted: CGRect, _ what: String) {
            guard let rect else { failures += 1; print("FAIL \(what): no path"); return }
            let close = abs(rect.minX - wanted.minX) < 0.01 && abs(rect.minY - wanted.minY) < 0.01
                && abs(rect.maxX - wanted.maxX) < 0.01 && abs(rect.maxY - wanted.maxY) < 0.01
            if close { print("ok   \(what)") } else { failures += 1; print("FAIL \(what): \(rect) ≠ \(wanted)") }
        }

        // Paths.
        near(SVGPath.parse("M0 0L24 0 24 24z")?.boundingBoxOfPath, CGRect(x: 0, y: 0, width: 24, height: 24), "lines, implicit after a move")
        near(SVGPath.parse("m2 2h20v20H2z")?.boundingBoxOfPath, CGRect(x: 2, y: 2, width: 20, height: 20), "relative, horizontal and vertical")
        near(SVGPath.parse("M0 12A12 12 0 0 1 24 12")?.boundingBoxOfPath, CGRect(x: 0, y: 0, width: 24, height: 12), "arc over the top")
        near(SVGPath.parse("M0 12a12 12 0 0024 0")?.boundingBoxOfPath, CGRect(x: 0, y: 12, width: 24, height: 12), "arc flags run together, under")
        near(SVGPath.parse("M0 12a1 1 0 0124 0")?.boundingBoxOfPath, CGRect(x: 0, y: 0, width: 24, height: 12), "radii too small grow to reach")
        near(SVGPath.parse("M0-.5.5.5")?.boundingBoxOfPath, CGRect(x: 0, y: -0.5, width: 0.5, height: 1), "numbers run together")
        near(SVGPath.parse("M0 0C0 12 24 12 24 0S48-12 48 0")?.boundingBoxOfPath, CGRect(x: 0, y: -9, width: 48, height: 18), "cubic and its mirrored shorthand")
        near(SVGPath.parse("M0 0Q12 12 24 0T48 0")?.boundingBoxOfPath, CGRect(x: 0, y: -6, width: 48, height: 12), "quadratic and its mirrored shorthand")
        near(SVGPath.parse("M1e1 0l1E-1 2")?.boundingBoxOfPath, CGRect(x: 10, y: 0, width: 0.1, height: 2), "exponents")
        expect(SVGPath.parse("L1 1") == nil, true, "no move first")
        expect(SVGPath.parse("M0 0L1") == nil, true, "half a pair")
        expect(SVGPath.parse("M0 0x1 1") == nil, true, "unknown command")
        expect(SVGPath.parse("M0 0z 1 1") == nil, true, "numbers after a close")
        expect(SVGPath.parse("") == nil, true, "nothing")

        // The copies that ship with the app.
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        var lists: [String: ConnectorList] = [:]
        for edition in ["cn", "global"] {
            let url = root.appendingPathComponent("DshIOS/Connectors/connectors-\(edition).json")
            guard let data = try? Data(contentsOf: url), let list = try? JSONDecoder().decode(ConnectorList.self, from: data) else {
                failures += 1; print("FAIL \(edition) list does not read"); continue
            }
            lists[edition] = list
            expect(list.connectors.isEmpty, false, "\(edition) list has connectors")
            for entry in list.connectors {
                if !list.categories.contains(where: { $0.id == entry.category }) { failures += 1; print("FAIL \(edition) \(entry.id): unknown kind \(entry.category)") }
                guard let icon = entry.icon else { continue }
                guard let box = SVGPath.parse(icon)?.boundingBoxOfPath else { failures += 1; print("FAIL \(edition) \(entry.id): mark does not read"); continue }
                if box.minX < -0.5 || box.minY < -0.5 || box.maxX > 24.5 || box.maxY > 24.5 || box.width < 12 && box.height < 12 {
                    failures += 1; print("FAIL \(edition) \(entry.id): mark at \(box)")
                }
            }
        }
        let global = lists["global"] ?? .empty
        expect(lists["cn"]?.connectors.contains { $0.id == "dropbox" || $0.id == "huggingface" }, false, "mainland list as the service gave it")
        expect(global.connectors.contains { $0.id == "dropbox" }, true, "international list has everything")

        // Texts.
        let text = ConnectorList.Text(["zh-Hans": "仓库", "zh-Hant": "儲存庫", "en": "Repositories"])
        expect(text.text(["zh-Hans"]), "仓库", "own language")
        expect(text.text(["zh-Hant-HK"]), "儲存庫", "by its language")
        expect(text.text(["ja"]), "Repositories", "English when the language is missing")
        expect(ConnectorList.Text(["": "GitHub"]).text(["ja"]), "GitHub", "one for every language")

        // One entry the app cannot read drops only that entry.
        let lossy = try? JSONDecoder().decode(ConnectorList.self, from: Data("""
        {"categories":[{"id":"work","title":"Work"},{"id":5}],
         "connectors":[{"id":"a","name":"A","category":"work","about":"x"},{"id":"b"},
                       {"id":"c","name":"C","category":"work","about":"x","mcp":{"url":"https://c.example/mcp","auth":"passkey"}},
                       {"id":"d","name":"D","category":"work","about":"x","mcp":{"url":"http://d.example/mcp","auth":"none"}}]}
        """.utf8))
        expect(lossy?.connectors.map(\.id), ["a"], "unreadable entries dropped")
        expect(lossy?.categories.map(\.id), ["work"], "unreadable kinds dropped")

        // Rows.
        let list = ConnectorList(
            categories: [.init(id: "dev", title: .init(["": "Dev"])), .init(id: "work", title: .init(["": "Work"]))],
            connectors: [
                .init(id: "github", name: .init(["": "GitHub"]), category: "dev", about: .init(["": "repos"])),
                .init(id: "linear", name: .init(["": "Linear"]), category: "work", about: .init(["": "issues"])),
                .init(id: "feishu", name: .init(["en": "Feishu"]), category: "work", about: .init(["": "docs"]),
                      mcp: .init(url: "https://mcp.feishu.example/mcp", auth: "oauth")),
                .init(id: "future", name: .init(["": "Future"]), category: "dev", about: .init(["": "not in this DS Bot"])),
            ])
        let dsBot = [
            json(#"{"id":"github","name":"GitHub","category":"dev","state":"ready"}"#),
            json(#"{"id":"linear","name":"Linear","category":"work","state":"off"}"#),
            json(#"{"id":"dropbox","name":"Dropbox","category":"docs","state":"ready"}"#),
            json(#"{"id":"sentry","name":"Sentry","category":"dev","state":"off"}"#),
            json(#"{"id":"mine","name":"Mine","category":"custom","custom":true,"about":"https://mine.example/mcp","state":"ready"}"#),
        ]
        let rows = list.rows(dsBot)
        expect(rows.compactMap { $0["id"].string }, ["github", "linear", "feishu", "dropbox", "mine"], "listed in order, stand-in, then the user's")
        expect(rows[2]["listed"].bool, true, "stand-in for a service not added yet")
        expect(list.kind(rows[2]), "work", "stand-in's kind")
        expect(list.kind(rows[3]), "custom", "unlisted connected one with a kind the list lacks")
        expect(list.kind(json(#"{"id":"sentry","category":"dev","state":"ready"}"#)), "dev", "unlisted one keeps a kind the list has")
        expect(list.kind(rows[4]), "custom", "the user's own")
        expect(list.entry(for: rows[2])?.id, "feishu", "stand-in's entry")
        expect(list.entry(for: rows[4]) == nil, true, "the user's own has no entry")

        let added = json(#"{"id":"feishu-x","name":"Feishu","category":"custom","custom":true,"about":"https://mcp.feishu.example/mcp","state":"needs-sign-in"}"#)
        let after = list.rows(dsBot + [added])
        expect(after.compactMap { $0["id"].string }, ["github", "linear", "feishu-x", "dropbox", "mine"], "added service in its place")
        expect(list.entry(for: added)?.id, "feishu", "added service by its address")
        expect(list.kind(added), "work", "added service keeps its kind")
        expect(list.row("feishu", in: dsBot + [added])?["id"].string, "feishu-x", "page finds the added row")
        expect(list.row("feishu", in: dsBot)?["listed"].bool, true, "page finds the stand-in")
        expect(list.row("feishu-x", in: dsBot + [added])?["id"].string, "feishu-x", "card finds it by DS Bot's id")
        expect(list.row("dropbox", in: dsBot)?["id"].string, "dropbox", "unlisted one still opens")

        print(failures == 0 ? "all passed" : "\(failures) failed")
        exit(failures == 0 ? 0 : 1)
    }
}
