import Foundation
import Combine

/// The connector list from the Fish Pocket service (`ConnectorList`), kept on this phone: the
/// 连接器 page shows the last one read. Before the first answer, and in builds without the
/// service, the copy that came with the app (`Connectors/connectors-<edition>.json`, the service's
/// answer when this version was made, `scripts/update-connector-seeds.sh`).
@MainActor
final class ConnectorCatalog: ObservableObject  {
    static let shared = ConnectorCatalog()

    @Published private(set) var list: ConnectorList
    private var read: Date?
    private var reading = false

    private init() {
        list = Self.saved() ?? Self.bundled() ?? .empty
    }

    /// Asks the service again: when the page opens (`force`), or when the app comes back, at most
    /// every ten minutes. A failed read keeps what is there.
    func refresh(force: Bool = false) async {
        guard let base = FishPocketAPI.baseURL, !reading else { return }
        if !force, let read, Date().timeIntervalSince(read) < 600 { return }
        reading = true
        defer { reading = false }
        guard let reply = try? await FishPocketHTTP(base: base).send("GET", "v1/connectors", timeout: 15),
              let fresh = try? reply.decode(ConnectorList.self), !fresh.connectors.isEmpty else { return }
        read = Date()
        guard fresh != list else { return }
        list = fresh
        if let data = try? JSONEncoder().encode(fresh) { try? data.write(to: Self.file, options: .atomic) }
    }

    /// Kept in a file, not UserDefaults: writing those redraws every page reading `@AppStorage`.
    private static let file: URL = {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("connector-catalog.json")
    }()

    private static func saved() -> ConnectorList? {
        guard let data = try? Data(contentsOf: file), let list = try? JSONDecoder().decode(ConnectorList.self, from: data),
              !list.connectors.isEmpty else { return nil }
        return list
    }

    private static func bundled() -> ConnectorList? {
        let name = Edition.isMainland ? "connectors-cn" : "connectors-global"
        guard let url = Bundle.main.url(forResource: name, withExtension: "json"), let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(ConnectorList.self, from: data)
    }
}
