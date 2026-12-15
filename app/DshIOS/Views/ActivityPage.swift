import SwiftUI
import Combine

/// 活动: what the agents have under way on this phone, what comes soonest first.
///
/// The top card says whether leaving the app keeps it running, and why: it reads the same lists as
/// `BackgroundKeeper`. Running sessions are only counted there (the conversation list and the Bot
/// tab show them) and connected chat apps are chips on it. Next is what the Bots wait on the user
/// for (ds-bot's inbox: an approval, a question, a model to pick), which needs no running app and
/// so does not count to the card, and the music an agent or a Mini App put on in the Music app
/// (`NowPlaying`), which plays on without it. Below come the alarms the agent set (the
/// Clock app does not show them), the switched-on automations, the open browsers and, last, the
/// background jobs, which come and go. Each list shows its next three and a row to all of them, and
/// the browsers scroll sideways, so the page stays about one screen however much there is. No
/// explanations around them: the card is a title, the empty page one line; the 后台保活 switches
/// are in 设置 only (`KeepAliveSection`).
struct ActivityPage: View {
    /// Opens a conversation, a Bot's chat or a group where the shell shows them.
    let open: (RunningWork.Place) -> Void

    @EnvironmentObject private var app: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 静音音频 and 仅在有未完成任务或计划时, for the top card (`KeepAliveSection` in 设置 sets them).
    @AppStorage(BackgroundKeeper.enabledKey) private var keepAlive = true
    @AppStorage(BackgroundKeeper.onDemandKey) private var onDemand = BackgroundKeeper.onDemandDefault
    @State private var stopping: JobRow?
    @State private var output: JobRow?
    @StateObject private var catalog = ScheduleCatalog()
    @OptionalObservedObject private var shownBrowser: BrowserModel? = nil
    @StateObject private var alarms = AppAlarms()
    @State private var removingAlarm: AppAlarm?
    @StateObject private var jobs = ShownJobs()
    @State private var showingChatApps = false
    @StateObject private var nowPlaying = NowPlaying.shared
    @State private var playingOpen = false
    @StateObject private var background = MiniAppBackground.shared

    /// How many of a kind the page lists before the row to all of them.
    fileprivate static let first = 3

    var body: some View {
        let sessions = app.runningWork.count
        let chatApps = app.chatAppLinks
        let alarmList = alarms.alarms.sorted(by: AppAlarm.soonerFirst())
        let schedules = app.armedSchedules
        let browsers = app.openBrowsers
        let jobList = jobs.items(app.liveJobs)
        let inbox = app.botTeam.inbox
        let backgroundApps = background.apps
        let holds = sessions > 0 || jobList.contains { !$0.over } || !schedules.isEmpty || !chatApps.isEmpty || background.keepsAppAlive
        let listed = !backgroundApps.isEmpty || !inbox.isEmpty || nowPlaying.shown || !alarmList.isEmpty || !schedules.isEmpty || !browsers.isEmpty || !jobList.isEmpty
        List {
            Section {
                status(sessions: sessions, chatApps: chatApps, backgroundApps: background.active.count, holds: holds)
            }

            // Always here, whatever else there is: the apps are what the agent made to keep.
            Section {
                ActivityMiniApps()
                NavigationLink { MiniAppsPage() } label: { more(Text("全部 Mini Apps")) }
            } header: {
                Text(MiniAppsPage.tabTitle)
            } footer: {
                ActivityMiniApps.ExamplesNote()
            }

            if !backgroundApps.isEmpty {
                Section {
                    ForEach(backgroundApps.prefix(Self.first), id: \.app.id) { item in BackgroundAppLine(app: item.app, entry: item.entry) }
                    if backgroundApps.count > Self.first {
                        NavigationLink { ActivityBackgroundApps() } label: { more(Text("全部 \(backgroundApps.count) 个")) }
                    }
                } header: {
                    Text("后台运行的 Mini App")
                } footer: {
                    Text("关掉页面后仍在运行，要 App 在运行。左滑停止。")
                }
            }

            if !inbox.isEmpty {
                Section {
                    ForEach(inbox.prefix(Self.first), id: \.["id"]) { item in InboxLine(item: item, open: open) }
                    if inbox.count > Self.first {
                        NavigationLink { ActivityInbox(open: open) } label: { more(Text("全部 \(inbox.count) 项")) }
                    }
                } header: {
                    Text("等你处理")
                } footer: {
                    Text("Bot 和群聊停下来等你的事，点一下去处理。")
                }
            }

            if nowPlaying.shown {
                Section {
                    NowPlayingRow { playingOpen = true }
                        .swipeActions {
                            Button("不显示") { nowPlaying.close() }.tint(Palette.swipe)
                        }
                } header: {
                    Text("正在播放")
                } footer: {
                    Text("Agent 或 Mini App 让「音乐」App 放的歌，不需要 App 在运行。")
                }
            }

            if !alarmList.isEmpty {
                Section {
                    ForEach(alarmList.prefix(Self.first)) { alarm in
                        AlarmLine(alarm: alarm, large: false).alarmActions(alarm, removing: $removingAlarm, alarms: alarms)
                    }
                    if alarmList.count > Self.first {
                        NavigationLink { ActivityAlarms(alarms: alarms) } label: { more(Text("全部 \(alarmList.count) 个闹钟")) }
                    }
                } header: {
                    Text("闹钟")
                } footer: {
                    Text("到点由系统响铃，不需要 App 在运行。这些闹钟在系统「时钟」App 里看不到。")
                }
            }

            if !schedules.isEmpty {
                Section {
                    ForEach(schedules.prefix(Self.first), id: \.["id"]) { record in
                        NavigationLink {
                            ScheduleDetailView(catalog: catalog, taskId: record["id"].string ?? "", openSession: { open(.session($0)) }, delete: delete)
                        } label: {
                            scheduleRow(record)
                        }
                    }
                    NavigationLink { SchedulesView(filter: .active, openSession: { open(.session($0)) }) } label: {
                        more(schedules.count > Self.first ? Text("全部 \(schedules.count) 个自动化") : Text("全部自动化"))
                    }
                } header: {
                    Text("自动化")
                } footer: {
                    Text("到点时要 App 在运行才会执行。")
                }
            }

            if !browsers.isEmpty {
                Section {
                    browserStrip(browsers)
                } header: {
                    HStack {
                        Text("打开的浏览器")
                        Spacer()
                        Text("\(browsers.count) 个")
                    }
                } footer: {
                    Text("离开 App 后网页会暂停，回来时接着用，不需要 App 一直运行。")
                }
            }

            if !jobList.isEmpty {
                Section {
                    ForEach(jobList.prefix(Self.first)) { item in
                        JobLine(item: item, output: $output, stopping: $stopping, open: open)
                    }
                    if jobList.count > Self.first {
                        NavigationLink { ActivityJobs(jobs: jobs, open: open) } label: { more(Text("全部 \(jobList.count) 个后台任务")) }
                    }
                } header: {
                    Text("后台任务")
                } footer: {
                    Text("运行不到 5 秒的命令不列出。")
                }
            }

            if !listed {
                Section {
                    Text("等你处理的事、正在播放的音乐、闹钟、自动化、打开的浏览器和后台任务，都会列在这里。")
                        .font(.footnote)
                        .foregroundStyle(Palette.faint)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 24)
                        .padding(.top, 12)
                        .listRowBackground(Color.clear)
                }
            }
        }
        .tabEdgesSoftened()
        .navigationTitle(Self.title)
        .navigationBarTitleDisplayMode(.inline)
        .inkTint()
        .dshNavigationDestination(item: $output) { job in ActivityJobOutput(sessionId: job.owner ?? "", job: job) }
        .navigationDestination(isPresented: $showingChatApps) { BotIMPage() }
        .sheet(isPresented: $playingOpen) { NowPlayingSheet() }
        .dshOnChange(of: app.liveJobs) { old, new in jobs.follow(from: old, to: new) }
        .onAppear { jobs.wake(app.liveJobs) }
        .stopJobDialog($stopping) { job in Task { await stop(job, app: app) } }
        // A sheet, as a link from the chat opens it: a look at the page, put away with the chevron.
        .sheet(isPresented: Binding(get: { shownBrowser != nil }, set: { if !$0 { shownBrowser = nil } })) {
            if let shownBrowser {
                FullScreenBrowser(model: shownBrowser) { self.shownBrowser = nil }
                    .presentationDragIndicator(.visible)
            }
        }
        // The detail pages read and edit through the catalog; the rows come from the app's own copy.
        .task(id: app.revision("schedule/changed")) { await catalog.load(app.client) }
        .task { await alarms.follow() }
    }

    /// The tab's name and the page's title.
    static var title: String {
        String(localized: "tab.todo", defaultValue: "活动", comment: "Tab and page title: what the agents have under way on this phone (alarms, automations, open browsers, background jobs)")
    }

    // MARK: Status

    /// Whether leaving the app now keeps it running, and what for: drawn with 探索's pen, a moon while
    /// the system may put the app to sleep, a sun turning slowly while it is kept going. Under it, on
    /// chips, how many conversations are at work and the chat apps that need the app to hear them.
    /// As `BackgroundKeeper` decides: kept going while 静音音频 is on and there is work, or always
    /// with 仅在有未完成任务或计划时 off.
    private func status(sessions: Int, chatApps: [ChatAppLink], backgroundApps: Int, holds: Bool) -> some View {
        let (glyph, title): (ExploreGlyph.Kind, String) =
            if keepAlive && (holds || !onDemand) {
                (.awake, String(localized: "离开 App 后会保持运行"))
            } else if !holds {
                (.asleep, String(localized: "没有需要后台运行的事"))
            } else {
                (.paused, String(localized: "静音音频已关闭"))
            }
        let chips = sessions > 0 || !chatApps.isEmpty || backgroundApps > 0
        // The title alone sits level with the glyph; with chips under it, it starts at the glyph's top.
        return HStack(alignment: chips ? .top : .center, spacing: 16) {
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: glyph != .awake || reduceMotion)) { context in
                ExploreGlyph(kind: glyph, size: 46)
                    .rotationEffect(.degrees(glyph == .awake && !reduceMotion
                        ? context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 36) * 10 : 0))
            }
            .frame(width: 46, height: 46)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline).foregroundStyle(Palette.ink)
                if chips {
                    ChipFlow(spacing: 6) {
                        if sessions > 0 {
                            chip { Text("\(sessions) 个会话进行中") }
                        }
                        if backgroundApps > 0 {
                            chip { Text("\(backgroundApps) 个 Mini App 在后台运行") }
                        }
                        ForEach(chatApps) { link in
                            Button { showingChatApps = true } label: {
                                chip { Text(verbatim: [link.app, link.bot].compactMap { $0 }.joined(separator: " → ")) }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Text(verbatim: [link.app, link.bot.map { String(localized: "交给\($0)") }]
                                .compactMap { $0 }.joined(separator: ", ")))
                        }
                    }
                    .padding(.top, 6)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 8)
    }

    /// Something at work, on a chip: a green dot and what it is.
    private func chip(@ViewBuilder _ label: () -> some View) -> some View {
        HStack(spacing: 6) {
            StatusDot(state: .running).accessibilityHidden(true)
            label().lineLimit(1)
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(Palette.ink)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Palette.bubble, in: Capsule())
    }

    // MARK: Rows

    /// A switched-on automation in one line: what it is called, how often and for which
    /// conversation or Bot, and when it runs next.
    private func scheduleRow(_ record: JSON) -> some View {
        let once = ["after", "at"].contains(record["kind"].string ?? "")
        let owner = record["target"]["sessionId"].string.map { app.title(of: app.place(of: $0)) }
        let next = ScheduleFormat.date(record["scheduledAt"].string)
        return HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Palette.bubble)
                .frame(width: 30, height: 30)
                .overlay {
                    Image(systemName: once ? "clock" : "repeat")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(Palette.secondary)
                }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(record["title"].string ?? String(localized: "任务"))
                    .font(.subheadline).foregroundStyle(Palette.ink).lineLimit(1)
                Text(verbatim: [ScheduleFormat.frequency(record), owner].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(Palette.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            if let next {
                Text(verbatim: Self.soon(next))
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(Palette.secondary)
                    .lineLimit(1)
                    .layoutPriority(1)
            }
        }
        .padding(.vertical, 2)
    }

    /// The browsers side by side, each a picture of its page: a tap shows the page, the chip under it
    /// goes to its conversation or Bot.
    private func browserStrip(_ browsers: [BrowserModel]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 12) {
                ForEach(browsers, id: \.owner) { browser in browserCard(browser) }
            }
            .padding(.vertical, 4)
        }
        .padding(.horizontal, 20)
        .dshScrollClipDisabled()
        .listRowInsets(EdgeInsets())
        .listRowBackground(Color.clear)
    }

    private func browserCard(_ browser: BrowserModel) -> some View {
        let place = app.place(ofBrowser: browser.owner)
        let front = browser.selected.flatMap { $0.started ? $0 : nil } ?? browser.tabs.first(where: \.started)
        let site = FullScreenBrowser.site(front?.url.flatMap(URL.init(string:)))
        let pages = browser.tabs.filter(\.started).count
        let detail = [site, pages > 1 ? String(localized: "\(pages) 个标签页") : nil].compactMap { $0 }.joined(separator: " · ")
        return VStack(alignment: .leading, spacing: 8) {
            Button { shownBrowser = browser } label: {
                VStack(alignment: .leading, spacing: 3) {
                    pagePicture(browser)
                        .padding(.bottom, 5)
                    Text(front?.title.flatMap { $0.isEmpty ? nil : $0 } ?? site ?? String(localized: "浏览器"))
                        .font(.footnote.weight(.medium)).foregroundStyle(Palette.ink).lineLimit(1)
                    if !detail.isEmpty {
                        Text(verbatim: detail).font(.caption2).foregroundStyle(Palette.secondary).lineLimit(1)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(browser.agentBusy ? Text("智能体正在用") : Text(verbatim: ""))
            PlaceChip(place: place, title: app.title(of: place), open: open)
        }
        .frame(width: 116, alignment: .leading)
        .onAppear { browser.watchThumbnail(true) }
        .onDisappear { browser.watchThumbnail(false) }
    }

    /// The page in front as the chat last pictured it, or 探索's drawing of a browser until there is
    /// a picture; a green dot while the agent works in it.
    private func pagePicture(_ browser: BrowserModel) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return Group {
            if let image = browser.selected?.thumbnail {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 116, height: 138, alignment: .top)
            } else {
                Palette.bubble.overlay { ExploreGlyph(kind: .web) }
            }
        }
        .frame(width: 116, height: 138)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Palette.stroke, lineWidth: 0.5))
        .overlay(alignment: .topTrailing) {
            if browser.agentBusy {
                StatusDot(state: .running, size: 9)
                    .padding(3)
                    .background(Palette.grouped, in: Circle())
                    .padding(7)
            }
        }
        .accessibilityHidden(true)
    }

    private func more(_ label: Text) -> some View {
        label.font(.subheadline).foregroundStyle(Palette.secondary)
    }

    /// When an automation runs next: 今天 / 明天 and the time, the weekday within the week, the date
    /// after that.
    fileprivate static func soon(_ date: Date, now: Date = .now) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) || calendar.isDateInTomorrow(date) { return relativeDay.string(from: date) }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
        return days > 0 && days < 7
            ? date.formatted(.dateTime.weekday(.abbreviated).hour().minute())
            : date.formatted(.dateTime.month(.abbreviated).day().hour().minute())
    }

    private static let relativeDay: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        formatter.doesRelativeDateFormatting = true
        return formatter
    }()

    // MARK: Actions

    /// As the automation page deletes: hard delete, the outcome in the shell toast.
    private func delete(_ record: JSON) async -> Bool {
        do {
            _ = try await app.client.call("schedule/edit", ["request": ["id": record["id"], "action": "delete"]])
            Haptics.success()
            app.showToast(String(localized: "任务已删除"))
            await catalog.load(app.client)
            return true
        } catch {
            Haptics.error()
            app.showToast(String(localized: "无法删除任务"))
            return false
        }
    }
}

// MARK: - Background jobs

/// The background jobs the page lists. Only one that has run 5 seconds: a quick command comes and
/// goes before it could be read, and would make the list jump. Newest first. One that ends while
/// listed stays a moment, marked ended, then fades out, so a row does not vanish under the finger.
@MainActor
final class ShownJobs: ObservableObject  {
    struct Item: Identifiable, Hashable {
        let job: JobRow
        /// It has ended since it was listed.
        let over: Bool
        var id: String { job.id }
    }

    /// How long a job runs before it is listed.
    static let settle: TimeInterval = 5

    @Published private var ended: [JobRow] = []
    /// Bumped when a job comes of age, so the lists read again.
    @Published private var tick = 0
    private var waking: Task<Void, Never>?

    func items(_ live: [JobRow], now: Date = .now) -> [Item] {
        _ = tick
        let shown = live.filter { now.timeIntervalSince($0.startedAt) >= Self.settle }.map { Item(job: $0, over: false) }
        let gone = ended.filter { job in !live.contains { $0.id == job.id } }.map { Item(job: $0, over: true) }
        return (shown + gone).sorted { $0.job.startedAt > $1.job.startedAt }
    }

    /// After every change to the live jobs: a listed one that is gone stays as ended for a moment.
    /// Both lists call it; the second call finds nothing new.
    func follow(from old: [JobRow], to live: [JobRow], now: Date = .now) {
        for job in old where now.timeIntervalSince(job.startedAt) >= Self.settle
            && !live.contains(where: { $0.id == job.id }) && !ended.contains(where: { $0.id == job.id }) {
            ended.append(job)
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(2.2))
                withAnimation(.easeOut(duration: 0.3)) { self?.ended.removeAll { $0.id == job.id } }
            }
        }
        wake(live, now: now)
    }

    /// Reads the lists again when the youngest job that is not listed yet turns 5 seconds old.
    func wake(_ live: [JobRow], now: Date = .now) {
        waking?.cancel()
        guard let next = live.map({ $0.startedAt.addingTimeInterval(Self.settle) }).filter({ $0 > now }).min() else { return }
        waking = Task { [weak self] in
            try? await Task.sleep(for: .seconds(next.timeIntervalSince(now) + 0.05))
            guard !Task.isCancelled, let self else { return }
            withAnimation { self.tick += 1 }
            self.wake(live)
        }
    }
}

/// A background job: its command, how long it has run, and its output a tap away; under it, the
/// conversation or Bot it was started in, so what it is for is not forgotten. A subagent's job
/// names the conversation the subagent works for, not the brief it was handed.
private struct JobLine: View {
    @ObservedObject var item: ShownJobs.Item
    @Binding var output: JobRow?
    @Binding var stopping: JobRow?
    let open: (RunningWork.Place) -> Void
    @EnvironmentObject private var app: AppModel

    var body: some View {
        let job = item.job
        let note = item.over ? nil : job.detail
        VStack(alignment: .leading, spacing: 8) {
            Button { if job.owner != nil { output = job } } label: {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Group {
                        if item.over { Circle().fill(Palette.faint).frame(width: 7, height: 7) }
                        else if job.status == "stopping" { StatusDot(state: .waiting) }
                        else { StatusDot(state: .running) }
                    }
                    .frame(width: 14)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(job.label)
                            .font(.footnote.monospaced())
                            .foregroundStyle(Palette.ink)
                            .lineLimit(2)
                        if let note {
                            Text(note).font(.caption).foregroundStyle(Palette.secondary).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 8)
                    Group {
                        if item.over {
                            Text("已结束")
                        } else {
                            TimelineView(.periodic(from: .now, by: 1)) { context in
                                Text(job.duration(now: context.date))
                            }
                        }
                    }
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(Palette.secondary)
                    .lineLimit(1)
                    .layoutPriority(1)
                    if job.owner != nil {
                        Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if let owner = job.owner {
                let place = app.place(of: owner)
                PlaceChip(place: place, title: app.title(of: app.rootSession(of: owner)), open: open)
                    .padding(.leading, 24)
            }
        }
        .padding(.vertical, 4)
        .opacity(item.over ? 0.45 : 1)
        .swipeActions {
            if !item.over, job.status == "running", job.owner != nil {
                Button { stopping = job } label: { Label("停止", systemImage: "stop.fill") }
                    .tint(Palette.swipeDestructive)
            }
        }
        .contextMenu {
            Button { copyToPasteboard(job.label) } label: { Label("复制", systemImage: "doc.on.doc") }
            if !item.over, job.status == "running", job.owner != nil {
                Button(role: .destructive) { stopping = job } label: { Label("停止", systemImage: "stop.fill") }
            }
        }
    }
}

/// The Mini Apps as a row of their icons: the person's own, the newest first; only while they
/// have none of their own, the examples, which the section's footer then says they are. A tap
/// opens one. Last, a tile to have the agent make another.
private struct ActivityMiniApps: View {
    @StateObject private var store = MiniAppStore.shared

    /// What the row shows: the person's own, or while there are none, the examples.
    @MainActor
    private static func shown(_ store: MiniAppStore) -> (apps: [MiniApp], examples: Bool) {
        let examples = MiniAppExamples.ids
        let mine = store.mine
        guard mine.isEmpty else { return (mine, false) }
        let samples = MiniAppExamples.Kind.allCases.flatMap { kind in
            store.apps.filter { examples.contains($0.id) && MiniAppExamples.kind(of: $0.id) == kind }
        }
        return (samples, !samples.isEmpty)
    }

    /// Under the row while it shows the examples.
    struct ExamplesNote: View {
        @StateObject private var store = MiniAppStore.shared

        var body: some View {
            if ActivityMiniApps.shown(store).examples {
                Text("这些是示例，可能随版本更新或下架。点「新建」，让 Agent 做一个你自己的。")
            }
        }
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 14) {
                ForEach(Self.shown(store).apps) { app in
                    Button {
                        Haptics.tap()
                        MiniAppPresenter.open(app.id)
                    } label: {
                        tile { MiniAppIcon(app, size: 56) } name: { Text(app.name) }
                    }
                    .buttonStyle(.plain)
                }
                Button {
                    Haptics.tap()
                    LinkInbox.shared.request = LinkRequest(link: .new(draft: String(localized: "帮我做一个 Mini App：")))
                } label: {
                    tile {
                        RoundedRectangle(cornerRadius: 56 * 0.225, style: .continuous)
                            .strokeBorder(Palette.stroke, style: StrokeStyle(lineWidth: 1.2, dash: [4, 3]))
                            .overlay { Image(systemName: "plus").font(.title3.weight(.medium)).foregroundStyle(Palette.secondary) }
                            .frame(width: 56, height: 56)
                    } name: {
                        Text("新建")
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("做一个新的 Mini App")
            }
            .padding(.vertical, 12)
        }
        .padding(.horizontal, 20)
        .dshScrollClipDisabled()
        .listRowInsets(EdgeInsets())
        .onAppear { store.loadIfNeeded() }
    }

    private func tile(@ViewBuilder _ icon: () -> some View, @ViewBuilder name: () -> Text) -> some View {
        VStack(spacing: 6) {
            icon()
            name().font(.caption2).foregroundStyle(Palette.ink).lineLimit(1)
        }
        .frame(width: 64)
        .contentShape(Rectangle())
    }
}

/// A Mini App whose background script runs (MiniAppBackground.swift): since when, or its last
/// error. A tap opens the app; a swipe stops the script.
private struct BackgroundAppLine: View {
    let app: MiniApp
    @ObservedObject var entry: MiniAppBackground.Entry
    @StateObject private var background = MiniAppBackground.shared

    var body: some View {
        Button {
            Haptics.tap()
            MiniAppPresenter.open(app.id)
        } label: {
            HStack(spacing: 12) {
                MiniAppIcon(app, size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: app.name).foregroundStyle(Palette.ink).lineLimit(1)
                    if let error = background.errors[app.id] {
                        Text(background.active.contains(app.id) ? "上次出错：\(error)" : "没能运行：\(error)")
                            .font(.footnote)
                            .foregroundStyle(Palette.spot)
                            .lineLimit(2)
                    } else {
                        Text("\(entry.since, format: .relative(presentation: .named))开始运行")
                            .font(.footnote)
                            .foregroundStyle(Palette.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .swipeActions {
            Button("停止") { background.stop(app.id) }.tint(Palette.swipe)
        }
        .contextMenu {
            Button("停止", systemImage: "stop.circle") { background.stop(app.id) }
        }
    }
}

/// Every Mini App running in the background, past the 活动 tab's first three.
private struct ActivityBackgroundApps: View {
    @StateObject private var background = MiniAppBackground.shared

    var body: some View {
        List {
            Section {
                ForEach(background.apps, id: \.app.id) { item in BackgroundAppLine(app: item.app, entry: item.entry) }
            }
        }
        .navigationTitle("后台运行的 Mini App")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Every background job the page would list, newest first; a search field once there are many.
private struct ActivityJobs: View {
    @ObservedObject var jobs: ShownJobs
    let open: (RunningWork.Place) -> Void
    @EnvironmentObject private var app: AppModel
    @State private var output: JobRow?
    @State private var stopping: JobRow?
    @State private var query = ""

    var body: some View {
        let all = jobs.items(app.liveJobs)
        let needle = query.trimmed.lowercased()
        let shown = needle.isEmpty ? all : all.filter { item in
            item.job.label.lowercased().contains(needle)
                || item.job.owner.map { app.title(of: app.rootSession(of: $0)).lowercased().contains(needle) } == true
        }
        List {
            Section {
                ForEach(shown) { item in JobLine(item: item, output: $output, stopping: $stopping, open: open) }
            } footer: {
                Text("最新的在最上面。运行不到 5 秒的命令不列出。")
            }
        }
        .modifier(SearchWhenLong(long: all.count > 6, text: $query))
        .navigationTitle(Text("后台任务"))
        .navigationBarTitleDisplayMode(.inline)
        .dshNavigationDestination(item: $output) { job in ActivityJobOutput(sessionId: job.owner ?? "", job: job) }
        .dshOnChange(of: app.liveJobs) { old, new in jobs.follow(from: old, to: new) }
        .onAppear { jobs.wake(app.liveJobs) }
        .stopJobDialog($stopping) { job in Task { await stop(job, app: app) } }
    }
}

@MainActor
private func stop(_ job: JobRow, app: AppModel) async {
    guard let owner = job.owner else { return }
    do {
        try await app.client.call("job/kill", ["request": ["sessionId": .string(owner), "jobId": .string(job.id)]])
        Haptics.firm()
    } catch {
        Haptics.error()
        app.showToast(String(localized: "停止失败"), tone: .warning)
    }
}

/// A job's live output from the 活动 tab: the page the conversation's job list pushes, with
/// that session's roster followed for as long as it is open.
private struct ActivityJobOutput: View {
    let sessionId: String
    let job: JobRow
    @EnvironmentObject private var app: AppModel
    @StateObject private var jobs = JobsModel()

    var body: some View {
        JobOutputView(sessionId: sessionId, jobs: jobs, job: job)
            .task { await jobs.follow(sessionId: sessionId, app: app) }
    }
}

// MARK: - Alarms

extension AppAlarm {
    /// When it rings next: a fixed moment, or the next of its days (today or tomorrow for one that
    /// rings once) at its time.
    func nextRing(after now: Date = .now, calendar: Calendar = .current) -> Date {
        if let date { return date }
        guard let hour, let minute else { return .distantFuture }
        let time = DateComponents(hour: hour, minute: minute)
        guard !weekdays.isEmpty else {
            return calendar.nextDate(after: now, matching: time, matchingPolicy: .nextTime) ?? .distantFuture
        }
        let number: [Locale.Weekday: Int] = [.sunday: 1, .monday: 2, .tuesday: 3, .wednesday: 4, .thursday: 5, .friday: 6, .saturday: 7]
        return weekdays.compactMap { day in
            var parts = time
            parts.weekday = number[day]
            return calendar.nextDate(after: now, matching: parts, matchingPolicy: .nextTime)
        }.min() ?? .distantFuture
    }

    /// The one ringing first, then the one that rings soonest.
    static func soonerFirst(now: Date = .now) -> (AppAlarm, AppAlarm) -> Bool {
        { a, b in
            if a.ringing != b.ringing { return a.ringing }
            return a.nextRing(after: now) < b.nextRing(after: now)
        }
    }
}

/// A system alarm, as the Clock app shows one: the time large, what for and on which days beside it
/// (under it on the full list, larger still). One set for a day shows that day where the others show
/// their days of the week.
private struct AlarmLine: View {
    let alarm: AppAlarm
    let large: Bool

    var body: some View {
        let title = alarm.title ?? String(localized: "闹钟")
        let time = Text(verbatim: Self.time(of: alarm))
            .font(.system(size: large ? 40 : 30, weight: .light).monospacedDigit())
            .foregroundStyle(alarm.ringing ? Palette.waiting : Palette.ink)
            .lineLimit(1)
        HStack(spacing: 12) {
            if large {
                VStack(alignment: .leading, spacing: 0) {
                    time
                    Text(verbatim: [title, Self.days(of: alarm)].joined(separator: " · "))
                        .font(.footnote).foregroundStyle(Palette.secondary).lineLimit(2)
                }
            } else {
                time.frame(minWidth: 88, alignment: .leading)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: title).font(.subheadline).foregroundStyle(Palette.ink).lineLimit(1)
                    Text(verbatim: Self.days(of: alarm)).font(.caption).foregroundStyle(Palette.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            if alarm.ringing {
                Text("正在响").font(.footnote.weight(.semibold)).foregroundStyle(Palette.waiting)
            }
        }
        .padding(.vertical, large ? 2 : 0)
        .accessibilityElement(children: .combine)
    }

    /// The time of day it rings.
    static func time(of alarm: AppAlarm) -> String {
        if let hour = alarm.hour, let minute = alarm.minute,
           let date = Calendar.current.date(from: DateComponents(hour: hour, minute: minute)) {
            return date.formatted(date: .omitted, time: .shortened)
        }
        return alarm.date?.formatted(date: .omitted, time: .shortened) ?? ""
    }

    /// The day and time of one set for a day, otherwise the time: what the user is asked about
    /// before it goes.
    static func when(of alarm: AppAlarm) -> String {
        alarm.date?.formatted(date: .abbreviated, time: .shortened) ?? time(of: alarm)
    }

    /// The day it rings on, for one set for a day (the year too when it is not this one), or the
    /// days of the week.
    static func days(of alarm: AppAlarm) -> String {
        guard let date = alarm.date else { return repeats(of: alarm) }
        let day = Date.FormatStyle.dateTime.month(.abbreviated).day().weekday(.abbreviated)
        let thisYear = Calendar.current.isDate(date, equalTo: .now, toGranularity: .year)
        return date.formatted(thisYear ? day : day.year())
    }

    /// The days of the week it rings on.
    static func repeats(of alarm: AppAlarm) -> String {
        let days = Set(alarm.weekdays)
        switch days {
        case []: return String(localized: "只响一次")
        case [.monday, .tuesday, .wednesday, .thursday, .friday, .saturday, .sunday]: return String(localized: "每天")
        case [.monday, .tuesday, .wednesday, .thursday, .friday]: return String(localized: "工作日")
        case [.saturday, .sunday]: return String(localized: "周末")
        default:
            let symbols = Calendar.current.shortWeekdaySymbols
            let index: [Locale.Weekday: Int] = [.sunday: 0, .monday: 1, .tuesday: 2, .wednesday: 3, .thursday: 4, .friday: 5, .saturday: 6]
            return alarm.weekdays.compactMap { index[$0].map { symbols[$0] } }.formatted(.list(type: .and))
        }
    }
}

private extension View {
    /// Swiping deletes an alarm, as the Clock app cannot (it does not show them).
    func alarmActions(_ alarm: AppAlarm, removing: Binding<AppAlarm?>, alarms: AppAlarms) -> some View {
        swipeActions {
            Button { removing.wrappedValue = alarm } label: { Label("删除", systemImage: "trash") }
                .tint(Palette.swipeDestructive)
        }
        .contextMenu {
            Button(role: .destructive) { removing.wrappedValue = alarm } label: { Label("删除", systemImage: "trash") }
        }
        .modifier(AlarmRemoval(alarm: alarm, removing: removing, alarms: alarms))
    }
}

/// Asks before an alarm goes, then cancels it with the system. On the alarm's own row: from iOS 26
/// the question is a popover pointing at what it came from, and on the page it pointed at the top.
private struct AlarmRemoval: ViewModifier {
    let alarm: AppAlarm
    @Binding var removing: AppAlarm?
    @ObservedObject var alarms: AppAlarms
    @EnvironmentObject private var app: AppModel

    func body(content: Content) -> some View {
        content.confirmationDialog("删除这个闹钟？", isPresented: Binding(get: { removing?.id == alarm.id }, set: { if !$0 { removing = nil } }),
                                   titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                if alarms.cancel(alarm) {
                    Haptics.firm()
                } else {
                    Haptics.error()
                    app.showToast(String(localized: "无法删除闹钟"), tone: .warning)
                }
            }
        } message: {
            Text(verbatim: "\(AlarmLine.when(of: alarm)) \(alarm.title ?? String(localized: "闹钟"))")
        }
    }
}

/// Every alarm the app set, the next to ring first; a search field once there are many.
private struct ActivityAlarms: View {
    @ObservedObject var alarms: AppAlarms
    @State private var removing: AppAlarm?
    @State private var query = ""

    var body: some View {
        let all = alarms.alarms.sorted(by: AppAlarm.soonerFirst())
        let needle = query.trimmed.lowercased()
        let shown = needle.isEmpty ? all : all.filter { ($0.title ?? String(localized: "闹钟")).lowercased().contains(needle) }
        List {
            Section {
                ForEach(shown) { alarm in
                    AlarmLine(alarm: alarm, large: true).alarmActions(alarm, removing: $removing, alarms: alarms)
                }
            } footer: {
                Text("到点由系统响铃，不需要 App 在运行。这些闹钟在系统「时钟」App 里看不到。")
            }
        }
        .modifier(SearchWhenLong(long: all.count > 6, text: $query))
        .navigationTitle(Text("闹钟"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Everything the Bots wait on the user for, the longest waiting first in each group as ds-bot
/// orders them.
private struct ActivityInbox: View {
    let open: (RunningWork.Place) -> Void
    @EnvironmentObject private var app: AppModel

    var body: some View {
        List {
            Section {
                ForEach(app.botTeam.inbox, id: \.["id"]) { item in InboxLine(item: item, open: open) }
            } footer: {
                Text("Bot 和群聊停下来等你的事，点一下去处理。")
            }
        }
        .navigationTitle(Text("等你处理"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// One thing a Bot or group waits on the user for (an item of ds-bot's inbox): who, what kind of
/// thing in a few words, and its text. A tap opens the group it is in, or the Bot's chat, where
/// the card to answer it is.
private struct InboxLine: View {
    let item: JSON
    let open: (RunningWork.Place) -> Void
    @EnvironmentObject private var app: AppModel

    var body: some View {
        let team = app.botTeam
        let room = item["roomId"].string.flatMap(team.room)
        let bot = item["botId"].string.flatMap(team.bot)
        Button {
            Haptics.tap()
            if let room { open(.room(room.id)) } else if let bot { open(.bot(bot.id)) }
        } label: {
            HStack(spacing: 12) {
                Group {
                    if let room { RoomAvatar(room: room, size: 30) } else { BotAvatar(bot: bot, size: 30) }
                }
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: "\(room?.name ?? bot?.name ?? "") · \(Self.phrase(item))")
                        .font(.subheadline).foregroundStyle(Palette.ink).lineLimit(1)
                    if let text = Self.detail(item) {
                        Text(verbatim: text).font(.caption).foregroundStyle(Palette.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Palette.faint)
            }
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// What it waits for, in a few words.
    static func phrase(_ item: JSON) -> String {
        switch item["kind"].string {
        case "approval": String(localized: "等你批准")
        case "question": String(localized: "问了你一个问题")
        case "view": String(localized: "给你看一样东西")
        case "secret": item["need"].string == "fill" ? String(localized: "要你填一个密钥") : String(localized: "要用一个密钥")
        case "connector": String(localized: "要连接一个服务")
        case "mail": String(localized: "要发一封邮件")
        case "handoff": String(localized: "浏览器里有一步要你来")
        case "goal": String(localized: "群目标在等你")
        case "blocked": String(localized: "上一轮没能完成")
        case "model": String(localized: "等你选模型")
        case "paused": String(localized: "交接的工作停下了")
        case "room-paused": String(localized: "群聊先停下了")
        case "learning": item["proposal"].string == "agents" ? String(localized: "想补一条规则") : String(localized: "想记下一个技能")
        default: String(localized: "有事等你处理")
        }
    }

    /// Its text where that says something to a person: not an error code.
    static func detail(_ item: JSON) -> String? {
        guard item["kind"].string != "blocked" else { return nil }
        let text = (item["note"].string ?? item["text"].string)?.trimmed ?? ""
        return text.isEmpty ? nil : text.replacingOccurrences(of: "\n", with: " ")
    }
}

// MARK: - Pieces

/// The way from a row to the conversation, Bot or group it belongs to: its name on a chip.
private struct PlaceChip: View {
    let place: RunningWork.Place
    let title: String
    let open: (RunningWork.Place) -> Void

    var body: some View {
        Button { open(place) } label: {
            HStack(spacing: 5) {
                Group {
                    switch place {
                    case .session: Image("fp.message")
                    case .bot: Image("fp.bot")
                    case .room: Image(systemName: "person.2")
                    }
                }
                .foregroundStyle(Palette.secondary)
                Text(title).lineLimit(1).foregroundStyle(Palette.ink)
            }
            .font(.caption)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(Palette.bubble, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("前往\(title)"))
    }
}

/// Chips in rows, as many to a row as fit.
private struct ChipFlow: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(subviews, width: proposal.width ?? .infinity)
        let width = rows.map { row in row.map(\.width).reduce(0, +) + spacing * CGFloat(max(row.count - 1, 0)) }.max() ?? 0
        let height = rows.map { $0.map(\.height).max() ?? 0 }.reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: min(width, proposal.width ?? width), height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        var index = 0
        for row in arrange(subviews, width: bounds.width) {
            var x = bounds.minX
            let height = row.map(\.height).max() ?? 0
            for size in row {
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: min(size.width, bounds.width), height: size.height))
                x += size.width + spacing
                index += 1
            }
            y += height + spacing
        }
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [[CGSize]] {
        var rows: [[CGSize]] = [[]]
        var used: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if !rows[rows.count - 1].isEmpty && used + spacing + size.width > width {
                rows.append([])
                used = 0
            }
            used += (rows[rows.count - 1].isEmpty ? 0 : spacing) + size.width
            rows[rows.count - 1].append(size)
        }
        return rows.filter { !$0.isEmpty }
    }
}

/// A search field on a list once it is long enough to need one.
private struct SearchWhenLong: ViewModifier {
    let long: Bool
    @Binding var text: String

    func body(content: Content) -> some View {
        if long { content.searchable(text: $text, prompt: Text("搜索")) } else { content }
    }
}

