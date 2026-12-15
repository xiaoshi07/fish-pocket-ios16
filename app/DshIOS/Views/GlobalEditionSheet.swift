import SwiftUI

/// Fish Pocket Global, put before whoever uses the mainland edition with an App Store outside
/// mainland China (`GlobalEditionOffer`): once, after 「新功能」, when the app opens, while
/// `GlobalEditionOffer.announces` is on.
struct GlobalEditionSheet: View {
    let page: URL
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    /// What the page needs top to bottom, buttons and bar included: the iPad's sheet is this tall.
    @State private var height: CGFloat = 760

    var body: some View {
        NavigationStack {
            GlobalEditionContent(height: $height)
                .safeAreaInset(edge: .bottom) { actions }
                .closeButton(dismiss)
        }
        .frame(idealHeight: height)
        .fittedOnIPad()
    }

    private var actions: some View {
        VStack(spacing: 4) {
            Button {
                Haptics.tap()
                openURL(page)
                dismiss()
            } label: {
                Label("去 App Store 下载", systemImage: "arrow.down.circle.fill")
            }
            .buttonStyle(.capsule())
            Button("以后再说") { dismiss() }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Palette.secondary)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
                .buttonStyle(.plain)
        }
        .frame(maxWidth: 440)
        .padding(.horizontal, 24)
        .padding(.top, 28)
        .frame(maxWidth: .infinity)
        // The cards fade out under the buttons instead of meeting an edge.
        .background {
            LinearGradient(stops: [.init(color: Palette.grouped.opacity(0), location: 0),
                                   .init(color: Palette.grouped, location: 0.35)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
        }
    }
}

private struct GlobalEditionContent: View {
    @Binding var height: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false

    // The two editions' Fish Pocket accounts are separate (each edition has its own service), so
    // the page does not offer the account or its credits as a reason to move.
    private var features: [WhatsNew.Feature] {
        [WhatsNew.Feature(symbol: "globe", title: "能用国外模型",
                          detail: "更多模型和生图服务，海外的新功能以后也在这里更新"),
         WhatsNew.Feature(symbol: "square.on.square", title: "可以和这个 App 一起装",
                          detail: "两个 App 互不影响，这里的会话和 Bot 都还在")]
    }

    /// Under the last card, for when the page scrolls; the sheet's height leaves it out.
    private static let bottomRoom: CGFloat = 24
    /// The cards and all above them, and the bar and buttons around them.
    @State private var pageHeight: CGFloat = 600
    @State private var chrome: CGFloat = 160

    var body: some View {
        ScrollView {
            page.onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
                pageHeight = $0
                height = pageHeight - Self.bottomRoom + chrome
            }
        }
        .dshScrollBounceBehavior(.basedOnSize)
        .background {
            Backdrop()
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
            }
        }
    }

    private var page: some View {
        VStack(spacing: 26) {
            VStack(spacing: 0) {
                TwoIcons(appeared: appeared)
                header
            }
            VStack(spacing: 12) {
                ForEach(Array(features.enumerated()), id: \.element.id) { index, feature in
                    FeatureCard(feature: feature, delay: 0.42 + Double(index) * 0.08)
                }
            }
        }
        .frame(maxWidth: 520)
        .padding(.horizontal, 20)
        .padding(.bottom, Self.bottomRoom)
        .frame(maxWidth: .infinity)
    }

    private var header: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Circle().fill(Palette.spot).frame(width: 6, height: 6)
                Text("国际版上线了")
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(Palette.secondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(Palette.control, in: Capsule())
            Text(verbatim: "Fish Pocket Global")
                .font(.largeTitle.bold())
                .foregroundStyle(Palette.ink)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
                .padding(.top, 12)
        }
        .opacity(appeared ? 1 : 0)
        .offset(y: appeared || reduceMotion ? 0 : 10)
    }
}

/// The app on the home screen now, and Fish Pocket Global sliding in front of it.
private struct TwoIcons: View {
    let appeared: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var settled: Bool { appeared || reduceMotion }

    var body: some View {
        ZStack {
            AppIconMark(size: 74)
                .shadow(color: .black.opacity(0.12), radius: 12, y: 6)
                .rotationEffect(.degrees(settled ? -10 : 0))
                .offset(x: settled ? -40 : 0, y: 8)
                .opacity(0.96)
            Image("AppIconPreview/Global")
                .resizable()
                .interpolation(.high)
                .frame(width: 100, height: 100)
                .clipShape(RoundedRectangle(cornerRadius: 100 * 0.225, style: .continuous))
                .shadow(color: .black.opacity(0.18), radius: 22, y: 12)
                .rotationEffect(.degrees(settled ? 6 : 18))
                .offset(x: settled ? 32 : 120)
                .scaleEffect(settled ? 1 : 0.86)
                .opacity(appeared ? 1 : 0)
        }
        .frame(height: 132)
        .padding(.bottom, 16)
        .accessibilityHidden(true)
    }
}

/// The top of the page washed in the pink of Global's icon, fading into the page.
private struct Backdrop: View {
    @Environment(\.colorScheme) private var colorScheme

    private var wash: Color {
        colorScheme == .dark ? Color(red: 0.96, green: 0.45, blue: 0.47).opacity(0.16)
            : Color(red: 0.99, green: 0.86, blue: 0.87).opacity(0.75)
    }

    var body: some View {
        Palette.grouped
            .overlay(alignment: .top) {
                LinearGradient(colors: [wash, wash.opacity(0)], startPoint: .top, endPoint: .bottom)
                    .frame(height: 360)
            }
            .ignoresSafeArea()
    }
}

private extension View {
    /// On an iPad the form sheet is shorter than the page, and the last card would sit under the
    /// buttons: the sheet takes the content's height instead (iOS 18 on; before, the page scrolls).
    @ViewBuilder func fittedOnIPad() -> some View {
        if #available(iOS 18, *) {
            presentationSizing(.form.fitted(horizontal: false, vertical: true))
        } else {
            self
        }
    }
}
