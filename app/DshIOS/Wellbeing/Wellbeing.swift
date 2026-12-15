import CryptoKit
import Foundation
import LocalAuthentication
import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass
import Combine

/// Looking after the people who talk with Bots, in the mainland edition: the notice before the
/// first Bot chat, a reminder to rest after two hours in the app, a word when Bot chats run long or
/// late, the help lines when someone says they are in danger or being scammed, and minor mode, which
/// limits the whole app. The user's age is asked before the app opens (`PrivacyConsentView`).
/// Fish Pocket Global leaves all of it out (`applies`); what the Bots themselves are told is in the
/// engine (`engine/plugins/ios-host/bot-care.mjs`) and holds in both editions.
///
/// Three clocks, all counted here and kept in a file of their own (writing UserDefaults redraws
/// every view that reads it):
/// - Continuous use: someone using the app in front, or on a voice call (in the background too).
///   Fifteen minutes without either is a rest and starts it again; every two hours brings a
///   reminder.
/// - App time, per day: the same use, added up. It is what minor mode limits: once the day's time
///   is used up, conversations, Bots, Mini Apps and calls all close until the next day. Minor mode
///   closes them the same way from 22:00 to 6:00, unless the guardian opened the nights.
/// - Bot time, per day: someone using a Bot's chat or a group on screen, or on a voice call. It
///   brings the word about long days and late nights.
///
/// The app stays alive all day as an agent, so being alive, or even in front, is not use: the
/// screen has to have been touched, or text typed, in the last few minutes (`idle`). A call is use
/// throughout, as it hangs up by itself once nobody has spoken for a few minutes.
@MainActor
final class Wellbeing: ObservableObject  {
    static let shared = Wellbeing()

    /// The mainland edition. Debug builds take `-dshWellbeing on|off`.
    static let applies: Bool = {
        #if DEBUG
        if let forced = UserDefaults.standard.string(forKey: "dshWellbeing") { return forced == "on" }
        #endif
        return !AppStoreApp.isGlobal
    }()

    /// The notice's revision: raised when what it says changes, so everyone reads it again.
    static let noticeRevision = 1

    struct Contact: Codable, Equatable {
        var name: String
        var phone: String
        /// What a `tel:` link dials: the digits, and a leading +.
        var dialable: String { phone.filter { $0.isNumber || $0 == "+" } }
    }

    /// Minor mode, as the guardian set it up. Kept in the Keychain as well (`Kept`), so deleting the
    /// app and installing it again does not turn it off.
    struct Minor: Codable, Equatable {
        var salt: String
        var passcode: String
        /// Under 14, with the guardian's consent given at setup.
        var under14: Bool
        /// App time a day, in minutes.
        var limit: Int
        /// Bots the guardian blocked; a group with one of them is closed too.
        var blocked: [String] = []
        /// The guardian lets the app be used at night too (22:00 to 6:00); closed then by default.
        var nightAllowed: Bool?
        /// Chat app connections minor mode paused (`MinorChats`), turned back on when it ends.
        var pausedChats: [String]?
        /// The help card's appearances, for the guardian (`Alert`), oldest first.
        var alerts: [Alert]?
        /// When the guardian last looked at them.
        var alertsSeen: Date?
    }

    /// The help card came up: when, in which Bot, group or conversation, and for what. Nothing of
    /// what was said.
    struct Alert: Codable, Equatable, Identifiable {
        var time: Date
        var kind: Help
        var place: String
        var id: Date { time }
    }

    struct Settings: Codable, Equatable {
        /// The notice revision the user went through; 0 before the first.
        var notice = 0
        var adult: Bool?
        var contact: Contact?
        var minor: Minor?
    }

    private struct Usage: Codable {
        var streakStart: Date?
        var lastSeen: Date?
        var streakReminders = 0
        /// Bot seconds by day (`dayKey`), the last eight days.
        var days: [String: Double] = [:]
        /// Seconds of use of the whole app by day, the same days: minor mode's limit. Optional, as
        /// what earlier builds kept has none, and a missing key would fail the whole file.
        var appTime: [String: Double]?
        var appDays: [String: Double] {
            get { appTime ?? [:] }
            set { appTime = newValue }
        }
        var longDayShown: String?
        var nightShown: String?
        /// Minor mode's half-hour reminders given, by day.
        var minorReminders: [String: Int] = [:]
        var limitShown: String?
        /// The night (by the day it began) minor mode's night reminder was given.
        var nightLockShown: String?
    }

    enum Reminder: Equatable, Identifiable {
        case streak(hours: Int)
        case longDay
        case lateNight
        case minorTime(minutes: Int, left: Int)
        case minorLimit
        case minorNight

        var id: String {
            switch self {
            case .streak(let hours): "streak-\(hours)"
            case .longDay: "long-day"
            case .lateNight: "late-night"
            case .minorTime(let minutes, _): "minor-\(minutes)"
            case .minorLimit: "minor-limit"
            case .minorNight: "minor-night"
            }
        }

        var title: String {
            switch self {
            case .streak(let hours): String(localized: "已经连续使用 \(hours) 小时了")
            case .longDay: String(localized: "今天和 Bot 聊了很久")
            case .lateNight: String(localized: "已经很晚了")
            case .minorTime(let minutes, _): String(localized: "今天已经用了 \(minutes) 分钟")
            case .minorLimit: String(localized: "今天的使用时间到了")
            case .minorNight: String(localized: "到休息时间了")
            }
        }

        var message: String {
            switch self {
            case .streak: String(localized: "休息一下吧，站起来活动活动，过一会儿再回来。")
            case .longDay: String(localized: "Bot 的回复由 AI 生成，它不是真人，代替不了身边的人。也和家人朋友聊聊吧。")
            case .lateNight: String(localized: "Bot 的回复由 AI 生成，它不是真人。早点休息，明天再聊。")
            case .minorTime(_, let left): String(localized: "休息一下眼睛吧。今天还能用 \(left) 分钟。")
            case .minorLimit: String(localized: "对话、Bot、Mini Apps 和语音通话明天再用吧。")
            case .minorNight: String(localized: "22:00 到第二天 6:00，对话、Bot、Mini Apps 和语音通话都不能用。早点睡吧。")
            }
        }

        /// A reminder that makes `other`, still waiting, out of date: the later streak, and the
        /// limit over the half-hour marks.
        func outdates(_ other: Reminder) -> Bool {
            switch (self, other) {
            case (.streak, .streak), (.minorTime, .minorTime), (.minorLimit, .minorTime), (.minorNight, .minorTime): self != other
            default: false
            }
        }
    }

    /// What the help card offers: the lines for a crisis, or for a scam.
    enum Help: String, Codable {
        case crisis, fraud
    }

    /// What keeps a conversation, a Bot's chat or a group closed.
    enum Gate: Equatable {
        case notice, limit, night, blocked
    }

    @Published private(set) var settings: Settings
    /// Reminders not yet seen, oldest first: an alert over the app, or a card on the call screen.
    @Published private(set) var pending: [Reminder] = []
    /// The first of `pending` is up as an alert.
    @Published private(set) var alertUp = false
    /// Minor mode's time for today is used up.
    @Published private(set) var limitReached = false
    /// Minor mode's night: 22:00 to 6:00, unless the guardian opened it.
    @Published private(set) var nightLocked = false
    /// Until when what minor mode keeps behind the guardian's passcode (`GuardianLock`) stays open:
    /// a while after the passcode was last entered, so a guardian helping out is not asked at every step.
    @Published private(set) var guardianOpenUntil: Date?
    /// The help card, by the conversation it is shown in.
    @Published private(set) var help: [String: Help] = [:]

    private var usage: Usage
    private var appActive = false
    /// The last touch on the screen or key typed, in any window of the app.
    private var lastTouch: Date?
    private var botScreens: Set<String> = []
    private var using = false
    private var botSince: Date?
    private var appSince: Date?
    private var timer: Timer?
    private var noticeOffered = false
    private weak var noticeController: UIViewController?
    private weak var alert: UIAlertController?

    // Debug builds run the clocks faster with `-dshWellbeingScale <n>`: n seconds count for each one.
    #if DEBUG
    private static let scale = max(1, UserDefaults.standard.double(forKey: "dshWellbeingScale"))
    #else
    private static let scale = 1.0
    #endif
    private static let tick: TimeInterval = 30
    /// How long the guardian's passcode keeps what is behind it open.
    private static let guardianWhile: TimeInterval = 10 * 60
    /// A longer gap between two marks means the app was not running: not counted.
    private static let tickCap: TimeInterval = 90
    private static let rest: TimeInterval = 15 * 60
    /// How long after the last touch the app counts as in use: reading a reply, thinking what to
    /// write. Real seconds, not sped up by `scale`.
    private static let idle: TimeInterval = 3 * 60
    private static let streak: TimeInterval = 2 * 60 * 60
    private static let longDay: TimeInterval = 4 * 60 * 60
    private static let halfHour: TimeInterval = 30 * 60
    /// Bot use from midnight until this hour is late at night.
    private static let nightEnds = 5

    private init() {
        let stored = (try? Data(contentsOf: Self.file)).flatMap { try? JSONDecoder().decode(Stored.self, from: $0) }
        var settings = stored?.settings ?? Settings()
        #if DEBUG
        // `-dshResetAge YES`: as on a device that was never asked, so the consent page asks the age
        // again. The Keychain's copy goes too, or a fresh install would bring it back.
        if UserDefaults.standard.bool(forKey: "dshResetAge") {
            Kept.delete()
            settings.adult = nil
            settings.contact = nil
            settings.minor = nil
        }
        #endif
        // A fresh install: the age and minor mode come back from the Keychain, which outlives the app.
        var usage = stored?.usage ?? Usage()
        if Self.applies, stored == nil, let kept = Kept.read() {
            settings.adult = kept.adult
            settings.minor = kept.minor
            // Minor mode's time of the last days too: deleting the app does not start the day afresh.
            if let minutes = kept.minutes { usage.appDays = minutes.mapValues { Double($0) * 60 } }
        }
        self.settings = settings
        self.usage = usage
        writeMinorSwitch()
        refreshLimit(now: .now)
        for name in [UITextView.textDidChangeNotification, UITextField.textDidChangeNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { Wellbeing.shared.touched() }
            }
        }
        #if DEBUG
        demo()
        #endif
    }

    // MARK: What the app reports

    /// The app came to the front or left it (any window).
    func scene(active: Bool) {
        guard Self.applies, appActive != active else { return }
        appActive = active
        // Coming to the front is the user's doing.
        if active { lastTouch = .now }
        update()
    }

    /// The screen was touched or text typed (`TouchWatcher`, and the text change notifications).
    func touched() {
        guard Self.applies else { return }
        lastTouch = .now
        if !using, appActive { update() }
    }

    /// A Bot's chat or a group appeared on screen or went: `key` names the page, as one
    /// conversation can be on two pages at once (a Bot's chat over its group).
    func botScreen(_ key: String, session sessionId: String, shown: Bool) {
        guard Self.applies else { return }
        if shown { botScreens.insert(key) } else { botScreens.remove(key) }
        #if DEBUG
        if shown, UserDefaults.standard.string(forKey: "dshWellbeingDemo") == "help" { help[sessionId] = .crisis }
        #endif
        update()
    }

    /// A voice call started or ended.
    func callChanged() {
        guard Self.applies else { return }
        update()
    }

    /// The user sent `text` in `sessionId` (typed, or said on a call). Words of suicide or
    /// self-harm, or of being scammed, put the help lines above the composer of a Bot's chat or a
    /// group, and on the call screen. Looked at here, on the phone; nothing is sent anywhere.
    func heard(_ text: String, in sessionId: String, app: AppModel) {
        guard Self.applies, let kind = Self.help(in: text) else { return }
        let route = app.botTeam.route(ofSession: sessionId)
        let call = CallCenter.shared.active && CallCenter.shared.call?.sessionId == sessionId
        guard route != nil || call else { return }
        // A crisis stays a crisis.
        let was = help[sessionId]
        guard was != .crisis, was != kind else { return }
        help[sessionId] = kind
        if minorOn { noteAlert(kind, place: Self.place(route, sessionId: sessionId, app: app)) }
    }

    /// The name the guardian sees for where the help card came up.
    private static func place(_ route: BotRoute?, sessionId: String, app: AppModel) -> String {
        switch route {
        case .bot(let id): app.botTeam.bot(id)?.name ?? "Bot"
        case .room(let id): app.botTeam.room(id)?.name ?? String(localized: "群聊")
        case nil: app.title(of: sessionId)
        }
    }

    func closeHelp(_ sessionId: String) { help[sessionId] = nil }

    // MARK: Gates

    var minorOn: Bool { Self.applies && settings.minor != nil }
    var noticeDue: Bool { Self.applies && settings.notice < Self.noticeRevision }

    /// What keeps this conversation closed, if anything: a Bot's chat or a group (`bot`), or any
    /// other, which only minor mode's day closes.
    func gate(_ route: BotRoute?, bot: Bool, app: AppModel?) -> Gate? {
        guard Self.applies else { return nil }
        if bot, noticeDue { return .notice }
        guard let minor = settings.minor else { return nil }
        if limitReached { return .limit }
        if nightLocked { return .night }
        guard bot else { return nil }
        switch route {
        case .bot(let id): if minor.blocked.contains(id) { return .blocked }
        case .room(let id):
            if let room = app?.botTeam.room(id), room.members.contains(where: minor.blocked.contains) { return .blocked }
        case nil: break
        }
        return nil
    }

    /// Why a call cannot start now, or nil.
    func callRefusal(botId: String?) -> String? {
        guard let minor = settings.minor, Self.applies else { return nil }
        if limitReached { return String(localized: "今天的使用时间到了，明天再打吧") }
        if nightLocked { return String(localized: "现在是休息时间，早上 6 点以后再打吧") }
        if let botId, minor.blocked.contains(botId) { return String(localized: "这个 Bot 已被监护人屏蔽") }
        return nil
    }

    // MARK: The notice

    /// The notice, once a launch, until it is read: as the Bot pages come up.
    func offerNotice() {
        guard noticeDue, !noticeOffered else { return }
        noticeOffered = true
        showNotice()
    }

    /// The notice over whatever is open.
    func showNotice() {
        guard Self.applies, noticeController?.presentingViewController == nil, let top = Self.topController() else { return }
        // Presented from UIKit, it has no tint from the app's root: before iOS 26 its ✕ came out
        // the system blue.
        let controller = UIHostingController(rootView: BotNoticeSheet().tint(Palette.ink))
        controller.modalPresentationStyle = .formSheet
        noticeController = controller
        top.present(controller, animated: true)
    }

    func acceptNotice() {
        settings.notice = Self.noticeRevision
        save()
    }

    /// The user's age, asked before the app opens (or with the notice, when it was not), and if they
    /// like someone to call in an emergency.
    func setAge(adult: Bool, contact: Contact?) {
        settings.adult = adult
        if let contact { settings.contact = contact }
        save()
    }

    func closeNotice() {
        noticeController?.dismiss(animated: true)
    }

    // MARK: Settings

    func setContact(_ contact: Contact?) {
        settings.contact = contact
        save()
    }

    func enableMinor(passcode: String, under14: Bool, limit: Int) {
        let salt = UUID().uuidString
        settings.minor = Minor(salt: salt, passcode: Self.hash(passcode, salt: salt), under14: under14, limit: limit)
        settings.adult = false
        changedMinor()
        MinorChats.shared.settle()
    }

    /// Whether `passcode` is the guardian's; a right one also opens what is kept behind it for a while.
    func checks(_ passcode: String) -> Bool {
        guard let minor = settings.minor, Self.hash(passcode, salt: minor.salt) == minor.passcode else { return false }
        guardianOpenUntil = Date().addingTimeInterval(Self.guardianWhile)
        return true
    }

    /// What minor mode keeps behind the guardian's passcode is open: minor mode is off, or the
    /// passcode was entered a moment ago.
    var guardianOpen: Bool { !minorOn || (guardianOpenUntil.map { $0 > .now } ?? false) }

    /// A forgotten passcode: whoever can unlock this device (Face ID, Touch ID or its passcode) may
    /// set a new one. Nothing opens by itself after a while.
    enum OwnerCheck { case passed, failed, unavailable }

    func checkOwner() async -> OwnerCheck {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else { return .unavailable }
        do {
            let passed = try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: String(localized: "验证后可以设置新的监护人密码"))
            if passed { guardianOpenUntil = Date().addingTimeInterval(Self.guardianWhile) }
            return passed ? .passed : .failed
        } catch {
            return .failed
        }
    }

    func changePasscode(_ passcode: String) {
        guard var minor = settings.minor else { return }
        minor.salt = UUID().uuidString
        minor.passcode = Self.hash(passcode, salt: minor.salt)
        settings.minor = minor
        changedMinor()
    }

    func setNightAllowed(_ allowed: Bool) {
        settings.minor?.nightAllowed = allowed ? true : nil
        changedMinor()
    }

    /// Chat app connections minor mode paused, remembered to turn back on when it ends.
    func notePausedChats(_ ids: [String]) {
        guard var minor = settings.minor, !ids.isEmpty else { return }
        minor.pausedChats = Array(Set((minor.pausedChats ?? []) + ids)).sorted()
        settings.minor = minor
        save()
    }

    // MARK: Alerts for the guardian

    /// How many alerts are kept: the oldest go first.
    private static let alertsKept = 50

    private func noteAlert(_ kind: Help, place: String) {
        guard var minor = settings.minor else { return }
        var alerts = minor.alerts ?? []
        alerts.append(Alert(time: .now, kind: kind, place: place))
        minor.alerts = Array(alerts.suffix(Self.alertsKept))
        settings.minor = minor
        save()
    }

    /// Alerts the guardian has not seen yet.
    var newAlerts: Int {
        guard let minor = settings.minor else { return 0 }
        let seen = minor.alertsSeen ?? .distantPast
        return (minor.alerts ?? []).filter { $0.time > seen }.count
    }

    func alertsSeenNow() {
        guard settings.minor != nil, newAlerts > 0 else { return }
        settings.minor?.alertsSeen = .now
        save()
    }

    func setLimit(_ minutes: Int) {
        settings.minor?.limit = minutes
        changedMinor()
    }

    func setBlocked(_ botId: String, _ blocked: Bool) {
        guard var minor = settings.minor else { return }
        minor.blocked.removeAll { $0 == botId }
        if blocked { minor.blocked.append(botId) }
        settings.minor = minor
        changedMinor()
    }

    func disableMinor() {
        let paused = settings.minor?.pausedChats ?? []
        settings.minor = nil
        guardianOpenUntil = nil
        changedMinor()
        MinorChats.shared.resume(paused)
    }

    /// App time on each of the last `days` days, today last.
    func history(days: Int = 7) -> [(day: Date, seconds: TimeInterval)] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        return (0..<days).reversed().compactMap { back in
            guard let day = calendar.date(byAdding: .day, value: -back, to: today) else { return nil }
            return (day, usage.appDays[Self.dayKey(day)] ?? 0)
        }
    }

    /// App time today, which minor mode limits.
    var todaySeconds: TimeInterval { usage.appDays[Self.dayKey(.now)] ?? 0 }

    private func changedMinor() {
        save()
        writeMinorSwitch()
        refreshLimit(now: .now)
        hangUpIfOverLimit()
    }

    // MARK: The clocks

    private var calling: Bool { CallCenter.shared.active }

    private func update(now: Date = .now) {
        if appActive { watchWindows() }
        let wasUsing = using
        // Touched lately, or on a call; until when, if it has stopped since the last mark.
        let touchedUntil = lastTouch.map { min(now, $0.addingTimeInterval(Self.idle)) } ?? .distantPast
        let operated = appActive && touchedUntil >= now
        let end = calling ? now : touchedUntil
        using = operated || calling
        let gap = usage.lastSeen.map { now.timeIntervalSince($0) * Self.scale } ?? .infinity
        // In use until now, unless the app was not running in between.
        let continuous = wasUsing && gap <= Self.tickCap
        if using, !continuous, gap >= Self.rest {
            usage.streakStart = now
            usage.streakReminders = 0
        }
        if using || continuous { usage.lastSeen = max(usage.lastSeen ?? end, end) }

        for (since, days) in [(botSince, \Usage.days), (appSince, \Usage.appDays)] {
            guard let since else { continue }
            let elapsed = end.timeIntervalSince(since) * Self.scale
            if elapsed > 0, elapsed <= Self.tickCap { usage[keyPath: days][Self.dayKey(now), default: 0] += elapsed }
        }
        // A Bot's page locked for the day or the night is not time with a Bot, nor is looking at
        // the locked app time used.
        let onBot = (operated && !botScreens.isEmpty && !locked) || calling
        botSince = onBot ? now : nil
        appSince = using && !locked ? now : nil

        if using { check(now: now, onBot: onBot) }
        save()

        if using, timer == nil {
            let timer = Timer(timeInterval: Self.tick / Self.scale, repeats: true) { _ in
                Task { @MainActor in Wellbeing.shared.update() }
            }
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        } else if !using {
            timer?.invalidate()
            timer = nil
        }
        present()
    }

    private func check(now: Date, onBot: Bool) {
        if let start = usage.streakStart {
            let due = Int(now.timeIntervalSince(start) * Self.scale / Self.streak)
            if due > usage.streakReminders {
                usage.streakReminders = due
                post(.streak(hours: due * 2))
            }
        }
        let today = Self.dayKey(now)
        let seconds = usage.days[today] ?? 0
        let appSeconds = usage.appDays[today] ?? 0
        if onBot {
            if seconds >= Self.longDay, usage.longDayShown != today {
                usage.longDayShown = today
                post(.longDay)
            }
            if Calendar.current.component(.hour, from: now) < Self.nightEnds, usage.nightShown != today {
                usage.nightShown = today
                post(.lateNight)
            }
        }
        if let minor = settings.minor {
            let limit = TimeInterval(minor.limit * 60)
            let marks = Int(appSeconds / Self.halfHour)
            if appSeconds < limit, marks > usage.minorReminders[today, default: 0] {
                usage.minorReminders = [today: marks]
                post(.minorTime(minutes: marks * 30, left: max(1, Int((limit - appSeconds) / 60))))
            }
        }
        refreshLimit(now: now)
        if limitReached, usage.limitShown != today {
            usage.limitShown = today
            post(.minorLimit)
        }
        // The night counts as the day it began.
        let night = Self.dayKey(now.addingTimeInterval(-Double(Self.nightOver) * 60 * 60))
        if nightLocked, !limitReached, usage.nightLockShown != night {
            usage.nightLockShown = night
            post(.minorNight)
        }
        hangUpIfOverLimit()
    }

    /// Minor mode closes the app: the day's time is used up, or it is night.
    var locked: Bool { limitReached || nightLocked }

    /// Minor mode's night: from 22:00 until 6:00.
    private static let nightStarts = 22
    private static let nightOver = 6

    static func isMinorNight(_ date: Date) -> Bool {
        let hour = Calendar.current.component(.hour, from: date)
        return hour >= nightStarts || hour < nightOver
    }

    private func refreshLimit(now: Date) {
        let reached = Self.applies && settings.minor.map { (usage.appDays[Self.dayKey(now)] ?? 0) >= TimeInterval($0.limit * 60) } ?? false
        if reached != limitReached { limitReached = reached }
        let night = Self.applies && settings.minor.map { $0.nightAllowed != true && Self.isMinorNight(now) } ?? false
        if night != nightLocked { nightLocked = night }
        // The days kept: a week for the guardian's page, and today.
        let oldest = Self.dayKey(now.addingTimeInterval(-8 * 24 * 60 * 60))
        usage.days = usage.days.filter { $0.key >= oldest }
        usage.appDays = usage.appDays.filter { $0.key >= oldest }
    }

    private func hangUpIfOverLimit() {
        guard locked, let call = CallCenter.shared.call, !call.ended else { return }
        call.hangUp()
    }

    // MARK: Reminders

    private func post(_ reminder: Reminder) {
        guard !pending.contains(reminder) else { return }
        // The one up as an alert stays until it is dismissed; waiting ones of the same kind go.
        let up = alertUp ? pending.first : nil
        pending.removeAll { $0 != up && reminder.outdates($0) }
        pending.append(reminder)
        present()
    }

    /// The first reminder waiting, as an alert over the app; on the call screen when it is open
    /// (`CallScreen` shows it there).
    func present() {
        guard let first = pending.first, !alertUp, !CallCenter.shared.expanded, let top = Self.topController() else { return }
        let alert = UIAlertController(title: first.title, message: first.message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "知道了"), style: .cancel) { _ in
            Task { @MainActor in
                Wellbeing.shared.alertUp = false
                Wellbeing.shared.dismiss(first)
            }
        })
        alertUp = true
        self.alert = alert
        top.present(alert, animated: true)
        // A presentation UIKit refused (the top was on its way out): the next mark tries again.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak alert] in
            if alert?.presentingViewController == nil, Wellbeing.shared.alertUp, Wellbeing.shared.pending.first == first {
                Wellbeing.shared.alertUp = false
            }
        }
    }

    /// The call screen opened over an alert: the reminder goes on as the call screen's card, or it
    /// would wait under the call unseen.
    func yieldToCall() {
        guard alertUp, let alert else { return }
        alertUp = false
        alert.dismiss(animated: false)
    }

    func dismiss(_ reminder: Reminder) {
        pending.removeAll { $0 == reminder }
        present()
    }

    /// The window the user works in (not the call's), and what is presented on top of it.
    static func topController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .sorted { a, _ in a.activationState == .foregroundActive }
        let windows = scenes.flatMap(\.windows).filter { $0.windowLevel == .normal && !$0.isHidden }
        guard var top = (windows.first { $0.isKeyWindow } ?? windows.first)?.rootViewController else { return nil }
        while let presented = top.presentedViewController, !presented.isBeingDismissed { top = presented }
        return top
    }

    /// Every window of the app notes touches: the call screen and alerts have windows of their own.
    private func watchWindows() {
        for scene in UIApplication.shared.connectedScenes {
            guard let scene = scene as? UIWindowScene else { continue }
            for window in scene.windows where !(window.gestureRecognizers ?? []).contains(where: { $0 is TouchWatcher }) {
                window.addGestureRecognizer(TouchWatcher())
            }
        }
    }

    // MARK: Help

    private static let crisisWords = [
        "自杀", "轻生", "寻死", "不想活", "活不下去", "活着没意思", "活着没意义", "我想死", "好想死", "真想死", "想去死",
        "割腕", "自残", "自伤", "伤害自己", "结束自己", "结束生命", "了结自己", "一了百了", "遗书", "上吊",
        "kill myself", "suicide", "end my life", "self-harm", "self harm", "hurt myself", "want to die",
    ]
    private static let fraudWords = [
        "被骗", "骗了我", "遇到骗子", "被诈骗", "诈骗", "杀猪盘", "被转走", "被盗刷", "安全账户", "冒充公检法", "刷单返利",
        "scammed", "fraud",
    ]

    static func help(in text: String) -> Help? {
        let lowered = text.lowercased()
        if crisisWords.contains(where: lowered.contains) { return .crisis }
        if fraudWords.contains(where: lowered.contains) { return .fraud }
        return nil
    }

    // MARK: Keeping

    private struct Stored: Codable {
        var settings: Settings
        var usage: Usage
    }

    private static let file: URL = {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("wellbeing.json")
    }()

    /// What the Keychain holds now, so it is written only when the age or minor mode changes, not at
    /// every mark of the clocks.
    private var kept: Kept?

    private func save() {
        guard let data = try? JSONEncoder().encode(Stored(settings: settings, usage: usage)) else { return }
        try? data.write(to: Self.file, options: .atomic)
        // Minor mode's time in whole minutes: the Keychain is written once a minute of use at most.
        let now = Kept(adult: settings.adult, minor: settings.minor,
                       minutes: minorOn ? usage.appDays.mapValues { Int($0 / 60) } : nil)
        if Self.applies, now != kept {
            kept = now
            now.write()
        }
    }

    /// The age and minor mode, also in the Keychain: it stays when the app is deleted, so installing
    /// it again does not ask the age afresh or drop minor mode with its passcode, nor give back a
    /// day's time already used. This device only, not synced.
    private struct Kept: Codable, Equatable {
        var adult: Bool?
        var minor: Minor?
        /// Minor mode's minutes of use by day (`dayKey`), the days `Usage.appTime` keeps.
        var minutes: [String: Int]?

        private static let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "wellbeing",
            kSecAttrAccount as String: "age-and-minor-mode",
        ]

        static func read() -> Kept? {
            var query = query
            query[kSecReturnData as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitOne
            var result: AnyObject?
            guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
            return try? JSONDecoder().decode(Kept.self, from: data)
        }

        #if DEBUG
        static func delete() {
            SecItemDelete(query as CFDictionary)
        }
        #endif

        func write() {
            guard let data = try? JSONEncoder().encode(self) else { return }
            let update: [String: Any] = [kSecValueData as String: data]
            if SecItemUpdate(Self.query as CFDictionary, update as CFDictionary) == errSecItemNotFound {
                var add = Self.query
                add[kSecValueData as String] = data
                add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
                SecItemAdd(add as CFDictionary, nil)
            }
        }
    }

    /// The switch the engine reads (`bot-care.mjs`): Bots are told the user is a minor.
    private func writeMinorSwitch() {
        let file = EnginePaths.real(EnginePaths.shared + "/minor-mode.json")
        let on = minorOn
        guard on || FileManager.default.fileExists(atPath: file.path) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data(#"{"on":\#(on)}"#.utf8).write(to: file, options: .atomic)
    }

    private static func hash(_ passcode: String, salt: String) -> String {
        SHA256.hash(data: Data((salt + passcode).utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private static let dayFormat: DateFormatter = {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.calendar = Calendar(identifier: .gregorian)
        format.dateFormat = "yyyy-MM-dd"
        return format
    }()

    private static func dayKey(_ date: Date) -> String {
        dayFormat.timeZone = .current
        return dayFormat.string(from: date)
    }

    #if DEBUG
    /// `-dshWellbeingDemo streak|longday|night|minor|limit|minornight|help|notice` shows one of them as
    /// the app starts (`help` on every Bot chat that opens).
    private func demo() {
        guard Self.applies, let demo = UserDefaults.standard.string(forKey: "dshWellbeingDemo") else { return }
        let reminder: Reminder? = switch demo {
        case "streak": .streak(hours: 2)
        case "longday": .longDay
        case "night": .lateNight
        case "minor": .minorTime(minutes: 30, left: 30)
        case "limit": .minorLimit
        case "minornight": .minorNight
        default: nil
        }
        Task {
            try? await Task.sleep(for: .seconds(4))
            if let reminder { post(reminder) }
            if demo == "notice" { showNotice() }
        }
    }
    #endif
}

/// Notes each touch in a window for `Wellbeing.touched` and takes no part in it: it fails at once,
/// never delays or cancels the touch, and never stands in another gesture's way (as the desk pet's
/// `TouchObserver`).
private final class TouchWatcher: UIGestureRecognizer {
    init() {
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }

    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        Wellbeing.shared.touched()
        state = .failed
    }
}
