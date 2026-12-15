import Foundation

/// The connectors the 连接器 page lists, as the Fish Pocket service sends them
/// (`GET /v1/connectors`, `{categories, connectors}`): which ones, in what order and kind, and how
/// each looks (name, what it is for, brand colour, mark). The app shows only these, so a service is
/// added or taken off without an update; `ConnectorCatalog` keeps the last answer.
///
/// An entry is one of DS Bot's own connectors, by DS Bot's id, or a remote MCP server of the
/// service's choosing (`mcp`), which the app adds to DS Bot when the user connects it. Kept apart
/// from the views so `scripts/test-swift-units.sh` can check it.
struct ConnectorList: Codable, Equatable, Sendable {
    var categories: [Category]
    var connectors: [Entry]

    static let empty = ConnectorList(categories: [], connectors: [])

    /// A text in each of the app's languages (`zh-Hans`, `en`…), or one for all of them.
    struct Text: Codable, Equatable, Sendable {
        var values: [String: String]

        init(_ values: [String: String]) { self.values = values }

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let text = try? container.decode(String.self) {
                values = ["": text]
            } else {
                values = try container.decode([String: String].self)
            }
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.singleValueContainer()
            if values.count == 1, let text = values[""] { try container.encode(text) } else { try container.encode(values) }
        }

        /// In the first of `languages` it has (`zh-Hant-HK` finds `zh-Hant`, `en-GB` finds `en`),
        /// else English, else Simplified Chinese, else whatever it has.
        func text(_ languages: [String]) -> String {
            if let text = values[""] { return text }
            for language in languages {
                if let text = values[language] { return text }
                if let match = values.keys.filter({ language.hasPrefix($0 + "-") }).max(by: { $0.count < $1.count }), let text = values[match] {
                    return text
                }
            }
            return values["en"] ?? values["zh-Hans"] ?? values.sorted { $0.key < $1.key }.first?.value ?? ""
        }

        /// In the language the app shows itself in.
        var local: String { text(Bundle.main.preferredLocalizations) }
    }

    struct Category: Codable, Equatable, Sendable {
        var id: String
        var title: Text
    }

    struct Entry: Codable, Equatable, Sendable, Identifiable {
        var id: String
        var name: Text
        var category: String
        var about: Text
        /// `#RRGGBB`.
        var color: String?
        /// The path data of a 24×24 SVG (`SVGPath`); none: the name's initial.
        var icon: String?
        var mcp: Remote?
    }

    /// A remote MCP server, added to DS Bot as a connector of the user's when it is connected.
    struct Remote: Codable, Equatable, Sendable {
        var url: String
        /// `oauth` (standard MCP sign-in), `key` (an API key in a header) or `none`.
        var auth: String
        var keyHeader: String?
        var keyPrefix: String?
        var keyUrl: String?

        static let kinds: Set<String> = ["oauth", "key", "none"]
    }

    init(categories: [Category], connectors: [Entry]) {
        self.categories = categories
        self.connectors = connectors
    }

    /// One entry the app cannot read (a field a later service adds, a sign-in it does not know)
    /// drops that entry, not the list.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        categories = (try container.decode([Lossy<Category>].self, forKey: .categories)).compactMap(\.value)
        connectors = (try container.decode([Lossy<Entry>].self, forKey: .connectors)).compactMap(\.value)
            .filter { entry in entry.mcp.map { Remote.kinds.contains($0.auth) && $0.url.hasPrefix("https://") } ?? true }
    }

    private struct Lossy<Value: Decodable>: Decodable {
        let value: Value?
        init(from decoder: Decoder) throws { value = try? Value(from: decoder) }
    }

    // MARK: Rows

    /// The entry a DS Bot connector row is shown as: one of DS Bot's by its id; one the app added
    /// for an `mcp` entry by its address, which DS Bot gives as an added connector's `about`.
    func entry(for row: JSON) -> Entry? {
        if row["listed"].bool == true { return connectors.first { $0.id == row["id"].string } }
        if row["custom"].bool == true {
            guard let address = row["about"].string else { return nil }
            return connectors.first { $0.mcp?.url == address }
        }
        guard let id = row["id"].string else { return nil }
        return connectors.first { $0.mcp == nil && $0.id == id }
    }

    /// The row to show for `id`, an entry's or a DS Bot row's: an `mcp` entry's own row once it is
    /// added, else a stand-in that is not connected (`listed`); a DS Bot row by its id.
    func row(_ id: String, in rows: [JSON]) -> JSON? {
        if let entry = connectors.first(where: { $0.id == id && $0.mcp != nil }) {
            return rows.first { self.entry(for: $0) == entry } ?? standIn(entry)
        }
        return rows.first { $0["id"].string == id }
    }

    /// What the page lists, in the service's order: each entry with its DS Bot row (one of DS Bot's
    /// that this DS Bot does not have is left out; an `mcp` one not added yet is a stand-in), then
    /// what DS Bot has that is not listed but is the user's: their own connectors, and ones they
    /// connected before they were taken off the list.
    func rows(_ rows: [JSON]) -> [JSON] {
        var shown: [JSON] = []
        var used = Set<String>()
        for entry in connectors {
            if let row = rows.first(where: { self.entry(for: $0) == entry }) {
                shown.append(row)
                if let id = row["id"].string { used.insert(id) }
            } else if entry.mcp != nil {
                shown.append(standIn(entry))
            }
        }
        for row in rows {
            guard let id = row["id"].string, !used.contains(id) else { continue }
            if row["custom"].bool == true || row["state"].string != "off" { shown.append(row) }
        }
        return shown
    }

    /// An `mcp` entry before it is added: not connected, signing in its way.
    func standIn(_ entry: Entry) -> JSON {
        .object([
            "id": .string(entry.id),
            "name": .string(entry.name.text(["en"])),
            "category": .string(entry.category),
            "state": .string("off"),
            "auth": .object(["kind": .string(entry.mcp?.auth ?? "none")]),
            "listed": .bool(true),
        ])
    }

    /// The kind a row is listed under: its entry's, a DS Bot connector's own when it is one of the
    /// service's kinds, else `custom`.
    func kind(_ row: JSON) -> String {
        if let entry = entry(for: row) { return entry.category }
        if row["custom"].bool != true, let kind = row["category"].string, categories.contains(where: { $0.id == kind }) { return kind }
        return "custom"
    }
}
