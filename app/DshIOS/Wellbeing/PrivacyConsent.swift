import SwiftUI
import Combine

/// The mainland edition asks for agreement to 用户服务协议 and 隐私政策 before anything else: on
/// the first launch, and once on the first launch after an update from a version that did not ask.
/// Until then the app reaches nothing on the network: the engine is not started (`RootView`), and
/// everything else that goes online hangs off the main view the engine brings up. The user's age is
/// asked on the same page, unless it is known already, so that minor mode covers the whole app and
/// not only the Bots. Fish Pocket Global asks nothing.
@MainActor
final class PrivacyConsent: ObservableObject  {
    static let shared = PrivacyConsent()

    /// Raised when the agreements change enough to be agreed to again.
    static let revision = 1
    private static let key = "privacyConsent"

    /// The mainland edition. Debug builds take `-dshConsent on|off`, and `-dshConsent ask` to be
    /// asked again on this launch.
    static let applies: Bool = {
        #if DEBUG
        switch UserDefaults.standard.string(forKey: "dshConsent") {
        case "on", "ask": return true
        case "off": return false
        default: break
        }
        #endif
        return Edition.isMainland
    }()

    /// Not agreed to yet: the app waits.
    @Published private(set) var needed: Bool

    private init() {
        #if DEBUG
        if UserDefaults.standard.string(forKey: "dshConsent") == "ask" { UserDefaults.standard.removeObject(forKey: Self.key) }
        #endif
        needed = Self.applies && UserDefaults.standard.integer(forKey: Self.key) < Self.revision
    }

    func agree() {
        UserDefaults.standard.set(Self.revision, forKey: Self.key)
        needed = false
    }

    /// 撤回同意 (`PersonalInfoPage`): the page comes back at once and on every launch until agreed
    /// to again. The engine already running is not stopped (it cannot start twice in one process),
    /// so agreeing again picks up where it was.
    func withdraw() {
        UserDefaults.standard.removeObject(forKey: Self.key)
        needed = true
    }
}

/// The page the mainland edition opens on until the agreements are agreed to (`PrivacyConsent`):
/// the few points to know before agreeing (the details, how long anything is kept, are the
/// agreements' own), links to both, the user's age when it is not known yet, and 同意并继续.
/// Choosing 「未满 18 周岁」 asks, if they like, for someone to call in an emergency, and goes on to
/// minor mode for a guardian to set up, as the Bots' notice did before.
struct PrivacyConsentView: View {
    @State private var adult: Bool?
    @State private var name = ""
    @State private var phone = ""
    @State private var path: [Step] = []
    @State private var declined = false
    /// Bumped by 同意 tapped before an age is picked: the page goes to the choice and shakes it.
    @State private var ageNudge = 0

    private enum Step: Hashable { case minor }
    private static let contactID = "contact"

    /// The age is asked only when the Bots' notice has not asked it already.
    private let asksAge = Wellbeing.applies && Wellbeing.shared.settings.adult == nil

    private var contact: Wellbeing.Contact? {
        let phone = phone.trimmingCharacters(in: .whitespaces)
        guard !phone.isEmpty else { return nil }
        let name = name.trimmingCharacters(in: .whitespaces)
        return Wellbeing.Contact(name: name.isEmpty ? phone : name, phone: phone)
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: 28) {
                        summary
                        if asksAge {
                            AgeChoice(adult: $adult)
                                .id(Step.minor)
                                .modifier(Shake(times: CGFloat(ageNudge)))
                                .animation(.default, value: ageNudge)
                            if adult == false {
                                EmergencyContactFields(name: $name, phone: $phone)
                                    .id(Self.contactID)
                            }
                        }
                    }
                    .frame(maxWidth: 520)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 24)
                    .frame(maxWidth: .infinity)
                }
                // The contact fields open below the buttons: bring them up, once they are laid out.
                .dshOnChangeValue(of: adult) { adult in
                    guard adult == false else { return }
                    Task {
                        try? await Task.sleep(for: .milliseconds(100))
                        withAnimation { scroll.scrollTo(Self.contactID, anchor: .bottom) }
                    }
                }
                .scrollDismissesKeyboard(.interactively)
                .background(Palette.grouped)
                .safeAreaInset(edge: .top, spacing: 0) { statusBarCover }
                .safeAreaInset(edge: .bottom) { actions(scroll) }
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: Step.self) { _ in
                MinorSetupPage(guardianFirst: true) {
                    Wellbeing.shared.setAge(adult: false, contact: contact)
                    PrivacyConsent.shared.agree()
                }
                .settingsStyle()
            }
        }
        .alert("需要你的同意", isPresented: $declined) {
            Button("再看看", role: .cancel) {}
        } message: {
            Text("同意《用户服务协议》和《隐私政策》后才能使用 Fish Pocket。可以先打开它们看看。")
        }
    }

    private var summary: some View {
        VStack(spacing: 24) {
            VStack(spacing: 8) {
                Text("欢迎使用 Fish Pocket")
                    .font(.largeTitle.bold())
                    .foregroundStyle(Palette.ink)
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                Text("使用前，请阅读《用户服务协议》和《隐私政策》。要点如下：")
                    .font(.subheadline)
                    .foregroundStyle(Palette.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 48)
            VStack(spacing: 12) {
                NoticePoint(symbol: "iphone", title: "对话和文件保存在这台设备上",
                            detail: "会话、工作区文件和设置都存在本机；日历、照片、位置等，只在你授权后读取。")
                NoticePoint(symbol: "arrow.up.message", title: "发给你选的模型服务",
                            detail: "你发出的消息和附件，以及智能体为回答你读取的文件和本机数据，会发给你选择的模型服务处理；用 Fish Pocket 账号时经 Fish Pocket 服务器转交。")
                NoticePoint(symbol: "sparkles", title: "内容由 AI 生成",
                            detail: "回复、图片和语音都由人工智能生成，可能出错，请自己判断。")
            }
            HStack(spacing: 6) {
                Link("《用户服务协议》", destination: AppLinks.userAgreement)
                Link("《隐私政策》", destination: AppLinks.privacyPolicy)
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Palette.ink)
            .frame(maxWidth: .infinity)
        }
    }

    /// No navigation bar here, so nothing keeps the page from scrolling under the clock: solid
    /// behind the status bar, fading out just below it.
    private var statusBarCover: some View {
        Color.clear
            .frame(height: 0)
            .background(alignment: .top) {
                VStack(spacing: 0) {
                    Palette.grouped
                    LinearGradient(colors: [Palette.grouped, Palette.grouped.opacity(0)], startPoint: .top, endPoint: .bottom)
                        .frame(height: 16)
                }
                .padding(.bottom, -16)
                .ignoresSafeArea(edges: .top)
            }
    }

    private var ready: Bool { !asksAge || adult != nil }

    private func actions(_ scroll: ScrollViewProxy) -> some View {
        VStack(spacing: 10) {
            Text(asksAge && adult == false
                 ? "点「同意，下一步」，即表示你已阅读并同意《用户服务协议》和《隐私政策》。"
                 : "点「同意并继续」，即表示你已阅读并同意《用户服务协议》和《隐私政策》。")
                .font(.caption)
                .foregroundStyle(Palette.secondary)
                .multilineTextAlignment(.center)
            Button(asksAge && adult == false ? "同意，下一步：请监护人设置" : "同意并继续") {
                Haptics.tap()
                if !ready {
                    // The age is further down the page: go there instead.
                    withAnimation { scroll.scrollTo(Step.minor, anchor: .center) }
                    ageNudge += 1
                } else if asksAge, adult == false {
                    path.append(.minor)
                } else {
                    if asksAge { Wellbeing.shared.setAge(adult: true, contact: nil) }
                    PrivacyConsent.shared.agree()
                }
            }
            .buttonStyle(.capsule())
            Button("不同意") { declined = true }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Palette.secondary)
                .buttonStyle(.plain)
                .frame(minHeight: 36)
        }
        .frame(maxWidth: 440)
        .padding(.horizontal, 24)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
        // Solid under the buttons, fading out just above them.
        .background(alignment: .top) {
            VStack(spacing: 0) {
                LinearGradient(colors: [Palette.grouped.opacity(0), Palette.grouped], startPoint: .top, endPoint: .bottom)
                    .frame(height: 24)
                Palette.grouped
            }
            .padding(.top, -24)
            .ignoresSafeArea()
        }
    }
}

/// 你的年龄: two capsules, and what choosing the younger one means.
struct AgeChoice: View {
    @Binding var adult: Bool?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("你的年龄").font(.headline).foregroundStyle(Palette.ink)
            HStack(spacing: 10) {
                choice("已满 18 周岁", picked: adult == true) { adult = true }
                choice("未满 18 周岁", picked: adult == false) { adult = false }
            }
            Text("未满 18 周岁会开启未成年人模式，需要监护人设置。")
                .font(.footnote)
                .foregroundStyle(Palette.secondary)
        }
    }

    private func choice(_ title: LocalizedStringKey, picked: Bool, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.select()
            withAnimation(.easeInOut(duration: 0.3)) { action() }
        } label: {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(picked ? Palette.onInk : Palette.ink)
                .frame(maxWidth: .infinity)
                .frame(height: 44)
                .background {
                    if picked { Capsule().fill(Palette.ink) } else { Capsule().strokeBorder(Palette.stroke) }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(picked ? .isSelected : [])
    }
}

/// 紧急联系人（选填）, asked of minors.
struct EmergencyContactFields: View {
    @Binding var name: String
    @Binding var phone: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("紧急联系人（选填）").font(.headline).foregroundStyle(Palette.ink)
            VStack(spacing: 0) {
                TextField("称呼，比如妈妈", text: $name)
                    .textContentType(.name)
                    .padding(.horizontal, 16)
                    .frame(height: 48)
                Divider().padding(.leading, 16)
                TextField("手机号", text: $phone)
                    .keyboardType(.phonePad)
                    .textContentType(.telephoneNumber)
                    .padding(.horizontal, 16)
                    .frame(height: 48)
            }
            .background(Palette.background, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            Text("出现安全风险时方便联系：在聊天里说到想伤害自己或被骗时，可以一键拨打。只保存在这台手机上，可以不填。")
                .font(.footnote)
                .foregroundStyle(Palette.secondary)
        }
    }
}

/// One point of a notice: a symbol in an ink square, a title and a line under it.
struct NoticePoint: View {
    let symbol: String
    let title: LocalizedStringKey
    let detail: LocalizedStringKey
    @Environment(\.colorScheme) private var colorScheme

    private var fill: Color { colorScheme == .dark ? Palette.field : Palette.background }

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Palette.onInk)
                .frame(width: 42, height: 42)
                .background(Palette.ink, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline).foregroundStyle(Palette.ink)
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .background(fill, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Palette.stroke.opacity(0.6)) }
        .accessibilityElement(children: .combine)
    }
}
