import SwiftUI

// MARK: - The notice

/// Before the first Bot chat (`Wellbeing.offerNotice`): what a Bot is and how to keep safe with
/// one. The user's age is asked before the app opens (`PrivacyConsentView`); only when it is not
/// known all the same is it asked here, and choosing 「未满 18 周岁」 then goes on, as there, to an
/// emergency contact and minor mode for a guardian to set up.
struct BotNoticeSheet: View {
    @State private var adult: Bool?
    @State private var name = ""
    @State private var phone = ""
    @State private var path: [Step] = []
    /// Bumped by 「先选择你的年龄」: the page goes to the choice and shakes it, as the consent page does.
    @State private var ageNudge = 0

    private enum Step: Hashable { case minor }
    private static let ageAnchor = "age"

    private let asksAge = Wellbeing.shared.settings.adult == nil

    private var contact: Wellbeing.Contact? {
        let phone = phone.trimmingCharacters(in: .whitespaces)
        guard !phone.isEmpty else { return nil }
        let name = name.trimmingCharacters(in: .whitespaces)
        return Wellbeing.Contact(name: name.isEmpty ? phone : name, phone: phone)
    }

    private var ready: Bool { !asksAge || adult != nil }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollViewReader { scroller in
                ScrollView {
                    VStack(alignment: .leading, spacing: 28) {
                        BotNoticeContent()
                        if asksAge {
                            AgeChoice(adult: $adult)
                                .id(Self.ageAnchor)
                                .modifier(Shake(times: CGFloat(ageNudge)))
                                .animation(.default, value: ageNudge)
                            if adult == false { EmergencyContactFields(name: $name, phone: $phone) }
                        }
                        Link("隐私政策", destination: AppLinks.privacyPolicy)
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(Palette.ink)
                            .frame(maxWidth: .infinity)
                    }
                    .frame(maxWidth: 520)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 24)
                    .frame(maxWidth: .infinity)
                }
                .scrollDismissesKeyboard(.interactively)
                .background(Palette.grouped)
                .safeAreaInset(edge: .bottom) { start(scroller) }
                .closeButton { Wellbeing.shared.closeNotice() }
                .navigationDestination(for: Step.self) { _ in
                    MinorSetupPage(guardianFirst: true) {
                        Wellbeing.shared.setAge(adult: false, contact: contact)
                        Wellbeing.shared.acceptNotice()
                        Wellbeing.shared.closeNotice()
                    }
                    .settingsStyle()
                }
            }
        }
    }

    private var startTitle: LocalizedStringKey {
        if !ready { return "先选择你的年龄" }
        return asksAge && adult == false ? "下一步：请监护人设置" : "我已了解，开始使用"
    }

    /// Until an age is picked the button says so, in the quiet style, and takes the reader to the
    /// choices: on an iPad, or in a large text size, the sheet ends above them.
    private func start(_ scroller: ScrollViewProxy) -> some View {
        Button(startTitle) {
            Haptics.tap()
            if !ready {
                showAge(scroller)
            } else if asksAge, adult == false {
                path.append(.minor)
            } else {
                if asksAge { Wellbeing.shared.setAge(adult: true, contact: nil) }
                Wellbeing.shared.acceptNotice()
                Wellbeing.shared.closeNotice()
            }
        }
        .buttonStyle(.capsule(ready ? .primary : .secondary))
        .frame(maxWidth: 440)
        .padding(.horizontal, 24)
        .padding(.top, 28)
        // A form sheet on the iPad has no bottom safe area to keep it off the edge.
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity)
        .background {
            LinearGradient(stops: [.init(color: Palette.grouped.opacity(0), location: 0),
                                   .init(color: Palette.grouped, location: 0.4)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
        }
    }

    private func showAge(_ scroller: ScrollViewProxy) {
        withAnimation(.easeInOut(duration: 0.3)) { scroller.scrollTo(Self.ageAnchor, anchor: .center) }
        ageNudge += 1
    }
}

/// 设置 → 安全使用 → Bot 使用须知: the notice again.
struct BotNoticePage: View {
    var body: some View {
        ScrollView {
            BotNoticeContent()
                .frame(maxWidth: 520)
                .padding(.horizontal, 20)
                .padding(.bottom, 24)
                .frame(maxWidth: .infinity)
        }
        .background(Palette.grouped)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// What the notice says.
private struct BotNoticeContent: View {
    var body: some View {
        VStack(spacing: 24) {
            Text("使用 Bot 之前")
                .font(.largeTitle.bold())
                .foregroundStyle(Palette.ink)
                .accessibilityAddTraits(.isHeader)
                .padding(.top, 8)
            // Kept to three short points.
            VStack(spacing: 12) {
                NoticePoint(symbol: "sparkles", title: "它是 AI，不是真人", detail: "说的话不一定对，也别让它代替身边的人。")
                NoticePoint(symbol: "exclamationmark.shield", title: "转账、借钱，先问家人", detail: "钱、看病和法律上的大事，自己拿主意。")
                NoticePoint(symbol: "phone", title: "难受的时候，打个电话", detail: "心理援助热线 \(HelpLine.mentalHealth.number)，反诈专线 \(HelpLine.antiFraud.number)。")
            }
        }
    }
}

// MARK: - 设置 → 安全使用

struct WellbeingPage: View {
    private var wellbeing: Wellbeing { .shared }

    var body: some View { statsBody.statsPage("wellbeing") }

    @ViewBuilder private var statsBody: some View {
        List {
            Section {
                NavigationLink { BotNoticePage() } label: { Label("Bot 使用须知", systemImage: "doc.text") }
                NavigationLink { MinorModePage() } label: {
                    LabeledContent {
                        if wellbeing.newAlerts > 0 {
                            Text("\(wellbeing.newAlerts) 条新提醒").foregroundStyle(Palette.spot)
                        } else {
                            Text(wellbeing.minorOn ? "已开启" : "未开启")
                        }
                    } label: {
                        Label("未成年人模式", systemImage: "figure.and.child.holdinghands")
                    }
                }
                // Asked of minors only.
                if wellbeing.minorOn {
                    NavigationLink { EmergencyContactPage() } label: {
                        LabeledContent {
                            Text(wellbeing.settings.contact?.name ?? String(localized: "未设置")).lineLimit(1)
                        } label: {
                            Label("紧急联系人", systemImage: "person.crop.circle.badge.exclamationmark")
                        }
                    }
                }
            } footer: {
                Text("连续使用 2 小时，或和 Bot 聊得很久、很晚时，App 会提醒你休息。")
            }

            Section {
                ForEach(HelpLine.all) { line in
                    Link(destination: line.url) {
                        LabeledContent {
                            Text(verbatim: line.number).monospacedDigit()
                        } label: {
                            Label(line.name, systemImage: line.symbol)
                        }
                    }
                }
            } header: {
                Text("求助电话")
            } footer: {
                Text("在 Bot 聊天、群聊或通话里说到想伤害自己、被骗时，输入框上方也会出现这些电话。")
            }
        }
        .navigationTitle("安全使用")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct EmergencyContactPage: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var name = Wellbeing.shared.settings.contact?.name ?? ""
    @StateObject private var phone = Wellbeing.shared.settings.contact?.phone ?? ""

    var body: some View {
        List {
            Section {
                TextField("称呼，比如妈妈", text: $name).textContentType(.name)
                TextField("手机号", text: $phone).keyboardType(.phonePad).textContentType(.telephoneNumber)
            } footer: {
                Text("出现安全风险时方便联系：在聊天里说到想伤害自己或被骗时，可以一键拨打。只保存在这台手机上。")
            }
            if Wellbeing.shared.settings.contact != nil {
                Section {
                    Button("删除紧急联系人", role: .destructive) {
                        Wellbeing.shared.setContact(nil)
                        dismiss()
                    }
                }
            }
        }
        .navigationTitle("紧急联系人")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("保存") {
                    let phone = phone.trimmingCharacters(in: .whitespaces)
                    let name = name.trimmingCharacters(in: .whitespaces)
                    Wellbeing.shared.setContact(Wellbeing.Contact(name: name.isEmpty ? phone : name, phone: phone))
                    Haptics.success()
                    dismiss()
                }
                .disabled(phone.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
    }
}

// MARK: - The help lines

/// The numbers, in one place: the notice, 设置 → 安全使用 and the card over the composer all list
/// them from here, in the order of `all`.
struct HelpLine: Identifiable {
    let number: String
    let name: LocalizedStringKey
    let symbol: String
    var id: String { number }
    var url: URL { URL(string: "tel:\(number)")! }

    static let mentalHealth = HelpLine(number: "12356", name: "心理援助热线", symbol: "heart.text.square")
    static let antiFraud = HelpLine(number: "96110", name: "反诈专线", symbol: "shield.lefthalf.filled")
    static let police = HelpLine(number: "110", name: "报警", symbol: "light.beacon.max")
    static let ambulance = HelpLine(number: "120", name: "急救", symbol: "cross.case")
    static let all = [mentalHealth, antiFraud, police, ambulance]

    /// Those that fit what was said, in the same order as the list in Settings.
    static func lines(for help: Wellbeing.Help) -> [HelpLine] {
        let fitting: [HelpLine] = switch help {
        case .crisis: [mentalHealth, police, ambulance]
        case .fraud: [antiFraud, police]
        }
        return all.filter { line in fitting.contains { $0.id == line.id } }
    }
}

/// Above the composer of a Bot's chat or a group, and on the call screen, after the user said
/// something about hurting themselves or being scammed (`Wellbeing.heard`).
struct HelpLinesCard: View {
    let sessionId: String

    var body: some View {
        if let help = Wellbeing.shared.help[sessionId] {
            card(help)
                // The desk pet steps off it, as off the other cards over the composer.
                .deskPetObstacle()
                .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    private func card(_ help: Wellbeing.Help) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                Circle().fill(Palette.spot).frame(width: 8, height: 8).padding(.top, 6)
                VStack(alignment: .leading, spacing: 2) {
                    Text(help == .crisis ? "你不是一个人" : "先别再转钱")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Palette.ink)
                    Text(help == .crisis ? "想找人说说时，可以打这些电话，或者联系你信任的人。" : "怀疑被骗时，打反诈专线或报警，也告诉家人。")
                        .font(.caption)
                        .foregroundStyle(Palette.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                Button {
                    withAnimation(.easeInOut(duration: 0.3)) { Wellbeing.shared.closeHelp(sessionId) }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Palette.secondary)
                        .frame(width: 28, height: 28)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭")
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(HelpLine.lines(for: help)) { line in
                        chip(url: line.url) {
                            Text(verbatim: line.number).monospacedDigit()
                            Text(line.name)
                        }
                    }
                    if Wellbeing.shared.minorOn, let contact = Wellbeing.shared.settings.contact, let url = URL(string: "tel:\(contact.dialable)") {
                        chip(url: url) { Text("打给\(contact.name)") }
                    }
                }
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 8)
        .padding(.vertical, 12)
        .background(Palette.field, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func chip(url: URL, @ViewBuilder label: () -> some View) -> some View {
        Link(destination: url) {
            HStack(spacing: 5) {
                Image(systemName: "phone.fill").imageScale(.small)
                label()
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(Palette.onInk)
            .padding(.horizontal, 12)
            .frame(height: 32)
            .background(Palette.ink, in: Capsule())
        }
    }
}

// MARK: - A closed chat

/// Over a Bot's chat or a group while the notice is unread or the guardian blocked the Bot, and over
/// any conversation or Mini App once minor mode's time for the day is used up, or at night.
struct WellbeingGate: View {
    @Environment(\.dshAppModel) private var app: AppModel?
    /// The conversation it covers; nil over a Mini App.
    var sessionId: String?
    /// A Bot's chat or a group.
    var bot = false

    var body: some View {
        let route = sessionId.flatMap { app?.botTeam.route(ofSession: $0) }
        if let gate = Wellbeing.shared.gate(route, bot: bot, app: app) {
            VStack(spacing: 14) {
                Image(systemName: symbol(gate))
                    .font(.system(size: 34, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                    .padding(.bottom, 4)
                Text(title(gate))
                    .font(.title3.bold())
                    .foregroundStyle(Palette.ink)
                Text(detail(gate))
                    .font(.subheadline)
                    .foregroundStyle(Palette.secondary)
                    .multilineTextAlignment(.center)
                if gate == .notice {
                    Button("查看使用须知") { Wellbeing.shared.showNotice() }
                        .buttonStyle(.capsule())
                        .frame(maxWidth: 260)
                        .padding(.top, 8)
                }
            }
            .padding(32)
            .frame(maxWidth: 440)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Palette.background.ignoresSafeArea())
            .contentShape(Rectangle())
            .onAppear { if gate == .notice { Wellbeing.shared.offerNotice() } }
        }
    }

    private func symbol(_ gate: Wellbeing.Gate) -> String {
        switch gate {
        case .notice: "doc.text"
        case .limit: "moon.zzz"
        case .night: "moon.stars"
        case .blocked: "hand.raised"
        }
    }

    private func title(_ gate: Wellbeing.Gate) -> LocalizedStringKey {
        switch gate {
        case .notice: "先看一下使用须知"
        case .limit: "今天的使用时间到了"
        case .night: "现在是休息时间"
        case .blocked: "监护人屏蔽了这个聊天"
        }
    }

    private func detail(_ gate: Wellbeing.Gate) -> String {
        switch gate {
        case .notice: String(localized: "Bot 的回复由 AI 生成，它不是真人。读完须知就可以开始聊了。")
        case .limit: String(localized: "未成年人模式下，每天可以用 \(Wellbeing.shared.settings.minor?.limit ?? 0) 分钟。明天再来吧。")
        case .night: String(localized: "未成年人模式下，22:00 到第二天 6:00 不能使用。早上 6 点以后再来吧。")
        case .blocked: String(localized: "未成年人模式下，监护人屏蔽的 Bot 和有它的群聊都不能使用。")
        }
    }
}

// MARK: - Time in a conversation

/// On every conversation page: covered by `WellbeingGate`. A Bot's chat or a group also counts as
/// Bot time while it is on screen (by a key of its own, as a page can change its conversation in
/// place).
struct ConversationWellbeing: ViewModifier {
    let sessionId: String
    let bot: Bool
    @State private var key = UUID().uuidString

    func body(content: Content) -> some View {
        if bot {
            content
                .overlay { WellbeingGate(sessionId: sessionId, bot: true) }
                .onAppear { Wellbeing.shared.botScreen(key, session: sessionId, shown: true) }
                .onDisappear { Wellbeing.shared.botScreen(key, session: sessionId, shown: false) }
        } else {
            content.overlay { WellbeingGate(sessionId: sessionId) }
        }
    }
}

// MARK: - On the call screen

/// A reminder while the call screen is open, in place of the alert, so the call goes on.
struct WellbeingCallCard: View {
    @ObservedObject var reminder: Wellbeing.Reminder

    var body: some View {
        HStack(spacing: 12) {
            Circle().fill(Palette.spot).frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 2) {
                Text(reminder.title).font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink)
                Text(reminder.message)
                    .font(.caption)
                    .foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Button {
                Haptics.tap()
                withAnimation(.easeInOut(duration: 0.3)) { Wellbeing.shared.dismiss(reminder) }
            } label: {
                Text("知道了")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Palette.onInk)
                    .padding(.horizontal, 16)
                    .frame(height: 34)
                    .background(Palette.ink, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.leading, 16)
        .padding(.trailing, 10)
        .padding(.vertical, 10)
        .background(Palette.field, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}
