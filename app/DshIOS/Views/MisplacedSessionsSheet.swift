import SwiftUI

/// Session folders whose log names another session (engine/runtime/self-repair.mjs): DSH's
/// session listing fails as a whole on one, so no session and no Bot opens. The engine only
/// finds them; this asks the user before they are moved aside (MainView), with what that does
/// and what it costs. The app's own sheet, like `PermanentDeleteSheet`: in an alert the risk
/// would be a line of grey small print.
struct MisplacedSessionsSheet: View {
    /// The folders, as `~/…`.
    let paths: [String]
    let confirm: () -> Void
    @Environment(\.dismiss) private var dismiss

    private static var risk: Text {
        let notice = Text("移走的会话不会再出现在会话列表里。").bold()
        return Text("\(notice)文件夹不会删除，会原样放进 ~/.ios/quarantined-sessions/。以后想找回，可以让 Agent 按记录里的名字放回会话目录。移动时引擎会重启一次。")
    }

    /// Folders listed by name; more than this are counted.
    private static let listed = 4

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("会话列表打不开")
                .font(.title3.weight(.semibold))
                .foregroundStyle(Palette.ink)
                .accessibilityAddTraits(.isHeader)
            Text("有 \(paths.count) 个会话文件夹的名字和里面的记录对不上，引擎因此读不出会话列表，现在所有会话和 Bot 都打不开。把出错的文件夹移出会话目录、重启引擎后，其他会话就能恢复正常。")
                .font(.subheadline)
                .foregroundStyle(Palette.secondary)
            folders
            warning
            VStack(spacing: 10) {
                Button("移走并重启") {
                    confirm()
                    dismiss()
                }
                .buttonStyle(.capsule(.primary))
                Button("暂不处理") { dismiss() }
                    .buttonStyle(.capsule(.secondary))
            }
            .padding(.top, 4)
            Text("暂不处理的话，会话和 Bot 会一直打不开，下次打开 App 时会再问你。")
                .font(.footnote)
                .foregroundStyle(Palette.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(EdgeInsets(top: 28, leading: 22, bottom: 22, trailing: 22))
        .fittedSheet()
        .fittedForm()
    }

    /// The folders' own names: the session they are in is what the user may recognize.
    private var folders: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(paths.prefix(Self.listed), id: \.self) { path in
                Text(verbatim: (path as NSString).lastPathComponent)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            if paths.count > Self.listed {
                Text("还有 \(paths.count - Self.listed) 个")
            }
        }
        .font(.footnote.monospaced())
        .foregroundStyle(Palette.secondary)
    }

    /// What moving them costs, in a box of its own, in the colours of a removal set here in
    /// both appearances (the app's ink tint is near white in dark mode).
    private var warning: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Palette.removed)
                .accessibilityHidden(true)
            Self.risk
                .foregroundStyle(Palette.removed)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.subheadline)
        .padding(14)
        .background(Palette.removedBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Palette.removed.opacity(0.3))
        }
        .accessibilityElement(children: .combine)
    }
}

private extension View {
    /// On an iPad the form sheet takes the content's height (iOS 18 on).
    @ViewBuilder func fittedForm() -> some View {
        if #available(iOS 18, *) {
            presentationSizing(.form.fitted(horizontal: false, vertical: true))
        } else {
            self
        }
    }
}

/// One ask about misplaced session folders (MainView).
struct MisplacedPrompt: Identifiable {
    let id = UUID()
    let paths: [String]
}
