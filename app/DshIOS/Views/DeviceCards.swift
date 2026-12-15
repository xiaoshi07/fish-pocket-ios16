import SwiftUI
import MapKit
import Combine

/// The cards under a call that ran native commands (`device …` in bash, or a listed device tool):
/// what a command did (the event it added, the places it found, the route), where a capability
/// refused, a card that switches it on in a tap, and a service the agent asked the user to connect
/// (`connectors connect`). The engine writes what to show beside
/// the call (`DeviceOutcome`); the model never sees it, so nothing here touches its history.
///
/// A conversation's turn shows them under the call while its work is open and on their own when
/// it folds, as the pictures a turn made do; a Bot's reply shows them in order with its words. A
/// group chat shows none: its members' replies are drawn from its rounds, not from their calls.
struct DeviceCards: View {
    let call: ToolCall
    @Environment(\.hiddenDeviceCards) private var hidden

    var body: some View {
        let shown = call.device.enumerated().filter { index, _ in
            !hidden.contains(DeviceOutcome.key(call.id, index))
        }
        if !shown.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(shown, id: \.offset) { index, outcome in
                    if let kind = outcome.refused {
                        PermissionCard(callId: call.id, refusal: DeviceRefusal(key: DeviceOutcome.key(call.id, index), capability: outcome.capability, kind: kind))
                    } else if outcome.isConnectorOffer {
                        ConnectorOfferCard(callId: call.id, card: outcome.card)
                    } else {
                        DeviceResultCard(card: outcome.card)
                    }
                }
            }
        }
    }

    /// What of the turn's outcomes not to draw (`DeviceOutcome.hidden`).
    static func hidden(in calls: [ToolCall]) -> Set<String> {
        DeviceOutcome.hidden(in: calls.map { ($0.id, $0.device) })
    }
}

/// What a turn's cards need to know of each other: which to leave out.
struct DeviceCardsOfTurn: ViewModifier {
    let calls: [ToolCall]

    func body(content: Content) -> some View {
        content.environment(\.hiddenDeviceCards, calls.isEmpty ? [] : DeviceCards.hidden(in: calls))
    }
}

extension EnvironmentValues {
    /// Cards of a turn a later or a weightier one made needless (`DeviceOutcome.hidden`).
    @Entry var hiddenDeviceCards: Set<String> = []
}

extension SessionModel {
    /// Whether the call is in the conversation's latest turn: nothing the user or an automation
    /// sent has come after it, so 「继续」 on its card goes on with what it was doing.
    func isLatestTurn(holding callId: String) -> Bool {
        var later: Set<Int> = []
        for item in items.reversed() {
            switch item {
            case .user, .trigger:
                return false
            case .assistant(let turn, let blocks, _, _):
                if blocks.contains(where: { if case .tool(let call) = $0 { call.id == callId } else { false } }) {
                    return later.allSatisfy { $0 == turn }
                }
                later.insert(turn)
            default:
                continue
            }
        }
        return false
    }

    /// The refusals the agent is still waiting on, across the turns 「继续」 began
    /// (`DeviceOutcome.waiting`): one 「继续」 speaks for all of them that are fixed.
    var waitingRefusals: [DeviceRefusal] {
        let steps: [DeviceStep] = items.compactMap { item in
            switch item {
            case .assistant(_, let blocks, _, _):
                let calls = blocks.compactMap { block -> (callId: String, outcomes: [DeviceOutcome])? in
                    if case .tool(let call) = block, !call.device.isEmpty { return (call.id, call.device) }
                    return nil
                }
                return calls.isEmpty ? nil : .work(calls)
            case .user(_, let text, let attachments, _):
                return .said(attachments.isEmpty ? text : nil)
            case .trigger, .questionReply, .moderated:
                return .said(nil)
            default:
                return nil
            }
        }
        return DeviceOutcome.waiting(in: steps, naming: NativeCapability.title(of:))
    }
}

// MARK: - Switching a capability on

/// A capability the agent found off. It says what is wrong as things stand now, not as they
/// were when the agent ran (the user may have fixed it since), and offers the one step that
/// fixes it: iOS's own prompt, this app's page in Settings, the Health app, or the capability's
/// write setting. Once it is on, it offers 「继续」, which sends the agent a message to go on, while
/// the agent is still waiting on it: it was refused since the user last wrote anything of their own
/// (`SessionModel.waitingRefusals`). Of several fixed, the last offers it for all of them
/// (`DeviceContinue`); the others, and those the agent no longer waits on, are grey lines.
private struct PermissionCard: View {
    let callId: String
    let refusal: DeviceRefusal
    @Environment(\.sessionModel) private var model
    @Environment(\.conversationActions) private var actions
    @State private var asking = false
    /// The user said no to iOS's prompt from this card just now.
    @State private var declined = false
    @State private var failure: String?
    @State private var capabilitiesOpen = false

    private var states: CapabilityStates { .shared }
    private var capabilityId: String { refusal.capability }
    /// `off`, `denied`, `restricted`, `insufficient` or `read-only`.
    private var kind: String { refusal.kind }
    private var capability: NativeCapability? { NativeCapability.named(capabilityId) }
    private var name: String { capability?.title ?? capabilityId }
    private var icon: String { capability?.icon ?? "square.grid.2x2" }
    private var readOnly: Bool { refusal.writable }

    var body: some View {
        content
            .task { await refresh() }
            // Back from Settings or the Health app: what was changed there shows at once.
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
                Task { await refresh() }
            }
            .sheet(isPresented: $capabilitiesOpen, onDismiss: { Task { await refresh() } }) {
                SheetStack { NativeCapabilitiesView() }.environment(\.systemLists, true)
            }
            .alert("没能打开", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
                Button("好", role: .cancel) { failure = nil }
            } message: {
                Text(failure ?? "")
            }
    }

    private var current: CapabilityPermission { states.permission(capabilityId, refused: kind) }

    private var done: Bool { states.fixed(refusal) }

    /// The 「继续」, if any refusal the agent waits on is fixed.
    private var going: DeviceContinue? {
        model.flatMap { DeviceContinue($0.waitingRefusals, fixed: states.fixed) }
    }

    @ViewBuilder
    private var content: some View {
        if done {
            let title: Text = readOnly ? Text("\(name)可以修改了") : Text("\(name)已开启")
            if let send = actions.send, let model, !model.running, let going, going.host == refusal.key {
                ConversationCard(title: title, detail: Text("点继续，智能体接着做刚才的事。"), icon: icon) {
                    Button("继续") {
                        Haptics.tap()
                        send(going.message(naming: NativeCapability.title(of:)))
                    }
                    .buttonStyle(.capsule(.primary, height: 36, fill: false))
                }
            } else {
                Label { title } icon: { Image(systemName: "checkmark.circle") }
                    .font(.footnote)
                    .foregroundStyle(Palette.secondary)
                    .padding(.vertical, 4)
            }
        } else if readOnly {
            ConversationCard(title: Text("\(name)只能查看"), detail: Text("你把它的「写入」设成了「不允许」，智能体改不了。"), icon: icon) {
                Button("打开本机能力") { capabilitiesOpen = true }
                    .buttonStyle(.capsule(.outline, height: 36, fill: false))
            }
        } else if kind == "restricted" {
            ConversationCard(title: Text("\(name)被这台设备限制了"), detail: Text("可能是「屏幕使用时间」或管理描述文件设的限制，解除后才能使用。"), icon: "lock") {
                EmptyView()
            }
        } else {
            switch current {
            case .notDetermined:
                ConversationCard(title: Text("\(name)还没开启"), detail: Text(capability?.detail ?? ""), icon: icon) {
                    // The spinner sits over the hidden label, so the capsule keeps its width.
                    Button { Task { await enable() } } label: {
                        Text("开启\(name)")
                            .opacity(asking ? 0 : 1)
                            .overlay { if asking { ProgressView().controlSize(.small).tint(Palette.onInk) } }
                    }
                    .buttonStyle(.capsule(.primary, height: 36, fill: false))
                    .disabled(asking)
                }
            case .denied:
                ConversationCard(
                    title: declined ? Text("\(name)没有开启") : Text("\(name)在系统设置里关着"),
                    detail: declined ? Text("你在系统的授权框里选了不允许。以后要用，可以到系统设置里打开。") : Text("iOS 只问一次，现在要到系统设置里打开。"),
                    icon: icon
                ) {
                    settingsButton
                }
            case .insufficient(let detail):
                ConversationCard(title: Text("\(name)只开了一部分"), detail: Text("现在是「\(String(localized: detail))」，到系统设置里改成完全访问就行。"), icon: icon) {
                    settingsButton
                }
            case .unsupported(let why):
                ConversationCard(title: Text("\(name)在这台设备上用不了"), detail: Text(why), icon: icon) {
                    EmptyView()
                }
            case .allowed, .asked, .notNeeded:
                EmptyView()
            }
        }
    }

    private var settingsButton: some View {
        Button("去设置") { CapabilityAccess.openSettings() }
            .buttonStyle(.capsule(.outline, height: 36, fill: false))
    }

    private func enable() async {
        guard let capability, !asking else { return }
        asking = true
        let error = await CapabilityAccess.request(capability)
        asking = false
        await refresh()
        if let error {
            failure = error
        } else if case .denied = current {
            declined = true
        } else if done {
            Haptics.success()
        }
    }

    private func refresh() async {
        await states.refresh(refusal)
    }
}

/// Where each capability the permission cards are about stands now. Shared, so a card can tell
/// which of its turn's other refusals are fixed too (`DeviceContinue`), and every card about one
/// capability changes the moment any of them learns something new.
@MainActor
final class CapabilityStates: ObservableObject  {
    static let shared = CapabilityStates()
    @Published private var permissions: [String: CapabilityPermission] = [:]
    @Published private var policies: [String: DshWritePolicy] = [:]

    /// What iOS says at once when it can, otherwise the last answer; before the first answer the
    /// few it answers only later (alarms, health, notifications) are taken to be as the refusal
    /// found them.
    func permission(_ capabilityId: String, refused kind: String) -> CapabilityPermission {
        // Read first, so a later answer redraws whoever asked.
        let known = permissions[capabilityId]
        if let capability = NativeCapability.named(capabilityId), let now = CapabilityAccess.immediateStatus(of: capability) {
            return now
        }
        if let known { return known }
        return kind == "off" ? .notDetermined : .denied
    }

    func writes(_ capabilityId: String) -> DshWritePolicy {
        policies[capabilityId] ?? DshNativeWritePolicyFor(capabilityId)
    }

    /// The refusal no longer holds: the agent can try again.
    func fixed(_ refusal: DeviceRefusal) -> Bool {
        if refusal.writable { return writes(refusal.capability) != .blocked }
        switch permission(refusal.capability, refused: refusal.kind) {
        // Health never says what was allowed: once asked, the agent can try again.
        case .allowed, .asked, .notNeeded: return true
        default: return false
        }
    }

    func refresh(_ refusal: DeviceRefusal) async {
        if refusal.writable {
            policies[refusal.capability] = DshNativeWritePolicyFor(refusal.capability)
        } else if let capability = NativeCapability.named(refusal.capability) {
            let now = await CapabilityAccess.status(of: capability)
            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { permissions[refusal.capability] = now }
        }
    }
}

// MARK: - What a command did

/// One card from `cards.mjs`, by its kind. A kind this build does not know draws nothing.
private struct DeviceResultCard: View {
    let card: JSON

    var body: some View {
        switch card["kind"].string {
        case "event": EventCard(event: card["event"], before: card["before"], action: card["action"].string)
        case "events": EventsCard(events: card["events"].array, total: card["total"].int)
        case "reminder": ReminderCard(reminder: card["reminder"], action: card["action"].string)
        case "reminders": RemindersCard(reminders: card["reminders"].array, total: card["total"].int)
        case "alarm": AlarmCard(alarm: card["alarm"], action: card["action"].string)
        case "alarms": AlarmsCard(alarms: card["alarms"].array, total: card["total"].int)
        case "places": PlacesCard(places: card["places"].array, total: card["total"].int, query: card["query"].string)
        case "route": RouteCard(route: card)
        case "here": HereCard(here: card)
        default: EmptyView()
        }
    }
}

/// What the card's foot says happened, with the calendar's or list's colour beside its name.
private struct CardFoot<Trailing: View>: View {
    var color: String?
    var source: String?
    var status: LocalizedStringKey?
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                if let color, let tint = Color(hex: color) {
                    Circle().fill(tint).frame(width: 8, height: 8).accessibilityHidden(true)
                }
                Group {
                    switch (source?.isEmpty == false ? source : nil, status) {
                    case let (source?, status?): Text(verbatim: source + " · ") + Text(status)
                    case let (source?, nil): Text(verbatim: source)
                    case let (nil, status?): Text(status)
                    case (nil, nil): Text(verbatim: "")
                    }
                }
                .lineLimit(1)
            }
            .font(.caption)
            .foregroundStyle(Palette.secondary)
            Spacer(minLength: 8)
            trailing
        }
    }
}

/// The capsule that opens what a card shows in its own app.
private struct OpenButton: View {
    let title: LocalizedStringKey
    let url: URL?

    var body: some View {
        if let url {
            Button(title) { UIApplication.shared.open(url) }
                .buttonStyle(.capsule(.outline, height: 32, fill: false))
                .lineLimit(1)
                .fixedSize()
        }
    }
}

/// A list card's count of what it left out.
private struct MoreLine: View {
    let shown: Int
    let total: Int?

    var body: some View {
        if let total, total > shown {
            Text("还有 \(total - shown) 个").font(.caption).foregroundStyle(Palette.faint)
        }
    }
}

private enum CardDates {
    private static let parser: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    static func date(_ value: JSON) -> Date? { value.string.flatMap { parser.date(from: $0) } }

    /// 「12月5日 周五 09:00–10:00」, or the day and 「全天」.
    static func span(start: Date?, end: Date?, allDay: Bool) -> Text {
        guard let start else { return Text(verbatim: "") }
        if allDay {
            let day = start.formatted(.dateTime.month().day().weekday(.abbreviated))
            return Text(verbatim: day + " · ") + Text("全天")
        }
        guard let end, end > start else { return Text(start.formatted(.dateTime.month().day().weekday(.abbreviated).hour().minute())) }
        return Text((start..<end).formatted(.interval.month().day().weekday(.abbreviated).hour().minute()))
    }

    /// `calshow:` opens Calendar on the day.
    static func calendar(at date: Date?) -> URL? {
        URL(string: "calshow:\(Int((date ?? .now).timeIntervalSinceReferenceDate))")
    }
}

/// The day an event falls on, as a calendar leaf: month over day.
private struct DayLeaf: View {
    let date: Date?
    var color: String?

    var body: some View {
        VStack(spacing: 0) {
            Text(date?.formatted(.dateTime.month(.abbreviated)) ?? "")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(color.flatMap { Color(hex: $0) } ?? Palette.spot)
            Text(date?.formatted(.dateTime.day()) ?? "–")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Palette.ink)
                .monospacedDigit()
        }
        .frame(width: 36, height: 40)
        .background(Palette.background, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityHidden(true)
    }
}

private struct EventCard: View {
    let event: JSON
    let before: JSON
    let action: String?

    var body: some View {
        let start = CardDates.date(event["start"]), end = CardDates.date(event["end"])
        let allDay = event["allDay"].bool ?? false
        let deleted = action == "deleted"
        let was = CardDates.date(before["start"]).map { ($0, CardDates.date(before["end"]), before["allDay"].bool ?? false) }
        let moved = was.map { $0.0 != start || $0.1 != end || $0.2 != allDay } ?? false
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                DayLeaf(date: start, color: event["color"].string)
                VStack(alignment: .leading, spacing: 3) {
                    titleText(event["title"].string)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Palette.ink)
                        .strikethrough(deleted)
                    if moved, let was {
                        CardDates.span(start: was.0, end: was.1, allDay: was.2)
                            .font(.footnote).foregroundStyle(Palette.faint).strikethrough()
                    }
                    CardDates.span(start: start, end: end, allDay: allDay)
                        .font(.footnote).foregroundStyle(Palette.secondary)
                    if let location = event["location"].string, !location.isEmpty {
                        Label(location, systemImage: "mappin.and.ellipse")
                            .font(.footnote).foregroundStyle(Palette.secondary).lineLimit(2)
                    }
                }
            }
            CardFoot(color: event["color"].string, source: event["calendar"].string, status: status) {
                if !deleted { OpenButton(title: "在日历中打开", url: CardDates.calendar(at: start)) }
            }
        }
        .cardShell()
        .opacity(deleted ? 0.7 : 1)
        .accessibilityElement(children: .combine)
    }

    private var status: LocalizedStringKey? {
        switch action {
        case "created": "已添加"
        case "updated": "已修改"
        case "deleted": "已删除"
        default: nil
        }
    }
}

private func titleText(_ title: String?) -> Text {
    if let title, !title.isEmpty { return Text(verbatim: title) }
    return Text("无标题")
}

private struct EventsCard: View {
    let events: [JSON]
    let total: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(events.enumerated()), id: \.offset) { _, event in
                HStack(alignment: .top, spacing: 10) {
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(event["color"].string.flatMap { Color(hex: $0) } ?? Palette.faint)
                        .frame(width: 3)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        titleText(event["title"].string)
                            .font(.subheadline.weight(.medium)).foregroundStyle(Palette.ink).lineLimit(1)
                        CardDates.span(start: CardDates.date(event["start"]), end: CardDates.date(event["end"]), allDay: event["allDay"].bool ?? false)
                            .font(.footnote).foregroundStyle(Palette.secondary).lineLimit(1)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
            }
            HStack {
                MoreLine(shown: events.count, total: total)
                Spacer(minLength: 8)
                OpenButton(title: "在日历中打开", url: CardDates.calendar(at: CardDates.date(events.first?["start"] ?? .null)))
            }
        }
        .cardShell()
    }
}

/// Reminders opens on its lists; there is no link to one reminder.
private let remindersApp = URL(string: "x-apple-reminderkit://")

private struct ReminderMark: View {
    let done: Bool
    var color: String?

    var body: some View {
        let tint = color.flatMap { Color(hex: $0) } ?? Palette.secondary
        Image(systemName: done ? "checkmark.circle.fill" : "circle")
            .font(.system(size: 20))
            .foregroundStyle(tint)
            .accessibilityHidden(true)
    }
}

private struct ReminderCard: View {
    let reminder: JSON
    let action: String?

    var body: some View {
        let completed = reminder["completed"].bool ?? (action == "completed")
        let deleted = action == "deleted"
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                // A deleted one's circle in grey: in its list's colour it reads as one still to tick.
                ReminderMark(done: completed, color: deleted ? nil : reminder["color"].string)
                VStack(alignment: .leading, spacing: 3) {
                    titleText(reminder["title"].string)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(completed ? Palette.secondary : Palette.ink)
                        .strikethrough(completed || deleted)
                    if let due = CardDates.date(reminder["due"]) {
                        Text(due.formatted(.dateTime.month().day().weekday(.abbreviated).hour().minute()))
                            .font(.footnote).foregroundStyle(Palette.secondary)
                    }
                }
            }
            CardFoot(color: reminder["color"].string, source: reminder["list"].string, status: status) {
                if !deleted { OpenButton(title: "在提醒事项中打开", url: remindersApp) }
            }
        }
        .cardShell()
        .opacity(deleted ? 0.7 : 1)
        .accessibilityElement(children: .combine)
    }

    private var status: LocalizedStringKey? {
        switch action {
        case "created": "已添加"
        case "completed": "已完成"
        case "deleted": "已删除"
        default: nil
        }
    }
}

private struct RemindersCard: View {
    let reminders: [JSON]
    let total: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(reminders.enumerated()), id: \.offset) { _, reminder in
                let completed = reminder["completed"].bool ?? false
                HStack(alignment: .top, spacing: 10) {
                    ReminderMark(done: completed, color: reminder["color"].string)
                    VStack(alignment: .leading, spacing: 2) {
                        titleText(reminder["title"].string)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(completed ? Palette.secondary : Palette.ink)
                            .strikethrough(completed)
                            .lineLimit(1)
                        if let due = CardDates.date(reminder["due"]) {
                            Text(due.formatted(.dateTime.month().day().weekday(.abbreviated).hour().minute()))
                                .font(.footnote).foregroundStyle(Palette.secondary).lineLimit(1)
                        }
                    }
                }
                .accessibilityElement(children: .combine)
            }
            HStack {
                MoreLine(shown: reminders.count, total: total)
                Spacer(minLength: 8)
                OpenButton(title: "在提醒事项中打开", url: remindersApp)
            }
        }
        .cardShell()
    }
}

private enum AlarmText {
    private static let weekdays = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]

    static func time(_ alarm: JSON) -> String {
        guard let hour = alarm["hour"].int, let minute = alarm["minute"].int,
              let date = Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: .now) else { return "--:--" }
        return date.formatted(.dateTime.hour(.twoDigits(amPM: .abbreviated)).minute(.twoDigits))
    }

    /// The day one set for a day rings on, as the 活动 tab writes it (the year too when it is not this
    /// one); otherwise the days of the week it rings on.
    static func days(_ alarm: JSON) -> Text {
        guard let day = day(alarm) else { return repeats(alarm) }
        let style = Date.FormatStyle.dateTime.month(.abbreviated).day().weekday(.abbreviated)
        let thisYear = Calendar.current.isDate(day, equalTo: .now, toGranularity: .year)
        return Text(verbatim: day.formatted(thisYear ? style : style.year()))
    }

    /// The day of one set for a day: `date` is that day in the phone's calendar (2026-12-20).
    private static func day(_ alarm: JSON) -> Date? {
        let parts = (alarm["date"].string ?? "").split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))
    }

    /// 「工作日」「每天」「周末」, the days themselves, or 「只响一次」.
    private static func repeats(_ alarm: JSON) -> Text {
        let days = Set(alarm["repeatWeekdays"].array.compactMap { $0.string.flatMap { weekdays.firstIndex(of: $0) } })
        switch days {
        case []: return Text("只响一次")
        case Set(0...6): return Text("每天")
        case [1, 2, 3, 4, 5]: return Text("工作日")
        case [0, 6]: return Text("周末")
        case let one where one.count == 1:
            // 「每星期一」: a lone 「周一」 reads as the day it rings once.
            return Text("每\(Calendar.current.weekdaySymbols[one.first!])")
        default:
            // Monday first, as alarms list them in China; the names are the system's.
            let symbols = Calendar.current.shortWeekdaySymbols
            let ordered = days.sorted { ($0 + 6) % 7 < ($1 + 6) % 7 }
            return Text(ListFormatter.localizedString(byJoining: ordered.map { symbols[$0] }))
        }
    }
}

private struct AlarmCard: View {
    let alarm: JSON
    let action: String?

    var body: some View {
        let cancelled = action == "cancelled"
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(AlarmText.time(alarm))
                    .font(.system(size: 36, weight: .light))
                    .monospacedDigit()
                    .foregroundStyle(cancelled ? Palette.faint : Palette.ink)
                    .strikethrough(cancelled)
                VStack(alignment: .leading, spacing: 2) {
                    if let title = alarm["title"].string, !title.isEmpty {
                        Text(verbatim: title).font(.subheadline.weight(.medium)).foregroundStyle(Palette.ink).lineLimit(1)
                    }
                    AlarmText.days(alarm).font(.footnote).foregroundStyle(Palette.secondary)
                }
                Spacer(minLength: 0)
            }
            CardFoot(status: cancelled ? "已取消" : "已设好") { EmptyView() }
        }
        .cardShell()
        .accessibilityElement(children: .combine)
    }
}

private struct AlarmsCard: View {
    let alarms: [JSON]
    let total: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(alarms.enumerated()), id: \.offset) { _, alarm in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(AlarmText.time(alarm))
                        .font(.system(size: 24, weight: .light))
                        .monospacedDigit()
                        .foregroundStyle(Palette.ink)
                    VStack(alignment: .leading, spacing: 1) {
                        if let title = alarm["title"].string, !title.isEmpty {
                            Text(verbatim: title).font(.footnote.weight(.medium)).foregroundStyle(Palette.ink).lineLimit(1)
                        }
                        AlarmText.days(alarm).font(.caption).foregroundStyle(Palette.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            MoreLine(shown: alarms.count, total: total)
        }
        .cardShell()
    }
}

// MARK: - Maps

private struct PlacesCard: View {
    let places: [JSON]
    let total: Int?
    let query: String?

    var body: some View {
        let pins = places.enumerated().compactMap { index, place in
            MapPin(place["latitude"], place["longitude"], .number(index + 1))
        }
        VStack(alignment: .leading, spacing: 10) {
            MapStill(pins: pins)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(places.enumerated()), id: \.offset) { index, place in
                    Button {
                        if let url = place["mapsUrl"].string.flatMap(URL.init(string:)) { UIApplication.shared.open(url) }
                    } label: {
                        HStack(spacing: 10) {
                            PinNumber(number: index + 1)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: place["name"].string ?? "")
                                    .font(.subheadline.weight(.medium)).foregroundStyle(Palette.ink).lineLimit(1)
                                if let address = place["address"].string, !address.isEmpty {
                                    Text(verbatim: address).font(.footnote).foregroundStyle(Palette.secondary).lineLimit(1)
                                }
                            }
                            Spacer(minLength: 8)
                            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Palette.faint)
                        }
                        .padding(.vertical, 6)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            if let total, total > places.count {
                HStack {
                    MoreLine(shown: places.count, total: total)
                    Spacer(minLength: 8)
                    if let query, !query.isEmpty {
                        OpenButton(title: "在地图中查看全部", url: MapLinks.search(query))
                    }
                }
            }
        }
        .cardShell()
    }
}

private struct RouteCard: View {
    let route: JSON

    var body: some View {
        let from = route["from"], to = route["to"]
        let pins = [MapPin(from["latitude"], from["longitude"], .start), MapPin(to["latitude"], to["longitude"], .end)].compactMap { $0 }
        let mode = route["mode"].string ?? "driving"
        VStack(alignment: .leading, spacing: 12) {
            MapStill(pins: pins)
            HStack(spacing: 12) {
                CardIconTile(systemImage: Self.icon(mode))
                Text(verbatim: Self.summary(seconds: route["seconds"].double, meters: route["meters"].double))
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink)
                Spacer(minLength: 8)
                OpenButton(title: "在地图中打开", url: MapLinks.directions(from: from, to: to, mode: mode))
            }
            // The full width under the row: beside the button a phone has room for half a place's name.
            if let fromName = Self.name(of: from), let toName = Self.name(of: to) {
                Text("从\(fromName)到\(toName)").font(.footnote).foregroundStyle(Palette.secondary).lineLimit(2)
            } else if let road = route["name"].string, !road.isEmpty {
                Text("途经\(road)").font(.footnote).foregroundStyle(Palette.secondary).lineLimit(2)
            }
        }
        .cardShell()
        .accessibilityElement(children: .combine)
    }

    /// What an end is called, when an earlier card in the conversation showed that point
    /// (`DeviceOutcome.namingRouteEnds`). Nothing otherwise: its coordinates are no name.
    private static func name(of end: JSON) -> String? {
        if end["here"].bool == true { return String(localized: "你现在的位置") }
        return end["name"].string.flatMap { $0.isEmpty ? nil : $0 }
    }

    private static func icon(_ mode: String) -> String {
        switch mode {
        case "walking": "figure.walk"
        case "transit": "tram.fill"
        default: "car.fill"
        }
    }

    /// 「32 分钟 · 12.4 公里」, in the reader's own units.
    private static func summary(seconds: Double?, meters: Double?) -> String {
        var parts: [String] = []
        if let seconds {
            let formatter = DateComponentsFormatter()
            formatter.unitsStyle = .short
            formatter.allowedUnits = seconds >= 3600 ? [.hour, .minute] : [.minute]
            parts.append(formatter.string(from: max(60, seconds)) ?? "")
        }
        if let meters { parts.append(Self.distance(meters)) }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    static func distance(_ meters: Double) -> String {
        let formatter = MeasurementFormatter()
        formatter.unitOptions = .naturalScale
        formatter.unitStyle = .medium
        formatter.numberFormatter.maximumFractionDigits = meters < 1000 ? 0 : 1
        return formatter.string(from: Measurement(value: meters, unit: UnitLength.meters))
    }
}

private struct HereCard: View {
    let here: JSON

    var body: some View {
        let accuracy = here["accuracyMeters"].double
        let pin = MapPin(here["latitude"], here["longitude"], .here(accuracy: accuracy ?? 0))
        VStack(alignment: .leading, spacing: 12) {
            if let pin { MapStill(pins: [pin]) }
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("你现在的位置").font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink)
                    if let accuracy {
                        Text("误差约 \(RouteCard.distance(accuracy))").font(.footnote).foregroundStyle(Palette.secondary)
                    }
                    if pin != nil {
                        Text(verbatim: String(format: "%.4f, %.4f", here["latitude"].double ?? 0, here["longitude"].double ?? 0))
                            .font(.caption).foregroundStyle(Palette.faint).monospacedDigit().lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                if let pin { OpenButton(title: "在地图中打开", url: MapLinks.point(pin)) }
            }
        }
        .cardShell()
        .accessibilityElement(children: .combine)
    }
}

/// A point on a card's map, in the map's own coordinates.
struct MapPin: Hashable {
    enum Kind: Hashable {
        case number(Int)
        case start
        case end
        case here(accuracy: Double)
    }

    let latitude: Double
    let longitude: Double
    let kind: Kind

    /// Every point is already in the map's terms, the phone's own included: in mainland China,
    /// where Apple's map is drawn on GCJ-02, `location current` shifts its fix before handing it over.
    init?(_ latitude: JSON, _ longitude: JSON, _ kind: Kind) {
        guard let lat = latitude.double, let lon = longitude.double, abs(lat) <= 90, abs(lon) <= 180 else { return nil }
        self.latitude = lat
        self.longitude = lon
        self.kind = kind
    }

    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }
}

private enum MapLinks {
    static func search(_ query: String) -> URL? {
        var parts = URLComponents(string: "maps://")
        parts?.queryItems = [URLQueryItem(name: "q", value: query)]
        return parts?.url
    }

    static func point(_ pin: MapPin) -> URL? {
        URL(string: "maps://?ll=\(pin.latitude),\(pin.longitude)")
    }

    static func directions(from: JSON, to: JSON, mode: String) -> URL? {
        guard let fromLat = from["latitude"].double, let fromLon = from["longitude"].double,
              let toLat = to["latitude"].double, let toLon = to["longitude"].double else { return nil }
        let flag = switch mode {
        case "walking": "w"
        case "transit": "r"
        default: "d"
        }
        return URL(string: "maps://?saddr=\(fromLat),\(fromLon)&daddr=\(toLat),\(toLon)&dirflg=\(flag)")
    }
}

private struct PinNumber: View {
    let number: Int

    var body: some View {
        Text(verbatim: "\(number)")
            .font(.caption2.weight(.bold))
            .monospacedDigit()
            .foregroundStyle(Palette.onInk)
            .frame(width: 20, height: 20)
            .background(Palette.ink, in: Circle())
            .accessibilityHidden(true)
    }
}

/// A map on a card, as a picture. The timeline is not lazy: a live map in each card would be a map
/// view each, all at once in a long chat. The picture is taken once per size and look, and kept.
private struct MapStill: View {
    let pins: [MapPin]
    var height: CGFloat = 136
    @Environment(\.colorScheme) private var scheme
    @Environment(\.displayScale) private var scale
    @State private var width: CGFloat = 0
    @State private var shot: MapShots.Shot?

    var body: some View {
        let key = MapShots.key(pins: pins, width: width, height: height, dark: scheme == .dark)
        ZStack(alignment: .topLeading) {
            Palette.background
            if let shot, shot.key == key {
                ZStack(alignment: .topLeading) {
                    Image(uiImage: shot.image).resizable()
                    ForEach(Array(pins.enumerated()), id: \.offset) { index, pin in
                        if index < shot.points.count {
                            MapPinMark(pin: pin, metersPerPoint: shot.metersPerPoint)
                                .position(shot.points[index])
                        }
                    }
                }
                .transition(.opacity)
            } else {
                // Still coming, or the map could not be loaded: a map's place, not a black hole.
                Image(systemName: "map")
                    .font(.system(size: 22, weight: .light))
                    .foregroundStyle(Palette.faint)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(height: height)
        .frame(maxWidth: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityHidden(true)
        .task(id: key) {
            guard width > 0, !pins.isEmpty else { return }
            if let cached = MapShots.cached(key) {
                shot = cached
            } else if let taken = await MapShots.take(pins: pins, size: CGSize(width: width, height: height), dark: scheme == .dark, scale: scale, key: key) {
                withAnimation(.easeOut(duration: 0.2)) { shot = taken }
            }
        }
    }
}

private struct MapPinMark: View {
    let pin: MapPin
    let metersPerPoint: Double

    var body: some View {
        switch pin.kind {
        case .number(let number):
            PinNumber(number: number)
                .overlay(Circle().strokeBorder(Palette.background, lineWidth: 2))
                .shadow(color: .black.opacity(0.2), radius: 2, y: 1)
        case .start:
            Circle()
                .fill(Palette.background)
                .frame(width: 14, height: 14)
                .overlay(Circle().strokeBorder(Palette.ink, lineWidth: 3))
                .shadow(color: .black.opacity(0.2), radius: 2, y: 1)
        case .end:
            Image(systemName: "mappin.circle.fill")
                .font(.system(size: 24))
                .foregroundStyle(Palette.onInk, Palette.spot)
                .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
        case .here(let accuracy):
            // The blue every map uses for where you are, with the fix's accuracy around it.
            let halo = metersPerPoint > 0 ? min(60, max(18, accuracy / metersPerPoint)) : 18
            ZStack {
                Circle().fill(Color.blue.opacity(0.16)).frame(width: halo * 2, height: halo * 2)
                Circle().fill(.white).frame(width: 18, height: 18).shadow(color: .black.opacity(0.25), radius: 2, y: 1)
                Circle().fill(Color.blue).frame(width: 12, height: 12)
            }
        }
    }
}

@MainActor
private enum MapShots {
    final class Shot {
        let key: String
        let image: UIImage
        /// Where each pin falls on the image, in the order the pins were given.
        let points: [CGPoint]
        let metersPerPoint: Double

        init(key: String, image: UIImage, points: [CGPoint], metersPerPoint: Double) {
            self.key = key
            self.image = image
            self.points = points
            self.metersPerPoint = metersPerPoint
        }
    }

    private static let cache: NSCache<NSString, Shot> = {
        let cache = NSCache<NSString, Shot>()
        cache.countLimit = 40
        return cache
    }()

    static func key(pins: [MapPin], width: CGFloat, height: CGFloat, dark: Bool) -> String {
        let points = pins.map { String(format: "%.5f,%.5f", $0.latitude, $0.longitude) }.joined(separator: ";")
        return "\(points)|\(Int(width))x\(Int(height))|\(dark ? "d" : "l")"
    }

    static func cached(_ key: String) -> Shot? { cache.object(forKey: key as NSString) }

    static func take(pins: [MapPin], size: CGSize, dark: Bool, scale: CGFloat, key: String) async -> Shot? {
        let options = MKMapSnapshotter.Options()
        options.region = region(for: pins, size: size)
        options.size = size
        options.traitCollection = UITraitCollection { traits in
            traits.userInterfaceStyle = dark ? .dark : .light
            traits.displayScale = scale
        }
        options.pointOfInterestFilter = .excludingAll
        // Map tiles fail to load now and then (`failedtiles`): a few more tries before giving up.
        var snapshot: MKMapSnapshotter.Snapshot?
        for attempt in 0..<3 {
            if attempt > 0 {
                try? await Task.sleep(for: .seconds(attempt * 2))
                if Task.isCancelled { return nil }
            }
            let snapshotter = MKMapSnapshotter(options: options)
            snapshot = await withCheckedContinuation { done in
                snapshotter.start(with: .main) { snapshot, _ in done.resume(returning: snapshot) }
            }
            if snapshot != nil { break }
        }
        guard let snapshot else { return nil }
        let points = pins.map { snapshot.point(for: $0.coordinate) }
        // The picture may take in more than the region asked for: the scale is read off the picture.
        let center = options.region.center
        let step = 0.01
        let across = snapshot.point(for: CLLocationCoordinate2D(latitude: center.latitude, longitude: center.longitude + step)).x
            - snapshot.point(for: center).x
        let meters = step * 111_320 * cos(center.latitude * .pi / 180)
        let shot = Shot(key: key, image: snapshot.image, points: points, metersPerPoint: across > 0 ? meters / Double(across) : 0)
        cache.setObject(shot, forKey: key as NSString)
        return shot
    }

    /// All the pins with room around them; a lone pin a few streets across, or its fix's accuracy.
    private static func region(for pins: [MapPin], size: CGSize) -> MKCoordinateRegion {
        let lats = pins.map(\.latitude), lons = pins.map(\.longitude)
        let minLat = lats.min() ?? 0, maxLat = lats.max() ?? 0, minLon = lons.min() ?? 0, maxLon = lons.max() ?? 0
        let center = CLLocationCoordinate2D(latitude: (minLat + maxLat) / 2, longitude: (minLon + maxLon) / 2)
        var floor = 0.008
        if pins.count == 1, case .here(let accuracy) = pins[0].kind { floor = max(0.004, accuracy * 6 / 111_000) }
        // The card is wide and short: the height takes more room around the pins than the width.
        let latSpan = max(floor, (maxLat - minLat) * 2.2)
        let lonSpan = max(floor, (maxLon - minLon) * 1.5)
        return MKCoordinateRegion(center: center, span: MKCoordinateSpan(latitudeDelta: min(latSpan, 170), longitudeDelta: min(lonSpan, 340)))
    }
}
