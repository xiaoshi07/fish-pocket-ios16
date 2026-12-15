import Foundation

/// Tells the engine DS Bot's connectors (each one's id, name, what it offers and its state) and
/// which sessions are Bot or group chats, for the `connectors` command an ordinary conversation
/// runs (engine/plugins/ios-connectors). Sent when the app connects and again whenever either
/// changes. The engine keeps the last one across its own restarts.
@MainActor
final class ConnectorsSync {
    static let shared = ConnectorsSync()

    private weak var app: AppModel?
    private var task: Task<Void, Never>?
    private var sent: JSON?

    func attach(_ app: AppModel) {
        self.app = app
        sent = nil
        sync()
    }

    func sync() {
        guard let app else { return }
        task?.cancel()
        task = Task {
            // A burst of changes (the team and its connectors loading together) is sent once.
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            let team = app.botTeam
            // Nothing to tell before DS Bot has answered: until then the command says the list is not in.
            guard team.teamLoaded, !team.connectors.isEmpty else { return }
            let payload = Self.payload(team)
            guard payload != sent else { return }
            var request = app.client.request(app.client.origin.appendingPathComponent("api/ios-connectors/catalog"))
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "content-type")
            request.httpBody = try? JSONEncoder().encode(payload)
            request.timeoutInterval = 10
            guard let (_, response) = try? await app.client.session.data(for: request),
                  (response as? HTTPURLResponse)?.statusCode == 200 else { return }
            sent = payload
        }
    }

    private static func payload(_ team: BotModel) -> JSON {
        let rows: [JSON] = team.connectors.compactMap { row in
            guard let id = row["id"].string, let name = row["name"].string else { return nil }
            return .object([
                "id": .string(id),
                "name": .string(name),
                // DS Bot's own line, in English, for the agent.
                "about": .string(row["about"].string ?? ""),
                "state": .string(row["state"].string ?? "off"),
            ])
        }
        let (bots, groups) = team.chatSessions
        return .object(["connectors": .array(rows), "bots": .array(bots.union(groups).sorted().map(JSON.string))])
    }
}
