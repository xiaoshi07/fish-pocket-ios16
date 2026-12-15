import SwiftUI

/// The service's notice (`AppNotice`), put up once when the app opens, after 「新功能」 and the
/// phone-number page: what the service wrote, in the app's own look, with its link if it has one.
/// The text is the service's and shown as it is, not translated.
struct AppNoticeSheet: View {
    let notice: AppNotice
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    /// What the page needs top to bottom, buttons and bar included: the iPad's sheet is this tall.
    @State private var height: CGFloat = 520

    var body: some View {
        NavigationStack {
            NoticeContent(notice: notice, height: $height)
                .safeAreaInset(edge: .bottom) { actions }
                .closeButton(dismiss)
        }
        .frame(idealHeight: height)
        .fittedOnIPad()
    }

    private var actions: some View {
        VStack(spacing: 4) {
            if let url = notice.url {
                Button {
                    Haptics.tap()
                    openURL(url)
                    dismiss()
                } label: {
                    Label("查看详情", systemImage: "arrow.up.right")
                }
                .buttonStyle(.capsule())
                Button("知道了") { dismiss() }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Palette.secondary)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
                    .buttonStyle(.plain)
            } else {
                Button("知道了") { dismiss() }
                    .buttonStyle(.capsule())
            }
        }
        .frame(maxWidth: 440)
        .padding(.horizontal, 24)
        .padding(.top, 28)
        .padding(.bottom, notice.url == nil ? 12 : 0)
        .frame(maxWidth: .infinity)
        // The text fades out under the buttons instead of meeting an edge.
        .background {
            LinearGradient(stops: [.init(color: Palette.grouped.opacity(0), location: 0),
                                   .init(color: Palette.grouped, location: 0.35)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
        }
    }
}

private struct NoticeContent: View {
    let notice: AppNotice
    @Binding var height: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var appeared = false
    @State private var nod = 0

    /// Under the card, for when the page scrolls; the sheet's height leaves it out.
    private static let bottomRoom: CGFloat = 24
    @State private var pageHeight: CGFloat = 400
    @State private var chrome: CGFloat = 160

    /// White on the grey page; in the dark, a step up from the near-black page.
    private var fill: Color { colorScheme == .dark ? Palette.field : Palette.background }

    var body: some View {
        ScrollView {
            page.onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
                pageHeight = $0
                height = pageHeight - Self.bottomRoom + chrome
            }
        }
        .dshScrollBounceBehavior(.basedOnSize)
        .background {
            Palette.grouped.ignoresSafeArea()
            // Spread over the bar and the buttons, so their heights are its safe area.
            Color.clear.ignoresSafeArea()
                .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top + $0.safeAreaInsets.bottom } action: {
                    chrome = $0
                    height = pageHeight - Self.bottomRoom + chrome
                }
        }
        .onAppear {
            if reduceMotion { appeared = true } else {
                withAnimation(.spring(response: 0.6, dampingFraction: 0.7).delay(0.1)) { appeared = true }
                Task {
                    try? await Task.sleep(for: .seconds(0.45))
                    nod += 1
                }
            }
        }
    }

    private var page: some View {
        VStack(spacing: 22) {
            VStack(spacing: 14) {
                Image(systemName: "megaphone.fill")
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(Palette.onInk)
                    
                    .frame(width: 72, height: 72)
                    .background(Palette.ink, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .overlay(alignment: .topTrailing) {
                        Circle().fill(Palette.spot).frame(width: 12, height: 12).offset(x: 3, y: -3)
                    }
                    .accessibilityHidden(true)
                HStack(spacing: 6) {
                    Circle().fill(Palette.spot).frame(width: 6, height: 6)
                    Text("公告")
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Palette.secondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(Palette.control, in: Capsule())
                if !notice.title.isEmpty {
                    Text(verbatim: notice.title)
                        .font(.title.bold())
                        .foregroundStyle(Palette.ink)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                }
            }
            .opacity(appeared ? 1 : 0)
            .offset(y: appeared || reduceMotion ? 0 : 10)
            if !notice.body.isEmpty {
                Text(verbatim: notice.body)
                    .font(.body)
                    .foregroundStyle(Palette.ink)
                    .lineSpacing(4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .padding(18)
                    .background(fill, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .overlay { RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Palette.stroke.opacity(0.6)) }
                    .opacity(appeared ? 1 : 0)
                    .offset(y: appeared || reduceMotion ? 0 : 22)
            }
        }
        .frame(maxWidth: 520)
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, Self.bottomRoom)
        .frame(maxWidth: .infinity)
    }
}

#if DEBUG
extension AppNotice {
    /// `-dshOpen notice` in Debug builds: something to look at before the service sends one.
    static let demo = AppNotice(
        id: "demo",
        title: "服务调整通知",
        body: "为了更好地保障服务质量，我们将在 12 月 20 日凌晨 2:00 至 4:00 进行系统维护，期间对话、生图和语音可能暂时无法使用。\n\n给你带来不便，敬请谅解。",
        url: URL(string: "https://example.com/notice"))
}
#endif

private extension View {
    /// On an iPad the form sheet is shorter than the page, and the text would sit under the
    /// buttons: the sheet takes the content's height instead (iOS 18 on; before, the page scrolls).
    @ViewBuilder func fittedOnIPad() -> some View {
        if #available(iOS 18, *) {
            presentationSizing(.form.fitted(horizontal: false, vertical: true))
        } else {
            self
        }
    }
}
