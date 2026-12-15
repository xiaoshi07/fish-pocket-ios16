import SwiftUI

/// The sessions a Mini App opened with the agent (`fishpocket.agent`), under its ··· menu: they are
/// in a workspace of their own and not in the session list. Each opens as any conversation does,
/// to read it or go on with it.
struct MiniAppSessionsView: View {
    let app: MiniApp
    /// Close what this is shown in, then do `next`.
    let leave: (_ next: @escaping () -> Void) -> Void

    var body: some View {
        let sessions = MiniAppAgent.shared.sessions(of: app.id)
        List {
            if sessions.isEmpty {
                Section {
                    Text("这个 Mini App 还没让 Agent 做过事。它调用 Agent 时开的会话会列在这里。")
                        .foregroundStyle(Palette.secondary)
                }
                .groupedRow()
            } else {
                Section {
                    ForEach(sessions) { session in
                        Button {
                            leave { LinkInbox.shared.request = LinkRequest(link: .session(session.id)) }
                        } label: {
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(verbatim: MiniAppAgent.shared.title(of: session))
                                        .foregroundStyle(Palette.ink)
                                        .lineLimit(2)
                                    Text(session.updatedAt, format: .relative(presentation: .named))
                                        .font(.footnote)
                                        .foregroundStyle(Palette.secondary)
                                }
                                Spacer(minLength: 8)
                                if session.running {
                                    ProgressView().controlSize(.small)
                                }
                            }
                        }
                    }
                } footer: {
                    Text("删除这个 Mini App 时，这些会话会一起归档。")
                }
                .groupedRow()
            }
        }
        .navigationTitle("miniapp.sessions")
        .navigationBarTitleDisplayMode(.inline)
    }
}
