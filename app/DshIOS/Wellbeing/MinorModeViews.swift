import SwiftUI

/// 设置 → 安全使用 → 未成年人模式: what it does and the way to turn it on; once on, the guardian's
/// page behind their passcode (the day's limit on the whole app, the night, the last seven days,
/// blocked Bots, the help card's alerts).
struct MinorModePage: View {
    @EnvironmentObject private var app: AppModel
    @State private var unlocked = false
    @State private var settingUp = false
    @State private var newPasscode = false
    @State private var entry = ""
    @State private var wrong = 0
    @State private var cannotCheck = false
    @State private var askOff = false

    private var wellbeing: Wellbeing { .shared }

    var body: some View {
        Group {
            if let minor = wellbeing.settings.minor {
                if unlocked { guardian(minor) } else { locked(minor) }
            } else {
                intro
            }
        }
        .navigationTitle("未成年人模式")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(isPresented: $settingUp) {
            MinorSetupPage(guardianFirst: false) {
                settingUp = false
                unlocked = true
            }
        }
        .navigationDestination(isPresented: $newPasscode) { PasscodeChangePage() }
    }

    // MARK: Off

    private var intro: some View {
        List {
            Section {
                MinorModeEffects()
            } footer: {
                Text("由监护人设置一个 4 位密码，关闭或修改设置时都要输入。")
            }
            Section {
                Button("开启未成年人模式") { settingUp = true }
                    .foregroundStyle(Palette.ink)
            }
        }
    }

    // MARK: On, locked

    private func locked(_ minor: Wellbeing.Minor) -> some View {
        List {
            Section {
                VStack(spacing: 16) {
                    Text("请输入监护人密码")
                        .font(.headline)
                        .foregroundStyle(Palette.ink)
                    PasscodeField(code: $entry, autofocus: true, putsAwayKeyboard: false)
                        .modifier(Shake(times: CGFloat(wrong)))
                        .animation(.default, value: wrong)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
            } footer: {
                if wellbeing.newAlerts > 0 {
                    Text("有 \(wellbeing.newAlerts) 条新的风险提醒，输入密码后查看。")
                        .foregroundStyle(Palette.spot)
                }
            }
            Section {
                Button("忘记密码") { forgot() }
                    .foregroundStyle(Palette.ink)
            } footer: {
                if ContentReports.shared.available {
                    Text("误开了未成年人模式，或有其他问题，可以在「设置 → 关于 → 投诉举报」里联系我们。")
                } else {
                    Text("误开了未成年人模式，或有其他问题，可以通过 App 里的「问题反馈」联系我们。")
                }
            }
        }
        .dshOnChangeValue(of: entry) { code in
            guard code.count == 4 else { return }
            if wellbeing.checks(code) {
                Haptics.success()
                unlocked = true
            } else {
                Haptics.error()
                wrong += 1
            }
            entry = ""
        }
        .alert("无法验证", isPresented: $cannotCheck) {
            Button("好", role: .cancel) {}
        } message: {
            Text("这台设备没有设置锁屏密码，无法验证。请先在系统「设置」里设置锁屏密码，或联系我们。")
        }
    }

    /// A forgotten passcode: whoever can unlock this device sets a new one.
    private func forgot() {
        Task {
            switch await wellbeing.checkOwner() {
            case .passed:
                unlocked = true
                newPasscode = true
            case .failed: break
            case .unavailable: cannotCheck = true
            }
        }
    }

    // MARK: On, the guardian's page

    private func guardian(_ minor: Wellbeing.Minor) -> some View {
        List {
            if let alerts = minor.alerts, !alerts.isEmpty {
                Section {
                    let seen = minor.alertsSeen ?? .distantPast
                    ForEach(alerts.reversed()) { alert in
                        MinorAlertRow(alert: alert, new: alert.time > seen)
                    }
                } header: {
                    Text("风险提醒")
                } footer: {
                    Text("孩子在 Bot 聊天、群聊或通话里说到想伤害自己或被骗时，App 会显示求助电话，并在这里记一条：只记时间、在哪和哪一类，不记聊天内容，只保存在这台手机上。")
                }
            }
            Section {
                LabeledContent("今天已使用", value: MinorLimit.label(Int(wellbeing.todaySeconds / 60)))
                Picker(selection: Binding(get: { minor.limit }, set: { wellbeing.setLimit($0) })) {
                    ForEach(MinorLimit.choices(including: minor.limit), id: \.self) { Text(MinorLimit.label($0)).tag($0) }
                } label: {
                    Text("每天可以使用")
                }
                .pickerValueTint()
                if minor.under14 {
                    LabeledContent("年龄", value: String(localized: "不满 14 周岁，监护人已同意"))
                }
            } footer: {
                Text("整个 App 的使用时间都算，语音通话在后台也算。每用 30 分钟提醒一次，到了对话、Bot、Mini Apps 和语音通话都不能再用，第二天恢复。")
            }

            Section {
                Toggle("夜间也可以使用", isOn: Binding(get: { minor.nightAllowed == true }, set: { wellbeing.setNightAllowed($0) }))
            } footer: {
                Text("关闭时，每天 22:00 到第二天 6:00 不能使用对话、Bot、Mini Apps 和语音通话。")
            }

            Section {
                UsageBars(history: wellbeing.history(), limit: minor.limit)
                    .padding(.vertical, 8)
            } header: {
                Text("近 7 天")
            } footer: {
                Text("单位：分钟")
            }

            let bots = app.botTeam.bots.filter { !$0.hidden }
            if !bots.isEmpty {
                Section {
                    ForEach(bots) { bot in
                        Toggle(isOn: Binding(get: { minor.blocked.contains(bot.id) }, set: { wellbeing.setBlocked(bot.id, $0) })) {
                            Text(verbatim: bot.name)
                        }
                    }
                } header: {
                    Text("屏蔽的 Bot")
                } footer: {
                    Text("屏蔽后，这个 Bot 的聊天、通话，以及有它的群聊都不能使用。")
                }
            }

            Section {
                MinorModeEffects()
            } header: {
                Text("开启后")
            }

            Section {
                NavigationLink { PasscodeChangePage() } label: { Text("修改密码") }
                Button("关闭未成年人模式", role: .destructive) { askOff = true }
            }
        }
        // The alerts were on screen: no longer new once the page goes.
        .onDisappear { wellbeing.alertsSeenNow() }
        .alert("关闭未成年人模式？", isPresented: $askOff) {
            Button("关闭", role: .destructive) {
                wellbeing.disableMinor()
                unlocked = false
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("关闭后不再限制使用时长，Bot 也不再按未成年人对待。")
        }
    }
}

/// What minor mode changes, as a list of plain lines.
private struct MinorModeEffects: View {
    var body: some View {
        line("heart.slash", "Bot 不扮演恋人、伴侣、亲属等亲密关系")
        line("hourglass", "每天使用 App 的时长有上限，每用 30 分钟提醒一次")
        line("moon", "每天 22:00 到第二天 6:00 不能使用，监护人可以放开")
        line("lock", "浏览网页、打开链接、DeepSeek 官方网页、安装插件和聊天软件要监护人密码，连着的聊天软件会暂停")
        line("cart.badge.minus", "不能购买积分和订阅")
        line("chart.bar", "监护人能看到近 7 天的使用时长和风险提醒，能屏蔽指定的 Bot")
    }

    private func line(_ symbol: String, _ text: LocalizedStringKey) -> some View {
        Label {
            Text(text).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: symbol)
        }
    }
}

/// The guardian turns minor mode on: a passcode, entered twice, the child's age, the day's limit.
/// From the notice (`guardianFirst`) it says first that it is for the guardian.
struct MinorSetupPage: View {
    let guardianFirst: Bool
    let done: () -> Void
    @State private var code = ""
    @State private var again = ""
    @State private var under14 = false
    @State private var consent = false
    @State private var limit = MinorLimit.standard

    private var ready: Bool { code.count == 4 && again == code && (!under14 || consent) }

    var body: some View {
        List {
            if guardianFirst {
                Section {
                    MinorModeEffects()
                } header: {
                    Text("请监护人来设置")
                }
            }
            Section {
                PasscodeField(code: $code, autofocus: !guardianFirst)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            } header: {
                Text("设置 4 位监护人密码")
            } footer: {
                Text("关闭未成年人模式、修改设置时都要输入。")
            }
            if code.count == 4 {
                Section {
                    PasscodeField(code: $again, autofocus: true)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                } header: {
                    Text("再输入一次")
                } footer: {
                    if again.count == 4, again != code { Text("两次输入的密码不一样") }
                }
            }
            Section {
                Toggle("孩子不满 14 周岁", isOn: $under14.animation())
                if under14 {
                    Toggle("我是孩子的监护人，同意孩子在未成年人模式下使用 Fish Pocket", isOn: $consent)
                }
                Picker("每天可以使用", selection: $limit) {
                    ForEach(MinorLimit.choices(including: limit), id: \.self) { Text(MinorLimit.label($0)).tag($0) }
                }
                .pickerValueTint()
            }
            Section {
                Button("开启未成年人模式") {
                    Wellbeing.shared.enableMinor(passcode: code, under14: under14, limit: limit)
                    Haptics.success()
                    done()
                }
                .foregroundStyle(Palette.ink)
                .disabled(!ready)
            }
        }
        .navigationTitle("未成年人模式")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// One alert on the guardian's page: when, where, and which kind; a dot while it is new.
private struct MinorAlertRow: View {
    let alert: Wellbeing.Alert
    let new: Bool

    var body: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(new ? Palette.spot : .clear)
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(alert.kind == .crisis ? "说到想伤害自己" : "说到被骗")
                    .foregroundStyle(Palette.ink)
                Text(verbatim: "\(alert.place) · \(alert.time.formatted(date: .abbreviated, time: .shortened))")
                    .font(.caption)
                    .foregroundStyle(Palette.secondary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(new ? Text("新") : Text(verbatim: ""))
    }
}

/// A new passcode, entered twice.
private struct PasscodeChangePage: View {
    @Environment(\.dismiss) private var dismiss
    @State private var code = ""
    @State private var again = ""

    var body: some View {
        List {
            Section {
                PasscodeField(code: $code, autofocus: true)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            } header: {
                Text("新密码")
            }
            if code.count == 4 {
                Section {
                    PasscodeField(code: $again, autofocus: true)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                } header: {
                    Text("再输入一次")
                } footer: {
                    if again.count == 4, again != code { Text("两次输入的密码不一样") }
                }
            }
        }
        .navigationTitle("修改密码")
        .navigationBarTitleDisplayMode(.inline)
        .dshOnChangeValue(of: again) { value in
            guard value.count == 4, value == code else { return }
            Wellbeing.shared.changePasscode(code)
            Haptics.success()
            dismiss()
        }
    }
}

/// Four digits as four boxes, typed into a field out of sight.
struct PasscodeField: View {
    @Binding var code: String
    var autofocus = false
    /// The keypad goes once the four digits are in. Not where a wrong code is cleared for the next
    /// try.
    var putsAwayKeyboard = true
    @FocusState private var focused: Bool

    var body: some View {
        ZStack {
            // No content type: a password one brings up the Passwords bar over the keypad.
            TextField(text: $code) { EmptyView() }
                .keyboardType(.numberPad)
                .focused($focused)
                .foregroundStyle(.clear)
                .tint(.clear)
                .frame(width: 1, height: 1)
                .clipped()
                .accessibilityLabel("密码")
            HStack(spacing: 12) {
                ForEach(0..<4, id: \.self) { index in
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(index == code.count && focused ? Palette.ink : Palette.stroke, lineWidth: index == code.count && focused ? 1.5 : 1)
                        .frame(width: 48, height: 54)
                        .overlay {
                            if index < code.count { Circle().fill(Palette.ink).frame(width: 12, height: 12) }
                        }
                }
            }
            .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
        .onTapGesture { focused = true }
        .dshOnChangeValue(of: code) { value in
            let digits = String(value.filter(\.isNumber).prefix(4))
            if digits != value { code = digits }
            if digits.count == 4, putsAwayKeyboard { focused = false }
        }
        .task {
            guard autofocus else { return }
            // A field still sliding in with its page does not take the keyboard: try until it does.
            for _ in 0..<5 where !focused {
                try? await Task.sleep(for: .milliseconds(350))
                focused = true
            }
        }
    }
}

/// The day's Bot time, a bar a day.
private struct UsageBars: View {
    let history: [(day: Date, seconds: TimeInterval)]
    let limit: Int

    var body: some View {
        let peak = max(history.map(\.seconds).max() ?? 0, TimeInterval(limit * 60), 60)
        HStack(alignment: .bottom, spacing: 10) {
            ForEach(history, id: \.day) { entry in
                let today = Calendar.current.isDateInToday(entry.day)
                VStack(spacing: 6) {
                    Text(verbatim: "\(Int(entry.seconds / 60))")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(Palette.secondary)
                        .monospacedDigit()
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(today ? Palette.ink : Palette.ink.opacity(0.3))
                        .frame(height: max(3, 100 * entry.seconds / peak))
                    Group {
                        if today { Text("今天") } else { Text(entry.day, format: .dateTime.weekday(.abbreviated)) }
                    }
                        .font(.caption2)
                        .foregroundStyle(today ? Palette.ink : Palette.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .combine)
            }
        }
        .frame(height: 150, alignment: .bottom)
    }
}

enum MinorLimit {
    static let standard = 60
    static let all = [30, 45, 60, 90, 120, 180]

    static func choices(including value: Int) -> [Int] {
        all.contains(value) ? all : (all + [value]).sorted()
    }

    static func label(_ minutes: Int) -> String {
        if minutes < 60 { return String(localized: "\(minutes) 分钟") }
        if minutes % 60 == 0 { return String(localized: "\(minutes / 60) 小时") }
        return String(localized: "\(minutes / 60) 小时 \(minutes % 60) 分钟")
    }
}

/// A sideways shake, once per step of `times`: a wrong passcode, a box left unticked.
struct Shake: GeometryEffect {
    var times: CGFloat
    var animatableData: CGFloat {
        get { times }
        set { times = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 8 * sin(times * .pi * 4), y: 0))
    }
}
