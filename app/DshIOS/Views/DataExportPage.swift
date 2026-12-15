import SwiftUI

/// 设置 → 导出 Bot: pick Bots, then share or save the file `DataExport` writes. Every Bot is
/// picked to start with.
struct DataExportPage: View {
    @EnvironmentObject private var app: AppModel
    @OptionalObservedObject private var exporter: DataExport? = nil
    @State private var bots: Set<String> = []
    @State private var picked = false

    var body: some View { statsBody.statsPage("export-bot") }

    @ViewBuilder private var statsBody: some View {
        let team = app.botTeam
        Form {
            Section {
                Text("把 Bot 的人设、形象、声音、记忆和它们的聊天导出成一个文件，可以存起来，也可以在支持的 App 里打开。")
                    .font(.subheadline)
                    .foregroundStyle(Palette.secondary)
            }
            if team.status == .ready, !team.bots.isEmpty {
                Section {
                    ForEach(team.bots) { bot in
                        Toggle(isOn: Binding(get: { bots.contains(bot.id) }, set: { on in
                            if on { bots.insert(bot.id) } else { bots.remove(bot.id) }
                        })) {
                            HStack(spacing: 12) {
                                BotAvatar(bot: bot, size: 30)
                                Text(bot.name).lineLimit(1)
                            }
                        }
                    }
                } header: {
                    Text("Bot")
                }
            }
            Section {
                outcome
            } footer: {
                Text("文件里有你和 Bot 的全部聊天、记忆，只发给你信任的地方。密钥和令牌会被遮住。")
            }
        }
        .navigationTitle("导出 Bot")
        .navigationBarTitleDisplayMode(.inline)
        .disabled(exporter?.running == true)
        .onAppear { if exporter == nil { exporter = DataExport(app: app) } }
        // Every Bot is picked to start with, once the team has answered: before that its list is empty.
        .task(id: team.status == .ready) {
            guard !picked, team.status == .ready else { return }
            bots = Set(team.bots.map(\.id))
            picked = true
            #if DEBUG
            // Checks: `-dshExportGo YES` exports every Bot at once.
            if UserDefaults.standard.bool(forKey: "dshExportGo") { exporter?.start(bots: team.bots.map(\.id)) }
            #endif
        }
        .onDisappear {
            exporter?.cancel()
            exporter?.discard()
        }
    }

    @ViewBuilder
    private var outcome: some View {
        switch exporter?.phase ?? .idle {
        case .idle, .failed:
            if case .failed(let text) = exporter?.phase {
                Text(text).font(.footnote).foregroundStyle(Palette.waiting)
            }
            Button {
                exporter?.start(bots: app.botTeam.bots.map(\.id).filter(bots.contains))
            } label: {
                Label("导出", systemImage: "square.and.arrow.up")
            }
            .disabled(bots.isEmpty)
        case .working(let text, let fraction):
            VStack(alignment: .leading, spacing: 8) {
                ProgressView(value: fraction)
                Text(text).font(.footnote).foregroundStyle(Palette.secondary).lineLimit(1)
            }
            .padding(.vertical, 4)
        case .finished(let file):
            ShareButton({ [file] }) {
                Label("分享或存储到「文件」", systemImage: "square.and.arrow.up")
            }
            Button("重新选择") { exporter?.discard() }
        }
    }
}
