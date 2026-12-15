import SwiftUI

/// A service the agent in an ordinary conversation asked the user to connect (`connectors connect`,
/// engine/plugins/ios-connectors), under the command that asked, as the cards that switch a phone
/// capability on are. It says how the service is now, not as it was when the agent ran (the user
/// may have connected it since, here or on the 连接器 page), and opens the connector's own page to
/// connect it. Once it is connected, the latest turn's card offers 「继续」, which sends the agent
/// a message to go on; an older turn's is a grey line. A Bot asks with DS Bot's own card instead
/// (`BotRequestCards`).
struct ConnectorOfferCard: View {
    let callId: String
    /// `{kind: "connector", id, name, purpose?}`.
    let card: JSON
    @EnvironmentObject private var app: AppModel
    @Environment(\.sessionModel) private var model
    @Environment(\.conversationActions) private var actions
    @State private var open = false

    private var id: String { card["id"].string ?? "" }

    var body: some View {
        let row = app.botTeam.connector(id)
        let name = row.map(ConnectorBrand.name) ?? card["name"].string ?? id
        content(row: row, name: name)
            .sheet(isPresented: $open) {
                NavigationStack { BotConnectorPage(id: id).closeButton { open = false } }.settingsStyle()
            }
    }

    @ViewBuilder
    private func content(row: JSON?, name: String) -> some View {
        let state = row?["state"].string ?? "off"
        let tile = ConnectorIcon(row: row ?? .object(["id": .string(id), "name": .string(name)]), size: 36)
        // What the agent wants it for, or else what the service is.
        let purpose = card["purpose"].string ?? ""
        let detail = Text(verbatim: purpose.isEmpty ? row.map(ConnectorBrand.about) ?? "" : purpose)
        switch state {
        case "ready":
            if let send = actions.send, let model, !model.running, model.isLatestTurn(holding: callId) {
                ConversationCard(title: Text("\(name)已连接"), detail: Text("点继续，智能体接着做刚才的事。"), tile: tile) {
                    Button("继续") {
                        Haptics.tap()
                        send(String(localized: "\(name)已连接，继续。"))
                    }
                    .buttonStyle(.capsule(.primary, height: 36, fill: false))
                }
            } else {
                Label { Text("\(name)已连接") } icon: { Image(systemName: "checkmark.circle") }
                    .font(.footnote)
                    .foregroundStyle(Palette.secondary)
                    .padding(.vertical, 4)
            }
        case "connecting":
            ConversationCard(title: Text("\(name)正在连接"), detail: detail, tile: tile) {
                Button("查看") { open = true }
                    .buttonStyle(.capsule(.outline, height: 36, fill: false))
            }
        case "error":
            ConversationCard(title: Text("\(name)连接出错"), detail: detail, tile: tile) {
                Button("查看") { open = true }
                    .buttonStyle(.capsule(.outline, height: 36, fill: false))
            }
        default:
            ConversationCard(
                title: state == "needs-sign-in" ? Text("\(name)需要重新登录") : Text("\(name)还没连接"),
                detail: detail,
                tile: tile
            ) {
                Button("去连接") { open = true }
                    .buttonStyle(.capsule(.primary, height: 36, fill: false))
            }
        }
    }
}
