import SwiftUI
import Combine

/// Before the first Mini App runs, examples included, the person agrees to what Mini Apps are:
/// made by their own Agent on this phone and run here, with nothing in Fish Pocket to publish,
/// share or download one. Nothing loads before they agree; once agreed, never asked again.
///
/// It says so because a Mini App is not a mini program of a platform that hands them out, and
/// nobody looking at the app should take it for one. The international edition can export one to a
/// file and import one (MiniAppTransfer.swift), still with nothing published or downloaded through
/// Fish Pocket, and its second point says that instead; the mainland edition's stays as it is.
@MainActor
final class MiniAppNotice: ObservableObject  {
    static let shared = MiniAppNotice()
    /// A launch argument `-dsh.miniApp.noticeAccepted NO` shows it again for a test.
    private static let key = "dsh.miniApp.noticeAccepted"

    @Published private(set) var accepted = UserDefaults.standard.bool(forKey: key)

    func accept() {
        accepted = true
        UserDefaults.standard.set(true, forKey: Self.key)
    }
}

/// In place of the app until the person agrees. `decline` is nil in the tab the app is pinned
/// to, which has nothing to go back to.
struct MiniAppNoticeView: View {
    let app: MiniApp
    let decline: (() -> Void)?

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 22) {
                    MiniAppIcon(app, size: 64)
                    Text("Mini App 只在你的手机上运行")
                        .font(.title3.weight(.semibold))
                        .multilineTextAlignment(.center)
                        .accessibilityAddTraits(.isHeader)
                    VStack(alignment: .leading, spacing: 18) {
                        point("iphone", "Mini App 是你让 Agent 在这台手机上做的小工具，文件存在本机，也在本机运行。自带的示例同样是拷进你手机里、在本机运行的。")
                        if MiniAppTransfer.available {
                            point("person.crop.circle.badge.xmark", "Fish Pocket 不提供 Mini App 的在线发布和下载。你可以把 Mini App 导出成文件自己发给别人；从文件导入的 Mini App 先在受限模式下运行，不能调用 Agent 和手机的本机能力。")
                        } else {
                            point("person.crop.circle.badge.xmark", "Fish Pocket 不提供 Mini App 的发布、分享和下载，Mini App 不能分发给别人使用。")
                        }
                        point("checkmark.shield", "Mini App 的内容和功能由 Agent 按你的要求生成，使用前请自己确认。")
                    }
                }
                .frame(maxWidth: 440)
                .padding(EdgeInsets(top: 40, leading: 24, bottom: 24, trailing: 24))
                .frame(maxWidth: .infinity)
            }
            HStack(spacing: 10) {
                if let decline {
                    Button("不同意") { Haptics.tap(); decline() }.buttonStyle(.capsule(.secondary))
                }
                Button("同意并继续") {
                    Haptics.success()
                    MiniAppNotice.shared.accept()
                }
                .buttonStyle(.capsule())
            }
            .frame(maxWidth: 440)
            .padding(EdgeInsets(top: 10, leading: 24, bottom: 22, trailing: 24))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .systemBackground))
    }

    private func point(_ symbol: String, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(Palette.ink)
                .frame(width: 28)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(Palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
