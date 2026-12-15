import StoreKit
import SwiftUI

/// The root: the tab bar on every device and system, Bot, 会话, 活动 and 探索. From iOS 18 the system's
/// adaptable one, at the bottom on a phone, at the top or as a sidebar where there is room (iPad,
/// iPhone Duo open); before, the same tabs on the tab bar of that time, always at the bottom
/// (`bottomTabLayout`), the iPad's too. The 会话 and Bot tabs push a page over their list where it is
/// narrow and keep it beside the list where it is wide. On an iPhone the drawer slides in over it all.
struct MainView: View {
    /// The phone's tabs. `pinned`: the Mini App pinned to the tab bar, when there is one (`MiniAppPin`).
    enum HomeTab: Hashable {
        case sessions, bot, todo, explore, pinned

        /// The page's name in usage statistics (`Telemetry.view`).
        var telemetryName: String {
            switch self {
            case .sessions: "sessions"
            case .bot: "bots"
            case .todo: "activity"
            case .explore: "explore"
            case .pinned: "miniapp"
            }
        }
    }

    enum Sheet: String, Identifiable { case modelSettings, plugins, schedules, signIn, cordis, share, watch, capabilities, connectors, phoneControl, remote, fishPocket, deepSeekAccount, imageGen, callDial, dataExport, wellbeing; var id: String { rawValue } }

    @EnvironmentObject private var app: AppModel
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @Environment(\.requestReview) private var requestReview
    @Environment(\.openWindow) private var openWindow
    @Environment(\.supportsMultipleWindows) private var supportsMultipleWindows
    @AppStorage("dsh.currentWorkspace") private var workspaceId = ""
    @State private var selection: String?
    @State private var sheet: Sheet?
    @State private var webOpen = false
    /// The Bot tab is in front (`tab`), as the pages that follow it read it.
    @State private var botOpen = false
    @State private var botPath: [BotRoute] = []
    @State private var windowWidth: CGFloat = 0
    /// When the window last changed width: a list shown just after is the system's (`listMoved`).
    @State private var windowResized = Date.distantPast
    /// Where this window's page in front has its composer, for the notices above it.
    @StateObject private var docks = BottomDocks()
    @State private var searchRequest = 0
    @State private var drawerOpen = false
    /// Opens the drawer from a tab's first page: one for the window, so the pages it is handed to
    /// do not change with each redraw of this view.
    @State private var tabDrawer = TabDrawer()
    @State private var tab = HomeTab.sessions
    @StateObject private var pin = MiniAppPin.shared
    /// 活动's tab shows level bars while music Fish Pocket put on plays (`activitySymbol`).
    @StateObject private var nowPlaying = NowPlaying.shared
    /// The 会话 tab's stack: the conversation on screen (`selection`) on top of the list.
    @State private var sessionsPath: [DrawerView.Route]
    /// What the page pushed there shows. Left as it is when the page goes, as it slides off.
    @State private var pushedSession: String?
    /// The window narrowed (`settle`) with a page pushed on the 会话 or the Bot tab's stack, and that
    /// page has not been on screen since (`NarrowedStacks`).
    @State private var narrowed = NarrowedStacks()
    /// The blank conversation the 会话 tab's split view opened by itself, nothing being selected
    /// (`sessionsSplit`). Narrowed while it is still that, the list it stood in for comes back.
    @State private var splitOpened: String?
    /// The 探索 tab's stack: the plugin store is pushed on it when something asks for it.
    @State private var explorePath: [ExploreTabView.Route] = []
    /// The drawer's 设置, for the 探索 tab to push (`openSettings`).
    @State private var exploreSettings = false
    /// The 会话 tab's own split view, where it is wide: the list can make way for the workbench.
    @State private var sessionsColumns = NavigationSplitViewVisibility.all
    /// The Bot tab's, as the 会话 tab's: the Bot list beside the chat.
    @State private var botColumns = NavigationSplitViewVisibility.all
    /// Each list as the workbench beside the conversation borrows its room (`LentList`): the 会话
    /// tab's list, the Bot tab's.
    @State private var sessionsList = LentList()
    @State private var botList = LentList()
    /// What each of those split views has for the workbench (`WorkbenchRoom`).
    @State private var rooms = SplitRooms()
    /// `rooms` as the app left the screen, kept while it is drawn at other widths out of sight:
    /// followed, the list went and came back there, and the workbench turned into a sheet.
    @State private var roomsOnLeaving: SplitRooms?
    /// A plain reference filled by the drawer's rows.
    @State private var rowFrames = DrawerRowFrames()
    /// The 会话 tab's list's rows: not the drawer's, which a swipe over the open drawer asks about.
    @State private var listRowFrames = DrawerRowFrames()
    /// The tab bar's badges, as `HomeBadgeCounter` counts them.
    @State private var badges = HomeBadges()
    /// Moves on whenever the person goes somewhere (another conversation, back to the list, another
    /// tab, the Bot pages) or asks for another new conversation (`beginNavigation`): a new
    /// conversation still being made then leaves them where they went, or gives way to the newer one.
    @State private var navigationMark = 0
    @State private var onboarding: Onboarding?
    /// 「Fish Pocket 账号」 was chosen in the sign-in sheet: its page follows once that sheet is gone.
    @State private var fishPocketAfterOnboarding = false
    /// The ask for a rating or a share (`SupportPrompt`'s `.support`).
    @State private var supportDialog = false
    /// 「新功能」 after an update (`WhatsNew`).
    @State private var whatsNew: WhatsNew.Release?
    /// The service's notice, up once (`FishPocketAccount.takeNotice`).
    @State private var appNotice: AppNotice?
    /// What the launch screen's repair did to get the engine up (NodeEngine.takeRecoveryReport).
    @State private var recovered: [RecoveryState.Action]?
    /// Session folders that keep every session from listing, as the engine last said (`RecoveryState.misplacedSessions`).
    @State private var misplacedSessions: [String] = []
    /// Those asked about in this launch: one the user let be is asked about again next launch, not now.
    @State private var misplacedAsked: Set<String> = []
    /// The ask before they are moved (MisplacedSessionsSheet).
    @State private var misplacedPrompt: MisplacedPrompt?
    /// What the user agreed to move, sent once the ask has gone.
    @State private var misplacedAgreed: [String]?
    /// The engine connection the recovery report was last looked for on: each engine that comes up
    /// has a new `AppModel`. Nil until the first, whose report the announcement queue takes.
    @State private var reportConnection: ObjectIdentifier?
    /// It was shown: no update toast on top of it this time.
    @State private var newsShown = false
    @State private var globalEdition = false
    /// 「在电脑上新建会话」, once whatever sheet asked for it has gone.
    @State private var remoteTarget: RemoteSessionTarget?
    /// The launch has gone back to the page the app was last on (`place`); from then on the page
    /// in front is kept for the next launch. A window opened on a session stays on it.
    @State private var placeRestored: Bool
    /// The launch's blank conversation (`launched`) is not made yet: the engine restarting as it was
    /// asked for (the first launch of an update installs its plugins and restarts twice) cut the
    /// request, and it is asked for again once the engine is back. Nil until the list is read: an
    /// unread list is empty whether or not there are conversations.
    @State private var launchConversationOwed: Bool?

    /// A `fishpocket://` link this window received (`RootView`), until it is followed.
    @Binding private var link: LinkRequest?

    /// `session`: the one this window opened on, when it opened on one.
    init(session: String? = nil, link: Binding<LinkRequest?> = .constant(nil)) {
        _selection = State(initialValue: session)
        _sessionsPath = State(initialValue: session == nil ? [] : [.conversation])
        _pushedSession = State(initialValue: session)
        _placeRestored = State(initialValue: session != nil)
        _link = link
    }

    private static let placeKey = "dsh.lastPlace"

    /// The page in front, as it is kept for the next launch: a conversation, the Bot list, a
    /// Bot's chat or a group.
    private var place: String? {
        // On the tab bar only 会话 and Bot are kept: from the other tabs the next launch goes back
        // to whichever of the two was last in front.
        if tab != .sessions, tab != .bot { return nil }
        // On the tab bar the list with nothing pushed is a place too: the next launch stays there.
        guard botOpen else { return selection.map { "session:\($0)" } ?? "sessions" }
        switch botPath.last {
        case .bot(let id)?: return "bot:\(id)"
        case .room(let id)?: return "room:\(id)"
        case nil: return "bots"
        }
    }

    /// Back to the page the app was last on, when it is still there; a link or a notification
    /// that opened the app has already picked its own.
    private func restorePlace() {
        guard selection == nil else { return }
        // Nothing kept (a new install): the first tab, Bot.
        guard let kept = UserDefaults.standard.string(forKey: Self.placeKey) else {
            openBots([])
            return
        }
        let parts = kept.split(separator: ":", maxSplits: 1).map(String.init)
        // An empty value (`-dsh.lastPlace ""`) is no place.
        guard let kind = parts.first else { return }
        let id = parts.count > 1 ? parts[1] : ""
        switch kind {
        case "session":
            // A session on a computer is taken on trust while signed in: its page says so if it has gone.
            // A Bot's own session is its chat's, not a conversation to put back.
            if RemoteStore.sessionId(of: id) != nil ? app.remote.signedIn : app.workspace(of: id).map({ !isTeamWorkspace($0) }) == true && !app.isArchived(id) { selection = id }
        case "bot": openBots([.bot(id)])
        case "room": openBots([.room(id)])
        case "bots": openBots([])
        default: break
        }
    }

    private func openBots(_ path: [BotRoute]) {
        botOpen = true
        tab = .bot
        botPath = path
    }

    /// The credential sheets (`settings.onboarding`'s steps). Unlike the web they never open by
    /// themselves at launch: the interface comes first, and a message sent with nothing to answer
    /// it asks for them (`SessionModel`), as do the sign-in buttons.
    enum Onboarding: Identifiable {
        case signIn(ref: String, autoStart: Bool = false)
        case key(ref: String)
        var id: String {
            switch self {
            case .signIn: "sign-in"
            case .key: "key"
            }
        }
    }

    /// Where a new conversation goes: the current workspace, else the first-use one, never the Bot
    /// team's, which holds the Bots' sessions alone (a blank one there would be reused: a Bot's chat).
    private var workspace: Workspace? {
        let usable = app.workspaces.filter { !isTeamWorkspace($0) }
        return usable.first { $0.id == workspaceId } ?? usable.first { $0.title == "default-workspace" } ?? usable.first ?? app.workspaces.first
    }

    /// The Bot team's workspace: by the team's word once it answers, before that (the launch races the
    /// Bot plugin) by ds-bot's default folder. The engine lists it before the first-use workspace.
    private func isTeamWorkspace(_ workspace: Workspace) -> Bool {
        workspace.id == app.botTeam.teamWorkspaceId || workspace.path.hasSuffix("/.dsh/bot/workspace")
    }

    /// The workspace a session shown here belongs to becomes the current one; the Bot team's and
    /// the chat mode's (`ChatWorkspace`) never do: 新会话 opens where the user works.
    private func remember(workspaceOf id: String) {
        if let owner = app.workspace(of: id), !isTeamWorkspace(owner) { makeCurrent(owner) }
    }

    private func makeCurrent(_ workspace: Workspace) {
        if !ChatWorkspace.isIt(workspace) { workspaceId = workspace.id }
    }

    /// A button of the support dialog: the ask is answered for good.
    private func settleSupport(then action: () -> Void) {
        Haptics.tap()
        SupportPrompt.settle()
        supportDialog = false
        action()
    }

    /// The width the layout is made for: the size class, as it was last seen on screen. Leaving the
    /// screen, iOS draws the app at its other width for the app switcher's snapshot and then back
    /// (iPhone Duo open: folded, then open again). Following that would make the layout over twice
    /// out of sight, and whatever a page had presented (a file's preview) would be gone, or on a
    /// device be left standing empty.
    @State private var settledWidth: UserInterfaceSizeClass?
    /// iPhone Duo: the workbenches open as a fold makes the tab view again, open again after it.
    @State private var openWorkbenches = OpenWorkbenches()
    @State private var windowCommandsBox = WindowCommands.Box()
    @State private var openSessionBox = OpenSessionAction.Box()
    private var layoutWidth: UserInterfaceSizeClass? { settledWidth ?? sizeClass }

    /// Announcements are made once, so never under a sheet, nor over the recovery report: a sheet
    /// raised while that alert was up (session folders found misplaced on the launch that told of
    /// an earlier move) took the alert down and did not show itself.
    private var canAnnounce: Bool {
        scenePhase == .active && onboarding == nil && sheet == nil && whatsNew == nil && !globalEdition
            && !app.fishPocket.phonePrompt && appNotice == nil && misplacedPrompt == nil && recovered == nil
    }

    /// The report's title: moving sessions aside is done on an engine that was up.
    private var recoveredTitle: Text {
        recovered?.allSatisfy { $0.action == "quarantine-sessions" } == true ? Text("已移走出错的会话") : Text("引擎起来了")
    }

    /// Misplaced session folders not yet asked about in this launch.
    private var misplacedToAsk: [String] { misplacedSessions.filter { !misplacedAsked.contains($0) } }

    /// The tab bar, with the drawer over it on an iPhone: the system's adaptive one from iOS 18, the
    /// bottom one before (`bottomTabLayout`). Apart from `layout`, whose chain is as long as the
    /// compiler takes in one go.
    private var widthLayout: some View {
        Group {
            if #available(iOS 18.0, *) {
                drawerShell(on: tabDrawerOn) { tabLayout }
            } else {
                drawerShell(on: tabDrawerOn) { bottomTabLayout }
            }
        }
        // The drawer's button on each tab's first page, where the drawer is (`TabDrawerButton`).
        .environment(\.tabDrawer, tabDrawerOn ? tabDrawer : nil)
        .onAppear {
            tabDrawer.open = { setDrawer(true) }
            MiniAppPresenter.model = app
        }
        .dshOnChangeValue(of: tabDrawerOn) { on in if !on { drawerOpen = false } }
    }

    /// The width's own layout, with the way into the plugin store.
    private var layout: some View {
        widthLayout
        // Counted outside this body. Counted here, every change to the session list or to what the
        // Bots are doing would redraw this view, and with it the list and the conversation it builds.
        .background { HomeBadgeCounter(badges: $badges) }
        // The drawer and the Bot pages, which have no way to the store themselves.
        .dshOnChangeValue(of: app.pluginStoreRequest) { token in
            guard token != nil, scenePhase != .background else { return }
            app.pluginStoreRequest = nil
            openPlugins()
        }
        .dshOnChangeValue(of: app.webRequest) { token in
            guard token != nil, scenePhase != .background else { return }
            app.webRequest = nil
            webOpen = true
        }
        .dshOnChangeValue(of: app.botTeam.openRequest?.token) { token in
            guard token != nil, let request = app.botTeam.openRequest else { return }
            app.botTeam.openRequest = nil
            sheet = nil
            botOpen = true
            tab = .bot
            let pages = request.route.map { route in request.push && botPath.last != route ? botPath + [route] : [route] } ?? []
            // Asked for: the list, if that is what it is, stays.
            narrowed.bots = false
            // Before iOS 18 the stack in the Bot tab's split view's detail does not follow a path changed in
            // here, while the views are being updated: the page on screen stays as it is (a chat
            // shared to with the Bot list open never showed, and the next row tapped was pushed
            // over it). Changed a moment later, it does.
            if #available(iOS 18.0, *) { botPath = pages } else { Task { botPath = pages } }
            setDrawer(false)
        }
        .dshOnChangeValue(of: app.remoteRequest) { token in
            guard token != nil, scenePhase != .background else { return }
            app.remoteRequest = nil
            setDrawer(false)
            sheet = .remote
        }
        // Asked for from the sidebar, a conversation or a page inside a sheet: that sheet goes first.
        .dshOnChangeValue(of: app.remoteSessionRequest) { request in
            guard let request, scenePhase != .background else { return }
            app.remoteSessionRequest = nil
            setDrawer(false)
            let wait = sheet != nil
            sheet = nil
            Task {
                if wait { try? await Task.sleep(for: .milliseconds(450)) }
                remoteTarget = request
            }
        }
        .sheet(item: $remoteTarget) { RemoteNewSessionSheet(target: $0).sheetNotices() }
        // Signed out of remote control (or the server ended it): its conversation has nothing to show.
        .dshOnChangeValue(of: app.remote.signedIn) { signedIn in
            if !signedIn, RemoteStore.sessionId(of: selection) != nil { selection = nil }
        }
        // Its computer was taken off the account: the same.
        .dshOnChangeValue(of: app.remote.departed) { gone in
            if let id = RemoteStore.sessionId(of: selection), gone.contains(id) { selection = nil }
        }
        .dshOnChangeValue(of: app.modelSettingsRequest) { token in
            guard token != nil, scenePhase != .background else { return }
            app.modelSettingsRequest = nil
            sheet = .modelSettings
        }
        .dshOnChangeValue(of: app.connectorsRequest) { token in
            guard token != nil, scenePhase != .background else { return }
            app.connectorsRequest = nil
            sheet = .connectors
        }
        .dshOnChangeValue(of: app.phoneControlRequest) { token in
            guard token != nil, scenePhase != .background else { return }
            app.phoneControlRequest = nil
            sheet = .phoneControl
        }
        .fullScreenCover(isPresented: $webOpen) { WebFallbackView().guardianLocked("未成年人模式下，打开 DeepSeek 官方网页要监护人输入密码。") { webOpen = false } }
        // The Live Activity and the widgets; a cold launch keeps the link until this view is up.
        .dshOnChangeInitial(of: link?.token) { _ in
            guard let request = link else { return }
            link = nil
            Task { await follow(request.link, files: request.files) }
        }
        .dshOnChangeValue(of: workspaceId) { _ in WidgetSnapshotWriter.shared.refresh() }
        .onAppear { settledWidth = sizeClass }
        .dshOnChangeValue(of: sizeClass) { size in
            if scenePhase == .active { settle(size) }
        }
        // On the tab bar the Bot pages are its Bot tab. A conversation left pushed under another
        // tab is not on screen: what finishes there meanwhile is marked unread, and the watch told.
        // Usage statistics: the page on screen when the window comes forward, and each one switched to.
        .dshOnChangeInitial(of: scenePhase) { phase in
            if phase == .active { Telemetry.view(tab.telemetryName) }
        }
        .dshOnChangeValue(of: tab) { tab in
            Telemetry.view(tab.telemetryName)
            // Somewhere else, from a row of the drawer or the tab bar: the drawer goes.
            setDrawer(false)
            navigationMark += 1
            botOpen = tab == .bot
            app.currentSession = shownSession
        }
        .dshOnChangeValue(of: botOpen) { open in
            if open { navigationMark += 1 }
            if open { tab = .bot }
        }
        // Back to the list on the 会话 tab: no conversation on screen any more.
        .dshOnChange(of: sessionsPath) { old, path in
            guard path.isEmpty, selection != nil else { return }
            // Not the person: the stack made for the narrower window let its page go before it showed.
            if narrowed.sessions, !sessionsSideBySide {
                sessionsPath = old
                return
            }
            navigationMark += 1
            selection = nil
        }
    }

    /// The layout with what the window follows: its launch, the page it is on, and the requests
    /// the model raises. Apart from `body`, as `layout` is: one chain of all of it is more than
    /// the compiler type-checks in the time it allows itself (Xcode 26 gives up on it).
    private var shell: some View {
        layout
        .inkTint()
        // A pinned Mini App opened from elsewhere: its tab, not a second copy full screen.
        .dshOnChangeValue(of: pin.focus) { _ in tab = .pinned }
        // Unpinned from its own tab: 探索, where Mini Apps are.
        .dshOnChangeValue(of: pin.app == nil) { gone in if gone, tab == .pinned { tab = .explore } }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: {
            windowWidth = $0
            windowResized = .now
        }
        .focusedSceneValue(\.windowCommands, windowCommands)
        // As the 会话 tab's (`sessionsPath`): the chat the Bot tab had open stays.
        .dshOnChange(of: botPath) { old, path in
            if narrowed.bots, path.isEmpty, !old.isEmpty, !sessionsSideBySide {
                botPath = old
            }
        }
        // Again once the list is read: the workspaces can come first (`AppModel.sessionListRead`).
        .task(id: LaunchInputs(workspaces: app.workspaces.map(\.id), listRead: app.sessionListRead)) { launched() }
        .dshOnChangeValue(of: place) { place in
            if placeRestored, let place { UserDefaults.standard.set(place, forKey: Self.placeKey) }
        }
        // Which store this copy came from: only an App Store install is asked for a rating.
        .task { await AppDistribution.refresh() }
        // The drawer's Mini Apps row: a page of 探索.
        .dshOnChangeValue(of: app.miniAppsRequest) { token in
            guard token != nil, scenePhase != .background else { return }
            app.miniAppsRequest = nil
            openMiniApps()
        }
        // The App Store's country, for the 国际版 row, even on a launch that announces something else.
        .task { await GlobalEditionOffer.shared.refresh() }
        // Again once the account is read: whether it is asked for a phone number comes with it.
        .task(id: [canAnnounce, app.fishPocket.phoneRequired, !misplacedToAsk.isEmpty]) {
            guard canAnnounce else { return }
            if let actions = NodeEngine.shared.takeRecoveryReport() {
                recovered = actions
                return
            }
            // Nothing else opens until these are dealt with, so they come before any news.
            let misplaced = misplacedToAsk
            if !misplaced.isEmpty {
                misplacedAsked.formUnion(misplaced)
                misplacedPrompt = MisplacedPrompt(paths: misplaced)
                return
            }
            if let release = WhatsNew.take() {
                newsShown = true
                whatsNew = release
                return
            }
            // Signed in from before, in a version that asks for a phone number: once per version.
            if app.fishPocket.takePhonePrompt() {
                app.fishPocket.phonePrompt = true
                return
            }
            // A notice from the service, in the mainland edition: once each.
            if Edition.isMainland {
                await app.fishPocket.loadAppOptions()
                if canAnnounce, let notice = app.fishPocket.takeNotice() {
                    appNotice = notice
                    return
                }
            }
            // The mainland edition with an App Store outside mainland China: once, Fish Pocket Global.
            await GlobalEditionOffer.shared.refresh()
            if GlobalEditionOffer.shared.takeAnnouncement() {
                globalEdition = true
                return
            }
            await UpdateChecker.shared.checkIfDue()
            guard !newsShown, let update = UpdateChecker.shared.takeAnnouncement() else { return }
            app.showToast(String(localized: "发现新版本 \(update.version)"), action: String(localized: "更新")) { openURL(update.url) }
        }
        // After a pause, and only into a quiet app: otherwise the next finished turn asks instead.
        .task(id: app.supportMoment) {
            guard app.supportMoment > 0 else { return }
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, canAnnounce, app.toast == nil, app.currentSession == selection,
                  !app.sessions.values.contains(where: \.running), let ask = SupportPrompt.take() else { return }
            switch ask {
            // The system decides whether its sheet shows, and never says.
            case .review: requestReview()
            case .support: supportDialog = true
            }
        }
        // Windows take turns: what is read is the one in front.
        .dshOnChangeValue(of: scenePhase) { phase in
            if phase == .active {
                // Folded or opened while away: that one counts.
                settle(sizeClass)
                app.currentSession = shownSession
                ReadAloud.shared.scope = onScreen
            }
            if phase == .background {
                roomsOnLeaving = rooms
            }
            if phase == .active { roomsOnLeaving = nil }
        }
        // Reading aloud belongs to the conversation on screen: moving to another one stops it.
        .dshOnChangeInitial(of: onScreen) { session in ReadAloud.shared.scope = session }
        .dshOnChangeInitial(of: shownBotChat) { chat in app.botTeam.visibleChat = chat }
        .dshOnChangeValue(of: selection) { id in
            navigationMark += 1
            app.currentSession = shownSession
            if id != nil { launchConversationOwed = false }
            showInTabs(id)
        }
        // An archived current session leaves the main view (here, the drawer, a follow push).
        .dshOnChangeValue(of: app.archived) { archived in
            if let selection, archived.contains(selection) { self.selection = nil }
        }
        // So does one deleted for good (删除会话 in its menus), its page gone with it.
        .dshOnChangeValue(of: app.deleted) { deleted in
            if let selection, deleted.contains(selection) { self.selection = nil }
            if let pushedSession, deleted.contains(pushedSession) { sessionsPath.removeAll() }
        }
        // A blank conversation lost to an engine restart: its successor takes its place, the page
        // staying where it is (no sheet closed, no tab changed).
        .onReceive(NotificationCenter.default.publisher(for: .blankConversationReplaced)) { note in
            guard let lost = note.userInfo?["lost"] as? String, let made = note.userInfo?["made"] as? String else { return }
            if selection == lost { selection = made }
            if pushedSession == lost { pushedSession = made }
        }
        // `app.open(session:)`: toasts, the subagent catalog, schedules…
        .dshOnChangeValue(of: app.openRequest?.token) { token in
            guard token != nil, scenePhase != .background, let id = app.openRequest?.id else { return }
            app.openRequest = nil
            // Asked for over a sheet (a toast there): the sheet goes, or the session opens unseen behind it.
            sheet = nil
            botOpen = false
            selection = id
            showInTabs(id)
            setDrawer(false)
        }
        .dshOnChangeValue(of: app.newSessionRequest?.token) { token in
            guard token != nil, scenePhase != .background, let request = app.newSessionRequest else { return }
            app.newSessionRequest = nil
            sheet = nil
            // The conversation shows in place of the Bot pages too. The engine may hand back the
            // blank conversation already selected, and then no change of selection closes them.
            botOpen = false
                setDrawer(false)
            let mark = beginNavigation()
            Task {
                // The button turns into a spinner from the tap, the wait for the engine included.
                app.sessionStarts += 1
                defer { app.sessionStarts -= 1 }
                // As a link does: a request made as the app comes up (one typed in the Mini Apps bar)
                // waits for the workspaces, not dropped.
                guard await engineReady() else { return }
                let target = request.workspaceId.flatMap { id in app.workspaces.first { $0.id == id } } ?? workspace
                guard let target else {
                    request.carried?.discard()
                    return
                }
                makeCurrent(target)
                await startConversation(in: target, mark: mark, agentPreset: request.agentPreset, draft: request.draft, prompt: request.prompt, carried: request.carried)
            }
        }
        .dshOnChangeValue(of: app.credentialRequest?.token) { token in
            guard token != nil, scenePhase != .background, let step = app.credentialRequest?.step else { return }
            app.credentialRequest = nil
            Task { await openCredentials(step) }
        }
        #if DEBUG
        .task { openForChecks() }
        #endif
    }

    /// The workspaces are known: back to the page the app was last on; and once the list is read,
    /// which sessions there are: a blank conversation for someone with none.
    private func launched() {
        guard !app.workspaces.isEmpty else { return }
        if !placeRestored {
            placeRestored = true
            restorePlace()
            LaunchTrace.log("launch place: \(selection.map { "session \($0)" } ?? (botOpen ? "bots" : "sessions list"))")
        }
        // Someone with no conversation yet has nothing to see in the list: the new conversation
        // page is where they start. Back from it is the (empty) list. Not judged from a list not
        // read yet: misplaced session folders keep it empty, and the engine restarted to move them
        // aside sends its workspaces before its list.
        if launchConversationOwed == nil, app.sessionListRead {
            launchConversationOwed = selection == nil && tab == .sessions && !hasConversations
            LaunchTrace.log("new conversation owed: \(launchConversationOwed == true)")
        }
        // Asked for again with each engine that comes up (a new `AppModel`, so new workspaces here)
        // until it is made, while the list is still where they are; quietly: the failure is the
        // restart's, not theirs. Not while one is being made: it is shown when it is, and this one
        // would only follow it.
        if launchConversationOwed == true, app.sessionListRead, !app.startingSession {
            if selection == nil, tab == .sessions, !hasConversations { newConversation(in: workspace, quietly: true) }
            else { launchConversationOwed = false }
        }
    }

    /// Any conversation of the user's, archived ones and those on a computer included; the Bots' are not.
    private var hasConversations: Bool {
        if app.remote.signedIn { return true }
        return app.workspaces.contains { !app.sessions(in: $0, includeArchived: true).isEmpty }
            || !app.sessions(in: nil, includeArchived: true).isEmpty
    }

    /// The conversation the user is looking at (`AppModel.currentSession`): on the tab bar, only
    /// while the 会话 tab is in front.
    private var shownSession: String? {
        tab != .sessions ? nil : selection
    }

    /// Where there is room for the session list beside the conversation, on the tab bar's 会话 tab,
    /// and for the Bot list beside the chat on its Bot tab.
    private var sessionsSideBySide: Bool { layoutWidth == .regular }

    /// The drawer over the tab bar, on an iPhone and iPhone Duo folded (its outer screen is a phone's):
    /// swiped in from the left edge of any tab's first page (a pushed page takes that edge for going
    /// back), or its button there. Not on iPhone Duo open, nor on an iPad however narrow: they keep the
    /// tabs as they were, the tab bar opening into the system's sidebar. Opening the Duo closes it.
    private var tabDrawerOn: Bool {
        layoutWidth != .regular && UIDevice.current.userInterfaceIdiom == .phone
    }

    /// The window's width changed on screen (an iPad window resized, iPhone Duo folded or opened).
    private func settle(_ size: UserInterfaceSizeClass?) {
        guard size != layoutWidth else { return }
        // iPhone Duo: this makes the tab view again (`tabLayout`); what has its workbench open opens it again.
        if ThisDevice.isDuo { openWorkbenches.carry() }
        settledWidth = size
        // The tab bar keeps its tabs in every width.
        if size != .regular {
            // Wide, nothing selected, the split view opened a blank conversation by itself (`splitOpened`):
            // narrow, that is the list again, as it was (no conversation yet: as at launch, the blank one).
            if let id = selection, id == splitOpened, app.sessions[id]?.blank != false, hasConversations {
                sessionsPath.removeAll()
            }
            // The stacks made for the narrow width: from iPadOS 26, turned to portrait, the system
            // empties their paths as it makes them, before the page pushed there shows, and the
            // conversation or chat that was open went back to its list (iPadOS 18 and the Duo keep
            // them). Until that page has shown, an emptied path is put back.
            narrowed = NarrowedStacks(sessions: !sessionsPath.isEmpty, bots: !botPath.isEmpty)
        } else {
            narrowed = NarrowedStacks()
        }
        // Wide again: the system put the 会话 tab's list away on the way down, before the
        // conversation was pushed over it. It comes back.
        if size == .regular {
            sessionsColumns = .all
            botColumns = .all
            // Made again, the list in its place: a workbench opened again (`OpenWorkbenches`)
            // asks for its room anew.
            sessionsList.lent = false
            botList.lent = false
        }
    }

    /// `selection` on the tab bar: a session is pushed on the 会话 tab, in front; none, it is popped.
    private func showInTabs(_ id: String?) {
        guard let id else {
            sessionsPath.removeAll()
            return
        }
        remember(workspaceOf: id)
        tab = .sessions
        // Over a conversation (新会话 in its bar), the page stays and shows the other one. The stack
        // is not touched: a page of each conversation, swapped for another in place, left the old
        // one on screen on a device until something else redrew; pushed over it and the old one
        // dropped after, it played a pop (the new page slid off and came back), and unanimated
        // it rebuilt the page, blank for a moment.
        pushedSession = id
        if sessionsPath.isEmpty { sessionsPath = [.conversation] }
    }

    #if DEBUG
    /// Screenshots and UI checks: `simctl launch … -dshOpen drawer|workbench|approval|question|timeline|settings|modelsettings|imagegen|plugins|store|schedules|signin|support|share|watch|connectors|whatsnew|globaledition|capabilities|phonecontrol|shortcuts|remote|remotenew|start|fishpocket|credits|topup|miniapps|miniapp|miniappimport|export|todo|deskpet|deskpetworkshop`.
    /// `miniapp` opens the tool `-dshApp <id>` names.
    /// The conversation takes `workbench|filesearch|approval|question|timeline` itself; `filesearch` is the workbench's
    /// file search, with `-dshQuery <text>` to start it on a search.
    private func openForChecks() {
        switch UserDefaults.standard.string(forKey: "dshOpen") {
        case "drawer": drawerOpen = true
        case "settings": openSettings()
        case "modelsettings": sheet = .modelSettings
        case "plugins": sheet = .plugins
        case "store": openPlugins()
        case "schedules": sheet = .schedules
        case "signin": sheet = .signIn
        case "support": supportDialog = true
        case "share": sheet = .share
        case "watch": sheet = .watch
        case "connectors": sheet = .connectors
        case "imagegen": sheet = .imageGen
        case "whatsnew": whatsNew = WhatsNew.current
        case "globaledition": globalEdition = AppStoreApp.globalPage != nil
        case "notice": appNotice = .demo
        case "capabilities": sheet = .capabilities
        case "phonecontrol": sheet = .phoneControl
        case "shortcuts": tab = .explore; explorePath = [.shortcuts]
        // 探索 → 桌宠, and its 从工坊添加 page (`deskpetworkshop`).
        case "deskpet", "deskpetworkshop": tab = .explore; explorePath = [.deskPet]
        case "remote": sheet = .remote
        // 「在电脑上新建会话」; without a remote sign-in its pickers are empty. Only once the conversation
        // the app reopens has been pushed: a sheet asked for during that does not come up (iOS 17, and
        // a slow launch on later systems).
        case "remotenew":
            Task {
                try? await Task.sleep(for: .seconds(5))
                remoteTarget = RemoteSessionTarget()
            }
        case "start": Task { await openCredentials(.start) }
        // `credits` goes on to 积分明细 (FishPocketPage pushes it when it sees the argument).
        case "fishpocket", "credits": sheet = .fishPocket
        // 设置 → 导出 Bot; `-dshExportGo YES` exports every Bot at once.
        case "export": sheet = .dataExport
        case "wellbeing": sheet = .wellbeing
        case "topup": app.fishPocket.quotaPrompt = true
        case "bindphone": app.fishPocket.phonePrompt = true
        case "miniapps": openMiniApps()
        case "todo": tab = .todo
        case "miniapp": MiniAppPresenter.open(UserDefaults.standard.string(forKey: "dshApp") ?? "")
        // 导入 a Mini App file from the Mac (`-dshImportMiniApp <path>`, several joined by `|`), as the
        // Mini Apps page's picker does; the simulator reads the Mac's paths.
        case "miniappimport":
            let files = (UserDefaults.standard.string(forKey: "dshImportMiniApp") ?? "").split(separator: "|").map { URL(fileURLWithPath: String($0)) }
            Task { await MiniAppTransfer.importAndOpen(files, model: app) }
        // The call screen over whatever is open, without a conversation behind it (`call` is a real one).
        case "callscreen":
            Task {
                try? await Task.sleep(for: .seconds(2))
                CallCenter.shared.start(sessionId: "call-screen-check", botId: nil, title: String(localized: "语音通话"), app: app)
            }
        // The call's ring of ticks moving with a recorded voice, without a call.
        case "calldial": sheet = .callDial
        default: break
        }
    }
    #endif

    /// What a sheet of the shell shows.
    @ViewBuilder
    private func page(of sheet: Sheet) -> some View {
        switch sheet {
        // 探索 → 模型设置: from the drawer's corner button, and wherever a conversation needs a credential.
        case .modelSettings: SheetStack { ModelSettingsPage() }.settingsStyle()
        // Pages 设置 also holds look the same opened from here: the system's lists.
        case .plugins: SheetStack { PluginsView() }.environment(\.systemLists, true)
        case .schedules: SheetStack { SchedulesView(openSession: open(session:)) }.environment(\.systemLists, true)
        case .signIn: SignInSheet()
        case .cordis: CordisPanelView(currentSession: selection)
        case .share: SheetStack { ShareAppPage() }
        case .watch: SheetStack { WatchSetupPage() }
        case .capabilities: SheetStack { NativeCapabilitiesView() }.environment(\.systemLists, true)
        // The services ordinary conversations and Bots both reach; the Bot team's settings hold the same page.
        case .connectors: SheetStack { BotConnectorsPage() }.settingsStyle()
        case .phoneControl: SheetStack { PhoneControlView() }.environment(\.systemLists, true)
        case .remote: SheetStack { RemoteControlPage() }.environment(\.systemLists, true)
        case .callDial:
            #if DEBUG
            CallDialDemo()
            #else
            EmptyView()
            #endif
        case .fishPocket: SheetStack { FishPocketPage() }
        // 探索 → 模型设置 → DeepSeek 账号, opened from Shortcuts' 查看余额.
        case .deepSeekAccount: SheetStack { AccountPage() }.settingsStyle()
        // 探索 → 模型设置 → 生图, opened straight from a failed image in a conversation.
        case .imageGen: SheetStack { ImageGenSettingsPage() }.settingsStyle()
        case .dataExport: SheetStack { DataExportPage() }.environment(\.systemLists, true)
        // 设置 → 安全使用, opened straight for checks (`-dshOpen wellbeing`).
        case .wellbeing: SheetStack { WellbeingPage() }.settingsStyle()
        }
    }

    var body: some View {
        shell
        // The sheets hang outside `shell` and its ink: each takes it again, or iOS 17 and 18
        // draw their ✕ and links in the system's blue.
        .sheet(item: $sheet) { page(of: $0).inkTint().sheetNotices() }
        .sheet(item: $onboarding, onDismiss: onboardingDismissed) { step in
            Group {
                switch step {
                case .signIn(_, let autoStart):
                    SignInSheet(autoStart: autoStart, useFishPocket: fishPocketOption)
                case .key(let ref):
                    OnboardingKeySheet(ref: ref) { onboarding = nil }
                }
            }
            .inkTint()
        }
        .sheet(item: Binding(get: { DeskPetLibrary.shared.preview }, set: { DeskPetLibrary.shared.preview = $0 })) { pet in
            SheetStack { DeskPetPreview(pet: pet, onRevise: reviseDeskPet) }.inkTint().sheetNotices()
        }
        .sheet(item: Binding(get: { DeskPetLibrary.shared.importPreview }, set: { DeskPetLibrary.shared.importPreview = $0 })) { preview in
            SheetStack { DeskPetImportPreview(preview: preview) }.inkTint().sheetNotices()
        }
        .sheet(item: $whatsNew) { WhatsNewSheet(release: $0).inkTint() }
        .sheet(item: $appNotice) { AppNoticeSheet(notice: $0).inkTint() }
        .modifier(ShellDialogs())
        .overlay { ShellNotices() }
        .overlay {
            if supportDialog {
                SupportDialog(
                    rate: { settleSupport { openURL(AppLinks.appStoreReview) } },
                    share: { settleSupport { sheet = .share } },
                    // The card stays up: they may come back to rate.
                    repository: { Haptics.tap(); openURL(AppLinks.repository) },
                    later: { supportDialog = false }
                )
                .transition(.opacity.combined(with: .scale(scale: 0.94)))
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: supportDialog)
        // The Fish Pocket packs, opened from a conversation's out-of-balance card (QuotaNotice).
        .sheet(isPresented: Binding(get: { app.fishPocket.quotaPrompt }, set: { app.fishPocket.quotaPrompt = $0 })) {
            FishPocketTopUpSheet().inkTint().sheetNotices()
        }
        // Binding a phone number: a conversation's card (PhoneRequiredNotice), or once after an update.
        .sheet(isPresented: Binding(get: { app.fishPocket.phonePrompt }, set: { app.fishPocket.phonePrompt = $0 })) {
            PhoneBindingSheet().inkTint().sheetNotices()
        }
        .sheet(isPresented: $globalEdition) {
            if let page = AppStoreApp.globalPage { GlobalEditionSheet(page: page).inkTint() }
        }
        .onReceive(NodeEngine.shared.$recovery) { state in
            let found = state?.misplacedSessions ?? []
            if found != misplacedSessions { misplacedSessions = found }
        }
        // A step asked for while the engine runs (moving misplaced sessions aside) is told once
        // the engine it restarted is connected; the first connection's report the queue above takes.
        // The restarted engine is a new `AppModel`, whose `generation` counts from 1 again.
        .task(id: ObjectIdentifier(app)) {
            let first = reportConnection == nil
            reportConnection = ObjectIdentifier(app)
            guard !first else { return }
            // The new engine puts back the place last open (`launched`) as it connects, in this
            // same update. On iOS 18 an alert raised with that push drops it: the path held the
            // conversation, the list stayed on screen, and 新会话 then did nothing. Told a moment on.
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled, canAnnounce, let actions = NodeEngine.shared.takeRecoveryReport() else { return }
            recovered = actions
        }
        .sheet(item: $misplacedPrompt, onDismiss: {
            guard let paths = misplacedAgreed else { return }
            misplacedAgreed = nil
            NodeEngine.shared.requestRecovery(.quarantineSessions(paths: paths))
        }) { prompt in
            MisplacedSessionsSheet(paths: prompt.paths) { misplacedAgreed = prompt.paths }.inkTint()
        }
        .alert(recoveredTitle, isPresented: Binding(get: { recovered != nil }, set: { if !$0 { recovered = nil } })) {
            if recovered?.contains(where: { $0.action == "safe-mode" && !($0.disabled ?? []).isEmpty }) == true {
                Button("去插件页") { sheet = .plugins }
            }
            Button("好", role: .cancel) {}
        } message: {
            Text((recovered ?? []).map(EngineRepair.report).filter { !$0.isEmpty }.joined(separator: "\n\n"))
        }
        // The mainland edition: an unset default image service is Seedream, not the plugin's Google,
        // and Seedream draws its 「AI 生成」 mark.
        .task(id: app.settings.namespace(ImageGenModel.namespace)?["revision"].int) {
            await Edition.settleImageDefault(app.settings)
            await Edition.settleImageWatermark(app.settings)
        }
        .dshOnChangeValue(of: app.lastError) { error in if error != nil { Haptics.error() } }
        .alert("出错了", isPresented: Binding(get: { app.lastError != nil }, set: { if !$0 { app.lastError = nil } })) {
            Button("好", role: .cancel) {}
        } message: {
            Text(app.lastError ?? "")
        }
        .environment(\.openSession, OpenSessionAction(openSessionBox) { open(session: $0) })
        // This window's own: its pages' docks report here and its notices read here.
        .dshBottomDocksEnvironment(docks)
    }

    // MARK: Credentials

    /// Without a reference (the official route is off) the key lives in settings, and signing in is all that is left.
    private func openCredentials(_ step: AppModel.CredentialStep) async {
        sheet = nil
        if case .settings = step { sheet = .modelSettings; return }
        if case .fishPocket = step { sheet = .fishPocket; return }
        if case .imageGen = step { sheet = .imageGen; return }
        guard let ref = await app.officialKeyRef() else {
            if case .officialKey = step { sheet = .modelSettings } else { sheet = .signIn }
            return
        }
        switch step {
        case .start, .signIn:
            if case .signIn = step { onboarding = .signIn(ref: ref, autoStart: true) } else { onboarding = .signIn(ref: ref) }
        case .officialKey:
            onboarding = .key(ref: ref)
        case .settings, .fishPocket, .imageGen:
            break
        }
    }

    /// The sign-in sheet's Fish Pocket way in, when this build has the service.
    private var fishPocketOption: (() -> Void)? {
        guard app.fishPocket.available else { return nil }
        return { fishPocketAfterOnboarding = true }
    }

    /// 「Fish Pocket 账号」 in the sign-in sheet hands over to the Fish Pocket page once that sheet is gone.
    private func onboardingDismissed() {
        guard fishPocketAfterOnboarding else { return }
        fishPocketAfterOnboarding = false
        sheet = .fishPocket
    }

    // MARK: Layouts

    /// Whether the system's sidebar button stays. From iOS 27.1 it has to: removed, a split
    /// view too narrow for both columns (iPhone Duo open and held upright) has no way to put
    /// the sidebar away, and its layout never settles: the app hangs there and on the next
    /// rotation. Before that there is no such device, and the system's button cannot be
    /// counted on: with the sidebar away, iPadOS 26 shows none in the conversation's bar.
    private var systemSidebarButton: Bool {
        if #available(iOS 27.1, *) { true } else { false }
    }

    private var windowCommands: WindowCommands {
        WindowCommands(
            windowCommandsBox,
            newConversation: {
                sheet = nil
                newConversation(in: workspace)
                setDrawer(false)
            },
            newWindow: supportsMultipleWindows ? { openWindow(id: DshIOSApp.window) } : nil,
            search: {
                sheet = nil
                // Search is the 会话 tab's own field: over the list where the list is under the
                // conversation, beside it where it is wide (the conversation stays).
                tab = .sessions
                if sessionsSideBySide {
                    withAnimation { sessionsColumns = .all }
                } else {
                    narrowed.sessions = false
                    sessionsPath.removeAll()
                }
                searchRequest += 1
            },
            toggleSidebar: toggleSidebar,
            openSettings: openSettings
        )
    }

    /// The 会话 tab's list, or the Bot tab's, where it is beside the chat.
    private func toggleSidebar() {
        if sessionsSideBySide, tab == .sessions { toggleSessionsList() }
        if sessionsSideBySide, tab == .bot { toggleBotList() }
    }

    // MARK: Room for the workbench

    /// The rooms as they stand on screen (`roomsOnLeaving`).
    private var settledRooms: SplitRooms { roomsOnLeaving ?? rooms }

    /// The list makes way for the workbench beside the conversation (`SplitSidebar.makeRoom`): lent,
    /// not put away by the user, it comes back with `giveRoomBack`.
    private func makeRoom(_ columns: Binding<NavigationSplitViewVisibility>, _ list: Binding<LentList>) {
        guard columns.wrappedValue != .detailOnly else { return }
        list.wrappedValue.lent = true
        withAnimation { columns.wrappedValue = .detailOnly }
    }

    /// The workbench closed, or there is room for both again: a list that made way for it comes
    /// back. One the user put away stays away.
    private func giveRoomBack(_ columns: Binding<NavigationSplitViewVisibility>, _ list: Binding<LentList>) {
        guard list.wrappedValue.lent else { return }
        list.wrappedValue.lent = false
        guard columns.wrappedValue == .detailOnly else { return }
        list.wrappedValue.returning = true
        withAnimation { columns.wrappedValue = .all }
    }

    /// The list shown or hidden, however it was (its button, a swipe from the edge, the tab bar's
    /// sidebar folding off it, `giveRoomBack`, the system as the window turns). Brought back by the
    /// user where the workbench beside the conversation needs its room, the workbench gives way
    /// (`SplitSidebar.listBack`): kept open, the conversation was squeezed to a strip with its start
    /// cut off and the workbench pushed off the window's edge, and from iOS 26 the inspector lay
    /// over the conversation.
    ///
    /// iPadOS 18 brings the list back by itself as the window turns either way, once the window has
    /// its new width and before the split view's is measured. That is not the user: nothing gives
    /// way, and once the split view has its width the conversation puts its rule to it again
    /// (`SplitSidebar.resized`), so the list makes way again if it still has to. Taken for the
    /// user's, the workbench closed at every turn. Told apart there and then, not by waiting for the
    /// split view's width: the user's own has the workbench close at once, as the list comes,
    /// and on iPadOS 17 a list that came while the workbench was still there did not stay on screen.
    private func listMoved(_ old: NavigationSplitViewVisibility, _ new: NavigationSplitViewVisibility, _ list: Binding<LentList>, room: WorkbenchRoom) {
        let returning = list.wrappedValue.returning
        list.wrappedValue.returning = false
        guard old == .detailOnly, new != .detailOnly, !returning else { return }
        if Date.now.timeIntervalSince(windowResized) < 0.5 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { list.wrappedValue.resized += 1 }
            return
        }
        list.wrappedValue.lent = false
        if room.fit != .besideList { list.wrappedValue.back += 1 }
    }

    /// `content` with the drawer over it, from the left, where `on` (`tabDrawerOn`). Off, the same view
    /// without it, so the page under it is not made again as the window widens or narrows.
    private func drawerShell<Content: View>(on: Bool, @ViewBuilder content: () -> Content) -> some View {
        DrawerSlide(on: on, open: $drawerOpen, rowFrames: rowFrames, page: content(), drawer: drawer)
    }

    /// Show `id` from wherever it was asked for: over a sheet it closes first.
    private func open(session id: String) {
        sheet = nil
        botOpen = false
        selection = id
        showInTabs(id)
        setDrawer(false)
    }

    /// 继续修改: back to the conversation whose agent made the pet (`desk-pet add`), where its
    /// file is. The user says what to change; the agent installs the new version over this one.
    private func reviseDeskPet(_ origin: StoredDeskPet.CreationOrigin) {
        guard app.sessions[origin.sessionId] != nil else {
            app.showToast(String(localized: "原会话已不可用。可从桌宠设置重新创建。"), tone: .warning)
            return
        }
        DeskPetLibrary.shared.preview = nil
        app.pendingFocus.insert(origin.sessionId)
        open(session: origin.sessionId)
    }

    /// A row of the 活动 tab: the conversation, or the Bot's chat or the group it belongs to.
    private func openWork(_ place: RunningWork.Place) {
        switch place {
        case .session(let id): open(session: id)
        case .bot(let id): sheet = nil; openBots([.bot(id)])
        case .room(let id): sheet = nil; openBots([.room(id)])
        }
    }

    /// 插件, from the Bot pages or the new conversation page: a page of 探索.
    private func openPlugins() {
        setDrawer(false)
        sheet = nil
        tab = .explore
        if explorePath.last != .plugins { explorePath = [.plugins] }
    }

    /// 设置: the page the 探索 tab's gear pushes, one 设置 in the app.
    private func openSettings() {
        setDrawer(false)
        sheet = nil
        tab = .explore
        guard explorePath != [.settings] else { return }
        explorePath = []
        exploreSettings = true
    }

    /// Mini Apps: a page of 探索.
    private func openMiniApps() {
        setDrawer(false)
        sheet = nil
        tab = .explore
        if explorePath.last != .miniApps { explorePath = [.miniApps] }
    }

    private func setDrawer(_ open: Bool) {
        if open { dismissKeyboard() }
        withAnimation(.spring(response: 0.35, dampingFraction: 1)) { drawerOpen = open }
    }

    private var drawer: some View { drawer(.sidebar) }

    private func drawer(_ style: DrawerView.Style) -> some View {
        DrawerView(
            selection: selection,
            workspace: workspace,
            rowFrames: style == .sidebar ? rowFrames : listRowFrames,
            select: { id in botOpen = false; selection = id; showInTabs(id); setDrawer(false) },
            newConversation: { workspace in botOpen = false; makeCurrent(workspace); newConversation(in: workspace); setDrawer(false) },
            openSchedules: { sheet = .schedules },
            openCordis: { sheet = .cordis },
            openSignIn: { sheet = .signIn },
            searchRequest: searchRequest,
            openInWindow: supportsMultipleWindows ? { openWindow(id: DshIOSApp.window, value: SessionWindow(session: $0)) } : nil,
            openMiniApp: { id in setDrawer(false); MiniAppPresenter.open(id) },
            style: style
        )
    }

    // MARK: Tab bar

    /// The layout from iOS 18. Where the bar is at the bottom, a conversation, a Bot's chat or a
    /// group, pushed, keeps it: the input sits above it.
    @available(iOS 18.0, *)
    private var tabLayout: some View {
        TabView(selection: $tab) {
            // Bot first, then 会话 (the user's order).
            Tab(value: HomeTab.bot) {
                Group { if sessionsSideBySide { botSplit } else { botStack(openDrawer: nil) } }.tabBarEdgeForNotices()
            } label: {
                tabLabel(Text(verbatim: "Bot"), "fp.bot", custom: true)
            }
            .badge(badges.botPending)
            Tab(value: HomeTab.sessions) {
                Group { if sessionsSideBySide { sessionsSplit } else { sessionsStack } }.tabBarEdgeForNotices()
            } label: {
                tabLabel(Text(DrawerView.sessionsTitle), "fp.message", custom: true)
            }
            .badge(badges.waiting)
            // 活动: what keeps the app running off screen, and why (BackgroundWork.swift).
            Tab(value: HomeTab.todo) {
                NavigationStack { ActivityPage(open: openWork).modifier(TabDrawerButton()) }.tabBarEdgeForNotices()
            } label: {
                tabLabel(Text(ActivityPage.title), activitySymbol, custom: true)
            }
            Tab(value: HomeTab.explore) {
                ExploreTabView(path: $explorePath, settingsRequest: $exploreSettings, onReviseDeskPet: reviseDeskPet).tabBarEdgeForNotices()
            } label: {
                tabLabel(Text("探索"), "square.grid.2x2")
            }
            if let app = pin.app {
                Tab(value: HomeTab.pinned) {
                    pinnedApp(app)
                } label: {
                    pinnedTabLabel(app)
                }
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        .background(TabBarAppearanceFollower())
        .background(TabBarInkTint())
        .background(SidebarFocusFill())
        // iPhone Duo open keeps a column at its trailing edge for the bar buttons and the tab bar. The
        // system settles what goes there when the tab view is made: made folded, then opened, the
        // buttons of the conversation beside the list never show. Made again at each fold, it holds
        // everything that counts outside it (the tab, each tab's path, the conversation, which
        // workbenches are open).
        .id(ThisDevice.isDuo ? layoutWidth : nil)
        .environment(\.openWorkbenches, ThisDevice.isDuo ? openWorkbenches : nil)
    }

    /// The layout before iOS 18, iPhone and iPad: the same tabs, on the tab bar of that time. Its `Tab`
    /// and `.sidebarAdaptable` came with iOS 18; this one is at the bottom in every width, and where
    /// the window is wide (an iPad) the 会话 and Bot tabs keep their lists beside the chat, as from iOS 18.
    private var bottomTabLayout: some View {
        TabView(selection: $tab) {
            Group { if sessionsSideBySide { botSplit } else { botStack(openDrawer: nil) } }
                .tabBarEdgeForNotices()
                .tabItem { tabLabel(Text(verbatim: "Bot"), "fp.bot", custom: true) }
                .tag(HomeTab.bot)
                .badge(badges.botPending)
            Group { if sessionsSideBySide { sessionsSplit } else { sessionsStack } }
                .tabBarEdgeForNotices()
                .tabItem { tabLabel(Text(DrawerView.sessionsTitle), "fp.message", custom: true) }
                .tag(HomeTab.sessions)
                .badge(badges.waiting)
            NavigationStack { ActivityPage(open: openWork).modifier(TabDrawerButton()) }
                .tabBarEdgeForNotices()
                .tabItem { tabLabel(Text(ActivityPage.title), activitySymbol, custom: true) }
                .tag(HomeTab.todo)
            ExploreTabView(path: $explorePath, settingsRequest: $exploreSettings, onReviseDeskPet: reviseDeskPet)
                .tabBarEdgeForNotices()
                .tabItem { tabLabel(Text("探索"), "square.grid.2x2") }
                .tag(HomeTab.explore)
            if let app = pin.app {
                pinnedApp(app)
                    .tabItem { pinnedTabLabel(app) }
                    .tag(HomeTab.pinned)
            }
        }
    }

    /// The pinned Mini App's tab: the app as it runs full screen, without a close button. Made
    /// again for another app; the same app keeps its page across tab switches.
    private func pinnedApp(_ app: MiniApp) -> some View {
        MiniAppScreen(app: app, close: nil)
            .id(app.id)
            .tabBarEdgeForNotices()
    }

    /// The 会话 tab where it is narrow: the list, with the conversation pushed over it.
    private var sessionsStack: some View {
        NavigationStack(path: $sessionsPath) {
            drawer(.sessions)
                .modifier(TabDrawerButton())
                .navigationDestination(for: DrawerView.Route.self) { route in
                    switch route {
                    case .conversation:
                        if let pushedSession {
                            pushedConversation(pushedSession)
                                // On screen: from now on its path emptied is the person going back.
                                .onAppear { narrowed.sessions = false }
                        }
                    }
                }
        }
    }

    /// The 会话 tab where it is wide: the list beside the conversation, which is always there, as the
    /// split view's: with none selected (at launch, after archiving) a blank one opens.
    private var sessionsSplit: some View {
        NavigationSplitView(columnVisibility: $sessionsColumns) {
            // Nothing in this column pushes: a link here went to the conversation's column, with no
            // way back (#284), and a stack of the column's own put the system's sidebar button in
            // the list's bar for good on iPadOS 18. 「已归档」 is in 设置 for that.
            drawer(.sessions)
            // Widths as the split view's (`split`): a width that follows the fold hangs it. The
            // width measured inside them (`ListWidth`).
            .modifier(ListWidth { rooms.sessions.list = $0 })
            .navigationSplitViewColumnWidth(min: 280, ideal: 320, max: 360)
            .modifier(SidebarToggle(system: systemSidebarButton))
            .modifier(BelowFloatingTabBar())
        } detail: {
            NavigationStack {
                if let selection { pushedConversation(selection) } else { conversation(openDrawer: nil) }
            }
            .modifier(PastTheFold())
            .modifier(BelowFloatingTabBar())
            // The list's button where the system's cannot be counted on (`systemSidebarButton`), and
            // room for the workbench.
            .environment(\.splitSidebar, SplitSidebar(
                makeRoom: { makeRoom($sessionsColumns, $sessionsList) }, giveRoomBack: { giveRoomBack($sessionsColumns, $sessionsList) },
                toggle: sessionsListToggle, listBack: sessionsList.back, resized: sessionsList.resized, fit: settledRooms.sessions.fit))
        }
        .navigationSplitViewStyle(.balanced)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { rooms.sessions.split = $0 }
        // This is the layout while the width on screen is regular (`settledWidth`), and the split
        // view stays as it is while the window is drawn narrow out of sight, as the one before
        // iOS 18 does (`split`). Following the window, it folds into one column and opens again:
        // on iPadOS 18 the list then came back with an empty bar, its buttons and search field
        // gone until the next launch, and on iPhone Duo it came back put away.
        .environment(\.horizontalSizeClass, .regular)
        // As the sidebar's (`split`); also when the tab bar's sidebar folds off it.
        .dshOnChangeValue(of: sessionsColumns) { _ in listMoved($0, $1, $sessionsList, room: settledRooms.sessions) }
        // Only while this tab is in front: a conversation archived from another one does not pull it here.
        .task(id: selection == nil && !app.workspaces.isEmpty && tab == .sessions) {
            if selection == nil, !app.workspaces.isEmpty, tab == .sessions { newConversation(in: workspace, fillsSplit: true) }
        }
    }

    /// The 会话 tab's list button in the conversation's bar, where the system's is removed
    /// (`systemSidebarButton`). From iOS 27.1 the system's is there, beside the list's own buttons
    /// and in the conversation's bar once the list is away: a second one would say the same.
    private var sessionsListToggle: (() -> Void)? {
        systemSidebarButton ? nil : toggleSessionsList
    }

    private func toggleSessionsList() {
        if TabSidebar.foldOffList() {
            withAnimation { sessionsColumns = .all }
            return
        }
        withAnimation { sessionsColumns = sessionsColumns == .detailOnly ? .all : .detailOnly }
    }

    /// 活动's tab: its box with level bars in place of the check while music Fish Pocket put on is
    /// playing, which 活动 lists under 正在播放. Not a bar of its own above the tab bar: under a chat's
    /// input it took a row more than people wanted to give it.
    private var activitySymbol: String { nowPlaying.shown && nowPlaying.playing ? "fp.todo.playing" : "fp.todo" }

    /// A tab's icon, outlined whether or not it is the one in front: left alone the system fills
    /// every icon that has a filled form, so it is told not to. On a phone the bar shows the icon
    /// alone, the name only to VoiceOver; an iPad keeps the name, which its tab bar at the top and
    /// its sidebar show as the tab itself. `custom` is one of our own symbols (`Shared/Symbols.xcassets`,
    /// drawn by `scripts/draw-tab-symbols.swift`), which follows weight and size like a
    /// system one.
    @ViewBuilder
    private func tabLabel(_ title: Text, _ symbol: String, custom: Bool = false) -> some View {
        let icon = (custom ? Image(symbol) : Image(systemName: symbol))
        if UIDevice.current.userInterfaceIdiom == .phone {
            icon
                .environment(\.symbolVariants, .none)
                .accessibilityLabel(title)
        } else {
            Label { title } icon: { icon }
                .environment(\.symbolVariants, .none)
        }
    }

    /// The pinned Mini App's tab: the mark its icon draws for the tab bar, as chosen or not
    /// (`MiniAppTabArt`; light and dark the tab bar picks itself), else the one mark for every app.
    @ViewBuilder
    private func pinnedTabLabel(_ app: MiniApp) -> some View {
        if let picture = app.tabArt?.image(selected: tab == .pinned) {
            let icon = Image(uiImage: picture)
            if UIDevice.current.userInterfaceIdiom == .phone {
                icon.accessibilityLabel(Text(app.name))
            } else {
                Label { Text(app.name) } icon: { icon }
            }
        } else {
            tabLabel(Text(app.name), "fp.miniapp", custom: true)
        }
    }

    /// A conversation on the 会话 tab's stack. Back is the system's; there is no drawer to open.
    @ViewBuilder
    private func pushedConversation(_ id: String) -> some View {
        if let remote = RemoteStore.sessionId(of: id) {
            RemoteConversationView(sessionId: remote, selection: $selection, openDrawer: nil)
                .id(id)
        } else {
            ConversationView(sessionId: id, selection: $selection, openDrawer: nil, switchWorkspace: { workspace in
                workspaceId = workspace.id
                newConversation(in: workspace)
            })
            .id(id)
        }
    }

    /// The session on screen: a Bot's chat or a group when the Bot pages are open, else the conversation.
    private var onScreen: String? {
        guard botOpen else { return selection }
        switch botPath.last {
        case .bot(let id): return app.botTeam.bot(id)?.sessionId ?? "bot:\(id)"
        case .room(let id): return app.botTeam.room(id)?.sessionId ?? "room:\(id)"
        case nil: return "bots"
        }
    }

    /// The Bot's chat or the group on screen (`BotModel.visibleChat`). Kept from here, as
    /// `currentSession` is, and not by the pages as they come and go: opening an iPhone Duo
    /// rebuilds them, and what they kept was lost on the way.
    private var shownBotChat: String? {
        guard botOpen else { return nil }
        switch botPath.last {
        case .bot(let id)?, .room(let id)?: return id
        case nil: return nil
        }
    }

    /// The Bot list, with a Bot's chat or a group pushed on it.
    private func botStack(openDrawer: (() -> Void)?) -> some View {
        NavigationStack(path: $botPath) { botList(openDrawer: openDrawer, path: $botPath) }
    }

    private func botList(openDrawer: (() -> Void)?, path: Binding<[BotRoute]>) -> some View {
        BotHomeView(openDrawer: openDrawer, open: { path.wrappedValue = [$0] })
            .modifier(TabDrawerButton())
            .navigationDestination(for: BotRoute.self) { route in
                botPage(route)
                    // On screen: from now on its path emptied is the person going back (`narrowed`).
                    .onAppear { narrowed.bots = false }
                    // iPhone Duo open: no inspector on a pushed chat (see `workbenchInSheet`).
                    .environment(\.workbenchInSheet, ThisDevice.isDuo)
            }
    }

    /// The Bot tab where it is wide, as the 会话 tab: the list beside the chat. The first route on
    /// `botPath` is the one picked in the list; what a link pushes from there goes over it.
    private var botSplit: some View {
        NavigationSplitView(columnVisibility: $botColumns) {
            BotHomeView(openDrawer: nil, selection: Binding(get: { botPath.first }, set: { route in botPath = route.map { [$0] } ?? [] }), open: { botPath = [$0] })
                // Widths as the split view's (`split`): a width that follows the fold hangs it. The
                // width measured inside them (`ListWidth`).
                .modifier(ListWidth { rooms.bots.list = $0 })
                .navigationSplitViewColumnWidth(min: 280, ideal: 320, max: 360)
                .modifier(SidebarToggle(system: systemSidebarButton))
                .modifier(BelowFloatingTabBar())
        } detail: {
            DetailPath(path: Binding(get: { Array(botPath.dropFirst()) }, set: { botPath = Array(botPath.prefix(1)) + $0 })) { path in
                NavigationStack(path: path) {
                    Group {
                        if let route = botPath.first {
                            botPage(route).id(route)
                        } else {
                            Text("选一个 Bot 或群聊")
                                .font(.subheadline)
                                .foregroundStyle(Palette.secondary)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .background(Palette.background)
                        }
                    }
                    .navigationDestination(for: BotRoute.self) { route in
                        // Pushed over the picked chat: no inspector on iPhone Duo (see `workbenchInSheet`).
                        botPage(route)
                            .environment(\.workbenchInSheet, ThisDevice.isDuo)
                            .environment(\.splitSidebar, botsForWorkbench)
                    }
                }
            }
            .modifier(PastTheFold())
            .modifier(BelowFloatingTabBar())
            // The list's button where the system's cannot be counted on (`systemSidebarButton`), and
            // room for the workbench.
            .environment(\.splitSidebar, botsForWorkbench)
        }
        .navigationSplitViewStyle(.balanced)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { rooms.bots.split = $0 }
        // As the 会话 tab's (`sessionsSplit`): not folded while the window is narrow out of sight.
        .environment(\.horizontalSizeClass, .regular)
        .dshOnChangeValue(of: botColumns) { _ in listMoved($0, $1, $botList, room: settledRooms.bots) }
    }

    /// The Bot list, as the chats beside it reach it, those pushed over the picked one too.
    private var botsForWorkbench: SplitSidebar {
        SplitSidebar(makeRoom: { makeRoom($botColumns, $botList) }, giveRoomBack: { giveRoomBack($botColumns, $botList) },
                     toggle: systemSidebarButton ? nil : toggleBotList, listBack: botList.back, resized: botList.resized, fit: settledRooms.bots.fit)
    }

    private func toggleBotList() {
        if TabSidebar.foldOffList() {
            withAnimation { botColumns = .all }
            return
        }
        withAnimation { botColumns = botColumns == .detailOnly ? .all : .detailOnly }
    }

    @ViewBuilder
    private func botPage(_ route: BotRoute) -> some View {
        switch route {
        case .bot(let id): BotChatView(botId: id)
        case .room(let id): BotRoomView(roomId: id)
        }
    }

    @ViewBuilder
    private func conversation(openDrawer: (() -> Void)?) -> some View {
        if let selection, let remote = RemoteStore.sessionId(of: selection) {
            RemoteConversationView(sessionId: remote, selection: $selection, openDrawer: openDrawer)
                .id(selection)
        } else if let selection {
            ConversationView(sessionId: selection, selection: $selection, openDrawer: openDrawer, switchWorkspace: { workspace in
                workspaceId = workspace.id
                newConversation(in: workspace)
            })
            .id(selection)
        } else {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Palette.background)
                .toolbar { if let openDrawer { ToolbarItem(placement: .navigationBarLeading) { DrawerButton(action: openDrawer) } } }
        }
    }

    /// `fishpocket://session/<id>` opens the session; `fishpocket://new` a new conversation with the keyboard up,
    /// once the workspaces are known and the launch's own blank conversation is in place.
    private func follow(_ link: DshLink, files: SharedFiles? = nil) async {
        // Taken already (by another window, or found waiting as the app came to the front): nothing to do.
        var shared: ShareInbox.Taken?
        if case .share(let id) = link {
            shared = ShareInbox.take(id)
            if shared == nil { return }
        }
        sheet = nil
        setDrawer(false)
        switch link {
        case .session(let id):
            // A computer's session from the lock screen or a widget, after signing out: nothing to open.
            if RemoteStore.sessionId(of: id) != nil, !app.remote.signedIn { return }
            // A Bot's or a group's Session (the Live Activity and the widgets list every running
            // one): its chat on the Bot page, not the plain conversation.
            if RemoteStore.sessionId(of: id) == nil, let route = await teamRoute(of: id) {
                app.botTeam.openRequest = BotOpenRequest(route: route)
                return
            }
            selection = id
            showInTabs(id)
        case .new(let workspaceId, let preset, let draft):
            guard await engineReady() else {
                if let files { try? FileManager.default.removeItem(at: files.folder) }
                return
            }
            let target = workspaceId.flatMap { id in app.workspaces.first { $0.id == id } } ?? workspace
            if let target { makeCurrent(target) }
            newConversation(in: target, agentPreset: preset, draft: draft, files: files, focus: true)
        case .share:
            if let shared { await receive(shared) }
        case .app(let id):
            MiniAppPresenter.open(id)
        case .miniApps:
            openMiniApps()
        case .web:
            webOpen = true
        case .bot(let id):
            // A cold launch: the team arrives a moment after the engine.
            let deadline = ContinuousClock.now + .seconds(10)
            while app.botTeam.bot(id) == nil, ContinuousClock.now < deadline {
                try? await Task.sleep(for: .milliseconds(100))
            }
            if app.botTeam.bot(id) != nil {
                app.botTeam.openRequest = BotOpenRequest(route: .bot(id))
            } else {
                app.botTeam.openRequest = BotOpenRequest(route: nil)
                app.showToast(String(localized: "找不到这个 Bot 了"), tone: .warning)
            }
        case .bots:
            app.botTeam.openRequest = BotOpenRequest(route: nil)
        case .balance:
            sheet = await balancePage()
        case .call:
            CallCenter.shared.expand()
        }
    }

    /// The Bot chat or group a Session belongs to, nil for one the Bot team does not run.
    /// A cold launch: the team arrives a moment after the engine, so its answer is waited for.
    private func teamRoute(of id: String) async -> BotRoute? {
        let deadline = ContinuousClock.now + .seconds(5)
        while app.botTeam.status == .unknown, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(100))
        }
        return app.botTeam.route(ofSession: id)
    }

    /// Where 查看余额 goes: the Fish Pocket account when signed in to it, else the DeepSeek account
    /// when signed in to that; with neither, Fish Pocket's page (it signs in and sells credits)
    /// when this build has the service.
    private func balancePage() async -> Sheet {
        guard app.fishPocket.available else { return .deepSeekAccount }
        if app.fishPocket.signedIn { return .fishPocket }
        // A cold launch: the account's state arrives a moment after the engine.
        let deadline = ContinuousClock.now + .seconds(3)
        while app.account.view == nil, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(100))
        }
        return app.account.signedIn ? .deepSeekAccount : .fishPocket
    }

    /// What another app shared (the share extension): into the composer of the Bot, the group or
    /// the new conversation picked there, keyboard up, nothing sent.
    private func receive(_ shared: ShareInbox.Taken) async {
        // Usage statistics: where it went, and what kind of thing it was; never what.
        let into = switch shared.target {
        case .newConversation: "new"
        case .bot: "bot"
        case .room: "group"
        case .miniApp: "miniapp"
        }
        Telemetry.record("share.\(into)", ["files": .number(Double(shared.files.count))])
        // Mini App files, in the edition that imports them (the extension offers it nowhere else);
        // otherwise they are files like any other, for a new conversation.
        if case .miniApp = shared.target, MiniAppTransfer.available {
            await MiniAppTransfer.importAndOpen(shared.files, model: app)
            try? FileManager.default.removeItem(at: shared.folder)
            return
        }
        let files = shared.files.isEmpty ? nil : SharedFiles(urls: shared.files, folder: shared.folder)
        if files == nil { try? FileManager.default.removeItem(at: shared.folder) }
        if case .bot(let botId) = shared.target {
            // A cold launch: the team arrives a moment after the engine.
            let deadline = ContinuousClock.now + .seconds(10)
            while app.botTeam.bot(botId) == nil, ContinuousClock.now < deadline {
                try? await Task.sleep(for: .milliseconds(100))
            }
            if let bot = app.botTeam.bot(botId), !bot.sessionId.isEmpty {
                deliver(text: shared.text, files: files, to: bot.sessionId)
                app.botTeam.openRequest = BotOpenRequest(route: .bot(botId))
                return
            }
            app.showToast(String(localized: "找不到这个 Bot 了，内容放进了新对话"), tone: .warning)
        }
        if case .room(let roomId) = shared.target {
            let deadline = ContinuousClock.now + .seconds(10)
            while app.botTeam.room(roomId) == nil, ContinuousClock.now < deadline {
                try? await Task.sleep(for: .milliseconds(100))
            }
            if let room = app.botTeam.room(roomId), !room.sessionId.isEmpty {
                deliver(text: shared.text, files: files, to: room.sessionId)
                app.botTeam.openRequest = BotOpenRequest(route: .room(roomId))
                return
            }
            app.showToast(String(localized: "找不到这个群聊了，内容放进了新对话"), tone: .warning)
        }
        guard await engineReady() else {
            if let files { try? FileManager.default.removeItem(at: files.folder) }
            return
        }
        botOpen = false
        newConversation(in: workspace, draft: shared.text, files: files, focus: true)
    }

    /// Text and files waiting for a session's composer, which takes them when it shows.
    private func deliver(text: String?, files: SharedFiles?, to id: String) {
        if let text { app.pendingDrafts[id] = text }
        if let files { app.pendingFiles[id] = files }
        app.pendingFocus.insert(id)
    }

    /// Until the engine is up to make a conversation: its workspaces known. One asked for as the
    /// app comes up (a link, a share, the Mini Apps bar) waits for them. False, with a word to the
    /// reader, when the engine is not up in time: nothing seen to happen reads as a dead button.
    private func engineReady() async -> Bool {
        let deadline = ContinuousClock.now + .seconds(20)
        while app.workspaces.isEmpty, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(100))
        }
        guard app.workspaces.isEmpty else { return true }
        app.showToast(String(localized: "引擎还没准备好，请稍后再试"), tone: .warning, duration: 5)
        return false
    }

    /// Open a blank conversation in `workspace` (the engine reuses a blank one there).
    /// `quietly`: one the app makes by itself (at launch), which a failure leaves unsaid.
    /// `fillsSplit`: the 会话 tab's split view has nothing selected, and makes one for its place (`splitOpened`).
    private func newConversation(in workspace: Workspace?, agentPreset: String? = nil, draft: String? = nil, files: SharedFiles? = nil, prompt: String? = nil, focus: Bool = false, quietly: Bool = false, fillsSplit: Bool = false) {
        guard let workspace else { return }
        // One the app makes by itself never takes the place of one the person asked for.
        let mark = quietly ? navigationMark : beginNavigation()
        Task {
            app.sessionStarts += 1
            defer { app.sessionStarts -= 1 }
            await startConversation(in: workspace, mark: mark, agentPreset: agentPreset, draft: draft, files: files, prompt: prompt, focus: focus, quietly: quietly, fillsSplit: fillsSplit)
        }
    }

    /// The web's `beginNavigation`: a new conversation asked for from now on is the one to show,
    /// and any still on its way gives way to it.
    private func beginNavigation() -> Int {
        navigationMark += 1
        return navigationMark
    }

    /// `mark`: the navigation this conversation is for (`beginNavigation`).
    private func startConversation(in workspace: Workspace, mark: Int, agentPreset: String? = nil, draft: String? = nil, files: SharedFiles? = nil, prompt: String? = nil, carried: ComposerModel.CarriedDraft? = nil, focus: Bool = false, quietly: Bool = false, fillsSplit: Bool = false) async {
        do {
            // A second ask for the same workspace and preset while one is out joins it
            // (`createSession`): both get the same conversation, and the newer one shows it.
            // One not asked for a preset opens on the mode picked last (`ChatModeSwitch`).
            let preset = agentPreset ?? (ChatModeSwitch.remembersChat ? AgentPresetCatalog.chat : nil)
            let id = try await app.createSession(in: workspace, agentPreset: preset)
            // Gone somewhere else meanwhile, or a newer new conversation asked for: that stands.
            // The session is made all the same (blank, out of the list), and the next 新会话
            // there hands it back.
            guard navigationMark == mark || selection == id else {
                if let files { try? FileManager.default.removeItem(at: files.folder) }
                carried?.discard()
                return
            }
            if let draft { app.pendingDrafts[id] = draft }
            if let carried { app.pendingCarried[id] = carried }
            if let files { app.pendingFiles[id] = files }
            if let prompt { app.pendingPrompts[id] = prompt }
            if focus { app.pendingFocus.insert(id) }
            // iOS 17 drops a push made in the update that brings the new blank conversation into
            // the session list (`createSession` adds it): the path holds the conversation and the
            // list stays on screen, so 新对话 seemed to do nothing. A turn later it is shown.
            if #unavailable(iOS 18) { try? await Task.sleep(for: .milliseconds(30)) }
            selection = id
            // Asked for, the same blank conversation handed back included, it is no longer the split view's own.
            splitOpened = fillsSplit ? id : nil
            // The engine may hand back the blank conversation already selected: shown all the same.
            showInTabs(id)
        }
        catch {
            if let files { try? FileManager.default.removeItem(at: files.folder) }
            carried?.discard()
            // Somewhere else by now, or a newer one asked for: this one is no longer what they want.
            guard navigationMark == mark, !quietly else { return }
            app.showToast(String(localized: "新建会话失败：\(error.localizedDescription)"), tone: .warning, duration: 6)
        }
    }
}

/// The tab bar opened into a sidebar (`sidebarAdaptable`, on an iPad).
@MainActor
private enum TabSidebar {
    /// Before iOS 26 the sidebar lies over the window's leading edge and the tab's page is not
    /// made narrower for it: the 会话 or Bot list, the split view's first column, is under it, and
    /// showing or hiding that column changes nothing in sight. Asked for the list there, the
    /// sidebar folds back into the tab bar, which uncovers it. True when it did.
    static func foldOffList() -> Bool {
        guard #available(iOS 18.0, *) else { return false }
        if #available(iOS 26.0, *) { return false }
        guard let tabs = controller, !tabs.sidebar.isHidden else { return false }
        tabs.sidebar.isHidden = true
        return true
    }

    /// The tab bar controller of the window in front: the one whose button was just tapped.
    private static var controller: UITabBarController? {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        var pending = [(windows.first(where: \.isKeyWindow) ?? windows.first)?.rootViewController].compactMap { $0 }
        while let next = pending.popLast() {
            if let tabs = next as? UITabBarController { return tabs }
            pending.append(contentsOf: next.children)
        }
        return nil
    }
}

/// iOS 18 on an iPhone: the tab bar takes a new appearance (深色 → 浅色) but its buttons and its
/// background keep the old one. The unselected icons were drawn in dark mode's grey over a light
/// page, almost invisible, the badges in dark mode's red, and the bar's background, where a list
/// ran under it (探索), dark; switching tabs did not bring it back, only a new launch. The bar
/// itself has the new appearance, nothing overrides its subviews' (seen in the debugger): UIKit
/// does not pass the change on to them. Changing the bar's own once more does, so after each
/// change, where they still differ, it is set to the other appearance and back, at once, which
/// draws nothing in between. iOS 26 and the iPad are not affected; iOS 17 has no `Tab`.
private struct TabBarAppearanceFollower: UIViewRepresentable {
    func makeUIView(context: Context) -> Follower { Follower() }
    func updateUIView(_ view: Follower, context: Context) {}

    final class Follower: UIView {
        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            guard #unavailable(iOS 26.0), UIDevice.current.userInterfaceIdiom == .phone else { return }
            // iOS 16：registerForTraitChanges 是 iOS 17 API，16 上跳过（外观跟随降级）。
            if #available(iOS 17.0, *) {
                registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: Follower, _: UITraitCollection) in
                    // After UIKit and SwiftUI are done with the change, and once more a moment later
                    // for a bar SwiftUI updates after that.
                    DispatchQueue.main.async { view.refresh() }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { view.refresh() }
                }
            }
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("not used from a nib") }

        private var bar: UITabBar? { tabBarController(in: window)?.tabBar }

        private func refresh() {
            guard let bar, bar.overrideUserInterfaceStyle == .unspecified else { return }
            let style = bar.traitCollection.userInterfaceStyle
            guard bar.subviews.contains(where: { $0.traitCollection.userInterfaceStyle != style }) else { return }
            bar.overrideUserInterfaceStyle = style == .dark ? .light : .dark
            bar.layoutIfNeeded()
            bar.overrideUserInterfaceStyle = .unspecified
            bar.layoutIfNeeded()
        }
    }
}

/// From iOS 26 the tab bar is glass, and what is drawn on it takes the appearance of the page under
/// it, not the app's: in dark mode over a light page (a pinned Mini App on white, a photo scrolled
/// under the bar) the glass turns light, and its unselected items, drawn in the label colour, turn
/// black. The selected one is drawn in the tint, and SwiftUI gives the tab view the accent resolved
/// for the app's appearance (on the view it hosts the tab bar controller's in): dark mode's ink,
/// near white, stayed on the light glass, nothing to read (light mode over a dark page the same, near
/// black on dark glass). Seen on iOS 26 on the iPhone's bar at the bottom and the iPad's floating at
/// the top, whose items take the glass's appearance as their own. The accent as the asset catalog
/// has it holds both inks and is resolved in the traits of the view it is drawn in, so the tab bar
/// controller's view, and the tab bar in it, get that instead, again each time something sets the
/// resolved ink on them; inside, the tab bar, the iPad's floating one and its sidebar take it from
/// there. Only the ink is put back: a tint given on purpose stays. In the app's own appearance it is
/// the same ink as before. Before iOS 26 the bar is opaque and has the app's appearance.
private struct TabBarInkTint: UIViewRepresentable {
    func makeUIView(context: Context) -> Keeper { Keeper() }
    func updateUIView(_ view: Keeper, context: Context) { view.attach() }

    final class Keeper: UIView {
        private weak var controller: UITabBarController?
        private var watches: [NSKeyValueObservation] = []

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("not used from a nib") }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            // The tab view's controller is set up after this view is in the window.
            DispatchQueue.main.async { [weak self] in self?.attach() }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            attach()
        }

        /// Watches the tint of the tab bar controller's view and its tab bar, those of another tab
        /// view if this one has made a new one.
        func attach() {
            guard #available(iOS 26.0, *), let tabs = tabBarController(in: window), tabs !== controller else { return }
            controller = tabs
            watches = [tabs.view, tabs.tabBar].compactMap { $0 }.map { view in
                view.observe(\.tintColor, options: [.initial]) { view, _ in
                    MainActor.assumeIsolated { Ink.unresolve(view) }
                }
            }
        }
    }
}

/// The tab bar's sidebar (an iPad) fills the row the keyboard focus is on with the accent colour,
/// as a hardware keyboard or a trackpad brings about, and draws on it in colours meant for a mid
/// colour like the system's blue. The accent is the ink, near white or near black: iPadOS 27 draws
/// the selected row's title, icon and count white, a white capsule with nothing to read in dark mode;
/// iPadOS 26 draws a row the focus passes over in the label colour, black on black in light mode,
/// white on white in dark mode. Where the sidebar fills a row with the ink, it is a mid grey instead
/// (the same in both appearances, which white and black both read on); the rest is the system's.
/// SwiftUI has no say in the sidebar's rows, so this stands in for its delegate, passes it
/// everything, and only sets the fill.
///
/// The sidebar does not ask its delegate again when a row's state changes (selected, focused):
/// it applies the configuration it last got to the new state. So what is set is the same in every
/// state, and only turns the ink into grey; colours set for the state at hand stayed on the row
/// after it moved on (the title of a row no longer selected went dark on the dark sidebar).
///
/// The simulator gives the sidebar no focus. Check it on an iPad with a keyboard, in both
/// appearances: open the sidebar, select a row, press the arrow keys.
@available(iOS 18.0, *)
private struct SidebarFocusFill: UIViewRepresentable {
    func makeUIView(context: Context) -> Installer { Installer() }
    func updateUIView(_ view: Installer, context: Context) { view.install() }

    final class Installer: UIView {
        private let rows = Rows()

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("not used from a nib") }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            // The tab view's controller is set up after this view is in the window.
            DispatchQueue.main.async { [weak self] in self?.install() }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            install()
        }

        /// In front of SwiftUI's delegate, again if SwiftUI has set its own since. The rows the
        /// sidebar has already made are made again, through it.
        func install() {
            guard let tabs = tabBarController(in: window), let current = tabs.sidebar.delegate, current !== rows else { return }
            rows.inner = current
            tabs.sidebar.delegate = rows
            for tab in tabs.tabs { tabs.sidebar.reconfigureItem(for: tab) }
        }
    }

    /// The sidebar's delegate: SwiftUI's, with the rows' fill added.
    final class Rows: NSObject, UITabBarController.Sidebar.Delegate {
        /// SwiftUI's delegate. Everything this one does not answer goes to it.
        weak var inner: UITabBarController.Sidebar.Delegate?

        override func responds(to selector: Selector!) -> Bool {
            super.responds(to: selector) || inner?.responds(to: selector) == true
        }

        override func forwardingTarget(for selector: Selector!) -> Any? {
            inner?.responds(to: selector) == true ? inner : super.forwardingTarget(for: selector)
        }

        /// A row the sidebar makes. Asked again only when a tab changes (`update`), not when the
        /// row's state does, so the fill goes in here as well.
        func tabBarController(_ tabBarController: UITabBarController, sidebar: UITabBarController.Sidebar, itemFor request: UITabSidebarItem.Request) -> UITabSidebarItem {
            let item = inner?.tabBarController?(tabBarController, sidebar: sidebar, itemFor: request) ?? UITabSidebarItem(request: request)
            Self.fillGrey(item)
            return item
        }

        func tabBarController(_ tabBarController: UITabBarController, sidebar: UITabBarController.Sidebar, update item: UITabSidebarItem) {
            inner?.tabBarController?(tabBarController, sidebar: sidebar, update: item)
            Self.fillGrey(item)
        }

        private static func fillGrey(_ item: UITabSidebarItem) {
            var background = item.backgroundConfiguration
            background.backgroundColorTransformer = fill
            item.backgroundConfiguration = background
        }

        /// The ink, as the sidebar fills a row with it, made grey; any other colour as it is. The
        /// sidebar hands over its tint already resolved, so the ink is told apart by its value.
        private static let fill = UIConfigurationColorTransformer { color in
            UIColor { traits in
                let resolved = color.resolvedColor(with: traits)
                return Ink.isOne(resolved) ? grey : resolved
            }
        }

        /// #767676: white reads on it at 4.54:1 and black at 4.62:1, both past the 4.5 that text needs.
        private static let grey = UIColor(red: 0x76 / 255.0, green: 0x76 / 255.0, blue: 0x76 / 255.0, alpha: 1)
    }
}

/// The tab bar controller of `window`. The tab view's controller is beside the views that look for
/// it (in its background), not above them.
private func tabBarController(in window: UIWindow?) -> UITabBarController? {
    var pending = [window?.rootViewController].compactMap { $0 }
    while let next = pending.popLast() {
        if let tabs = next as? UITabBarController { return tabs }
        pending.append(contentsOf: next.children)
    }
    return nil
}

/// The accent, the ink: near black in light mode, near white in dark mode. UIKit and SwiftUI hand it
/// over resolved, one ink or the other, so it is told apart by its value.
private enum Ink {
    /// As the asset catalog has it: both inks, resolved where it is drawn.
    static let accent = UIColor(named: "AccentColor")

    private static let light = UITraitCollection(userInterfaceStyle: .light)
    private static let dark = UITraitCollection(userInterfaceStyle: .dark)
    private static let inks = [light, dark].compactMap { accent?.resolvedColor(with: $0) }

    /// One of the two inks, resolved already.
    static func isOne(_ color: UIColor) -> Bool {
        inks.contains { same(color, $0) }
    }

    /// The view's tint, where it is an ink resolved already, made the accent again
    /// (`TabBarInkTint`). The accent itself is left as it is: it resolves to one ink or the other as
    /// well, but differently in each appearance.
    static func unresolve(_ view: UIView) {
        guard let accent, let tint = view.tintColor,
              same(tint.resolvedColor(with: light), tint.resolvedColor(with: dark)), isOne(tint) else { return }
        view.tintColor = accent
    }

    private static func same(_ color: UIColor, _ other: UIColor) -> Bool {
        var a: (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        var b = a
        guard color.getRed(&a.0, green: &a.1, blue: &a.2, alpha: &a.3),
              other.getRed(&b.0, green: &b.1, blue: &b.2, alpha: &b.3) else { return false }
        let near = { (x: CGFloat, y: CGFloat) in abs(x - y) < 0.5 / 255 }
        return near(a.0, b.0) && near(a.1, b.1) && near(a.2, b.2) && near(a.3, b.3)
    }
}

/// On the sidebar column: the system's sidebar button, kept or removed (`systemSidebarButton`).
private struct SidebarToggle: ViewModifier {
    let system: Bool

    func body(content: Content) -> some View {
        if system {
            content
        } else if #available(iOS 17.0, *) {
            content.toolbar(removing: .sidebarToggle)
        } else {
            content
        }
    }
}

/// iPadOS 18 floats the tab bar at the top of the window, over the bars below it. A bar the
/// width of the window keeps its items clear of it (it grows, and its title goes to a second row);
/// the bars of a split view's columns do not: the conversation's title, centred in its column, sat
/// under the tab bar (a new conversation's model picker could not be read or tapped), and so did
/// the buttons near it. While the tab bar is there, the 会话 and Bot tabs' split views start under it.
/// From iOS 26 the system does this itself, but loses it when the sidebar folds back into the tab
/// bar; on iOS 27 it also has two ways of doing it and has to be kept to one (`SplitBelowTabBar`).
/// A phone's tab bar is at the bottom.
private struct BelowFloatingTabBar: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *), UIDevice.current.userInterfaceIdiom == .pad {
            content.background(SplitBelowTabBar())
        } else {
            content
        }
    }
}

/// The split view's bars are UIKit's, laid out from its safe area: what SwiftUI insets or pads
/// inside a column does not move them. So before iOS 26 the split view controller's own safe area
/// is pushed down by one bar, and back up once the tab bar is away (turned into the sidebar, or
/// hidden). It is in both columns: the sidebar can take the tab bar's place without the
/// conversation's column changing size, and then the list is what goes or comes back.
///
/// iOS 27 keeps the bars clear by itself, but not the same way each time (seen on iPadOS 27.2;
/// 26.4 does not do this). A tab shown for the first time has the tab bar's height in its page's
/// safe area, and the split view starts below the bar. Shown again, the page's safe area is the
/// window's, the split view starts under the tab bar, and its columns' bars are moved down
/// instead. The first turns into the second piecemeal: the split view moves its bars down as soon
/// as its own layout changes (the list hidden, a sheet with the keyboard up) while the page still
/// keeps it below the tab bar, and both title rows stand a row too low until the tab is left and
/// come back to. So a page found the first way is made to work its safe area out again, which
/// takes it to the second at once, where it stays.
///
/// The second way is lost when the sidebar folds back into the tab bar (upright, where it lies
/// over the page; seen on iPadOS 27.2, and 26.4 ends up the same): the columns' bars are not
/// moved down again and stay under the tab bar until the list is hidden and shown. A tab picked
/// in that sidebar and shown for the first time comes up the same. A column found there has its
/// page work its safe area out again too, which moves the bars back down.
///
/// iPadOS 26 floats the list's column as a panel that starts below the tab bar, and gives it the
/// tab bar's height in its safe area as well: the list's title stood a row below the
/// conversation's. That room is taken off the column again (`unpad`).
@available(iOS 18.0, *)
private struct SplitBelowTabBar: UIViewRepresentable {
    func makeUIView(context: Context) -> Adjuster { Adjuster() }
    func updateUIView(_ view: Adjuster, context: Context) { view.setNeedsLayout() }

    final class Adjuster: UIView {
        /// The page was asked once since this view came into the window: asked again while the
        /// answer stays the same, laying out would never end.
        private var settled = false
        /// The page is about to be asked for a column under the tab bar, and the times in a row
        /// it was asked to no effect: it is not asked for ever.
        private var asking = false
        private var asked = 0

        override func didMoveToWindow() {
            super.didMoveToWindow()
            settled = false
            asked = 0
            adjust()
            // Shown or hidden with the sidebar: what it says is settled once that has happened.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.adjust() }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            adjust()
        }

        /// Before iOS 26 the sidebar lies over an upright page, and nothing here is laid out as it
        /// opens or folds back; a trait does change with it (not a public one). Without this the
        /// room for the tab bar was taken away by a layout that came while the sidebar was open
        /// (the app going to the background makes one) and not given back when the tab bar
        /// returned. Not at once: sideways the list's column goes and comes back with the
        /// sidebar, which lays this out anyway, and room made before that leaves the list's
        /// buttons a few points off.
        override func traitCollectionDidChange(_ previous: UITraitCollection?) {
            super.traitCollectionDidChange(previous)
            if #available(iOS 26.0, *) { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.adjust() }
        }

        private func adjust() {
            var split: UISplitViewController?
            var tabs: UITabBarController?
            var responder: UIResponder? = self
            while let next = responder {
                if split == nil, let found = next as? UISplitViewController { split = found }
                if let found = next as? UITabBarController { tabs = found; break }
                responder = next.next
            }
            guard let split, let tabs else { return }
            if #available(iOS 26.0, *) {
                var page: UIViewController = split
                while let parent = page.parent, parent !== tabs { page = parent }
                guard page.parent === tabs else { return }
                if #available(iOS 27.0, *) { settle(page, in: tabs) }
                unpad(split)
                uncover(split, on: page, in: tabs)
                return
            }
            let floating = !tabs.isTabBarHidden && tabs.sidebar.isHidden
                && tabs.traitCollection.horizontalSizeClass == .regular
            let top: CGFloat = floating ? 50 : 0
            if split.additionalSafeAreaInsets.top != top { split.additionalSafeAreaInsets.top = top }
        }

        /// The tab's page, when its safe area still holds the tab bar's height, works it out again.
        private func settle(_ page: UIViewController, in tabs: UITabBarController) {
            guard !settled, page.view.safeAreaInsets.top > tabs.view.safeAreaInsets.top else { return }
            settled = true
            ask(page)
        }

        /// This view's column, found under the tab bar, has the page work its safe area out again.
        /// Not at once: asked while the sidebar is still folding, the page answers the same, and
        /// often the first time after that too. So it is asked a moment later, and again while the
        /// column is still there.
        private func uncover(_ split: UISplitViewController, on page: UIViewController, in tabs: UITabBarController) {
            guard !asking, asked < 20, covered(split, on: page, in: tabs) else { return }
            asking = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                guard let self else { return }
                // `asking` is still set: the layout this starts does not ask for another.
                if self.covered(split, on: page, in: tabs) { self.ask(page) }
                self.asking = false
                self.asked = self.covered(split, on: page, in: tabs) ? self.asked + 1 : 0
                self.uncover(split, on: page, in: tabs)
            }
        }

        /// The tab bar floats over this view's column: its height is neither in the page's safe
        /// area nor in the column's own, and the column does not start below the bar anyway.
        private func covered(_ split: UISplitViewController, on page: UIViewController, in tabs: UITabBarController) -> Bool {
            guard window != nil, !tabs.isTabBarHidden, tabs.sidebar.isHidden, tabs.traitCollection.horizontalSizeClass == .regular,
                  page.view.safeAreaInsets.top <= tabs.view.safeAreaInsets.top,
                  let column = split.children.first(where: { isDescendant(of: $0.view) }), !clear(column, in: split) else { return false }
            return column.view.safeAreaInsets.top <= split.view.safeAreaInsets.top
        }

        /// iPadOS 26 floats the list's column as a panel that starts below the tab bar, and still
        /// gives it the tab bar's height in its safe area: the list's title stood a row below the
        /// conversation's, under an empty band (seen on iPadOS 26.5, upright and sideways; iPadOS
        /// 27's list is not a panel and starts under the tab bar like the conversation). A column
        /// that starts where the other columns' bars start, or below, needs no room at its top, so
        /// what it was given is taken away; and given back once the column starts above that again.
        private func unpad(_ split: UISplitViewController) {
            guard window != nil, let column = split.children.first(where: { isDescendant(of: $0.view) }) else { return }
            let inset = column.additionalSafeAreaInsets.top
            if clear(column, in: split) {
                let room = column.view.safeAreaInsets.top
                if room > 0 { column.additionalSafeAreaInsets.top = inset - room }
            } else if inset < 0 {
                column.additionalSafeAreaInsets.top = 0
            }
        }

        /// The column starts no higher than where another column's bars were moved down to, below
        /// the tab bar: it is clear of the tab bar already. Only a column whose bars were moved down
        /// tells where that is (one whose bars are under the tab bar, or that starts below it, does
        /// not), so with none such, or alone in the split view, the column is not clear.
        private func clear(_ column: UIViewController, in split: UISplitViewController) -> Bool {
            let floor = split.view.safeAreaInsets.top
            let bars = split.children
                .filter { $0 !== column && $0.viewIfLoaded?.window != nil && $0.view.safeAreaInsets.top > floor }
                .map { $0.view.convert(CGPoint.zero, to: nil).y + $0.view.safeAreaInsets.top }
                .min()
            guard let bars else { return false }
            return column.view.convert(CGPoint.zero, to: nil).y >= bars - 0.5
        }

        /// A safe area changed and put back is what makes a page work its own out again.
        private func ask(_ page: UIViewController) {
            page.additionalSafeAreaInsets.top += 1
            page.view.layoutIfNeeded()
            page.additionalSafeAreaInsets.top -= 1
            page.view.layoutIfNeeded()
        }
    }
}

/// The path of a navigation stack in a split view's detail, handed over once the stack is on
/// screen. Before iOS 18 a stack that first shows there with pages already on its path never
/// finishes that update: the main thread turns inside SwiftUI for good. The app froze as it
/// launched back onto a Bot's chat (and at every launch after), and when a Bot's chat was opened
/// from a conversation (a toast, something shared to a Bot); a window grown wide with a chat
/// open, or a big iPhone turned sideways with one pushed over another, makes a stack the same
/// way. So the stack shows with nothing pushed and takes its pages a moment later, unanimated:
/// they are there as they would have been. From iOS 18 the path is passed as it is.
private struct DetailPath<Route: Hashable, Content: View>: View {
    @Binding var path: [Route]
    @ViewBuilder let content: (Binding<[Route]>) -> Content
    @State private var shown = false

    var body: some View {
        if #available(iOS 18.0, *) {
            content($path)
        } else {
            // Nothing is written back before then: the pages waiting on `path` are not lost.
            content(Binding(get: { shown ? path : [] }, set: { if shown { path = $0 } }))
                .task {
                    var quiet = Transaction()
                    quiet.disablesAnimations = true
                    withTransaction(quiet) { shown = true }
                }
        }
    }
}

/// The 会话 and Bot tabs' stacks as the window narrows (`MainView.settle`): which of them were made
/// again with a page pushed, a conversation or a chat, that has not shown since. iPadOS 26 and later
/// empty the path of a stack made for the narrow width before its page shows: wide, then narrow again,
/// what was open went back to its list. Not the person, who cannot go back from a page not yet on screen.
private struct NarrowedStacks {
    var sessions = false
    var bots = false
}

/// What the launch waits on (`MainView.launched`): the workspaces, and whether the list is read.
private struct LaunchInputs: Equatable {
    let workspaces: [String]
    let listRead: Bool
}

/// A split view's list as the workbench beside the conversation borrows its room (`WorkbenchRoom`).
private struct LentList {
    /// Put away for the workbench, not by the user: it comes back once the workbench no longer
    /// needs the room (`MainView.giveRoomBack`).
    var lent = false
    /// Being brought back by the app just now: not the user bringing it back (`MainView.listMoved`).
    var returning = false
    /// The times the user brought it back where the workbench needed its room (`SplitSidebar.listBack`).
    var back = 0
    /// The times the system brought it back as the window was resized (`SplitSidebar.resized`).
    var resized = 0
}

/// What each split view has for the workbench beside its conversation (`WorkbenchRoom`).
private struct SplitRooms: Equatable {
    var sessions = WorkbenchRoom()
    var bots = WorkbenchRoom()
}

/// On a split view's list: its width as it is on screen (`WorkbenchRoom.list`). Out of sight it is
/// not measured again, so a width outside the column's own (280 to 360,
/// `navigationSplitViewColumnWidth`) is one in passing and not taken: as the split view is built
/// the list passes through a narrower one, and on iPadOS 18 through the whole split view's width,
/// which then stayed once the list made way, as if the list took all the room.
///
/// Inside `navigationSplitViewColumnWidth`, never outside: put around it, it kept the widths from
/// the split view, which then chose its own (on an iPhone Duo half open, the list out to the fold).
private struct ListWidth: ViewModifier {
    let measured: (CGFloat) -> Void

    func body(content: Content) -> some View {
        content.onGeometryChange(for: CGFloat.self) { $0.size.width } action: { if (280...360).contains($0) { measured($0) } }
    }
}

/// iPhone Duo held partly open like a book, the sidebar on the near page: the column beside
/// it starts on the far page, so nothing in it is read across the fold. A column the fold
/// cuts down the middle (the sidebar is away) stays whole: half a display would be left empty.
private struct PastTheFold: ViewModifier {
    @State private var inset: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .padding(.leading, inset)
            // The width the column gives, whatever the content asks for: measured on content that
            // grows with the inset, the fold moves with it and the inset never settles (a group
            // chat with history, half open).
            .frame(minWidth: 0, maxWidth: .infinity)
            .background(Palette.background)
            .onGeometryChange(for: CGFloat.self) { proxy in
                guard let fold = proxy.fold, fold.height > fold.width, fold.midX < proxy.size.width / 2 else { return 0 }
                return max(0, fold.maxX)
            } action: { LayoutLoopGuard.tick("PastTheFold.inset"); inset = $0 }
    }
}

/// Opens the drawer over the tab bar (`MainView.drawerShell`). One for the window, made once: its
/// pages are handed this rather than a closure, which would be new at each redraw of the shell
/// and redraw them all with it.
final class TabDrawer {
    var open: () -> Void = {}
}

extension EnvironmentValues {
    /// The drawer, where the window has one over its tab bar; nil elsewhere.
    @Entry var tabDrawer: TabDrawer?
}

/// The drawer's button at the leading end of a tab's first page, where there is a drawer.
struct TabDrawerButton: ViewModifier {
    @Environment(\.tabDrawer) private var drawer

    func body(content: Content) -> some View {
        content.toolbar {
            if let drawer {
                ToolbarItem(placement: .navigationBarLeading) { DrawerButton { drawer.open() } }
            }
        }
    }
}

/// A navigation stack with a close button, for a list presented on its own.
struct SheetStack<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack { content.closeButton(dismiss) }
    }
}

/// A leftward swipe over the open drawer, reported as it follows the finger. It begins only for
/// a swipe that sets off sideways, to the left, from a point `accepts`: a scroll of the session
/// list never starts it, so nothing here runs while the list scrolls. On the root view, as
/// `DrawerEdgePan` is: pages presented above keep their own gestures.
private struct DrawerClosePan: UIViewRepresentable {
    let enabled: Bool
    /// Whether a swipe that started here (in the window) may close the drawer.
    let accepts: (CGPoint) -> Bool
    let changed: (CGFloat) -> Void
    /// The finger's speed, in points a second, as it let go; nil when the swipe was cancelled.
    let ended: (CGFloat?) -> Void

    func makeUIView(context: Context) -> Catcher { Catcher() }

    func updateUIView(_ view: Catcher, context: Context) {
        view.enabled = enabled
        view.accepts = accepts
        view.changed = changed
        view.ended = ended
    }

    final class Catcher: UIView, UIGestureRecognizerDelegate {
        var enabled = false
        var accepts: (CGPoint) -> Bool = { _ in true }
        var changed: (CGFloat) -> Void = { _ in }
        var ended: (CGFloat?) -> Void = { _ in }
        private lazy var recognizer: UIPanGestureRecognizer = {
            let recognizer = UIPanGestureRecognizer(target: self, action: #selector(panned))
            recognizer.maximumNumberOfTouches = 1
            recognizer.delegate = self
            return recognizer
        }()

        override func didMoveToWindow() {
            recognizer.view?.removeGestureRecognizer(recognizer)
            window?.rootViewController?.view.addGestureRecognizer(recognizer)
        }

        override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard enabled, let view = recognizer.view else { return false }
            let velocity = recognizer.velocity(in: view)
            guard velocity.x < 0, abs(velocity.x) > abs(velocity.y) else { return false }
            let now = recognizer.location(in: view), moved = recognizer.translation(in: view)
            return accepts(CGPoint(x: now.x - moved.x, y: now.y - moved.y))
        }

        /// The list under the finger keeps its own pan; everything else gives way once this one begins.
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            other.view is UIScrollView
        }

        @objc private func panned(_ recognizer: UIPanGestureRecognizer) {
            let translation = recognizer.translation(in: recognizer.view).x
            switch recognizer.state {
            case .began, .changed: changed(translation)
            case .ended: ended(recognizer.velocity(in: recognizer.view).x)
            default: ended(nil)
            }
        }
    }
}

/// The page with the drawer beside it, pushed aside as the drawer comes out (`MainView.drawerShell`).
/// A swipe moves only what is here: the page and the drawer are made by `MainView` and stay as they
/// are while the finger moves, so each step of it moves two views and dims one. Made over again on
/// every step, as when this was part of `MainView`, the drawer's list of sessions made the swipe stutter.
private struct DrawerSlide<Page: View, Drawer: View>: View {
    let on: Bool
    @Binding var open: Bool
    let rowFrames: DrawerRowFrames
    let page: Page
    let drawer: Drawer
    /// How far the finger has moved the drawer from where it rests: rightward while opening,
    /// leftward while closing.
    @State private var drag: CGFloat = 0
    /// The tick as a swipe has opened or closed the drawer. Made ready as the finger takes the
    /// drawer, so it does not start up as the drawer arrives.
    @State private var feedback = UISelectionFeedbackGenerator()
    /// Counts swipes and springs: a spring's tick is given only if nothing took the drawer since.
    @State private var swipe = 0

    var body: some View {
        GeometryReader { geometry in
            let width = min(326, geometry.size.width - 64)
            // Closed, the drawer has to clear the leading safe area too: in landscape that strip
            // (the camera's side) is on screen, and the drawer's edge would show in it.
            let travel = width + geometry.safeAreaInsets.leading
            let progress = on ? min(1, max(0, (open ? 1 : 0) + drag / width)) : 0
            ZStack(alignment: .leading) {
                // Pushed aside by the drawer, tab bar and all, rather than covered: the page moves
                // with it, its edge at the drawer's. Not on iPhone Duo folded: there the system keeps
                // the tab bar in a column at the screen's trailing edge, which stays where it is as the
                // page moves, and the page slid in under it. There the drawer covers the page.
                page
                    .offset(x: ThisDevice.isDuo ? 0 : progress * width)
                    .accessibilityHidden(on && open)
                if on {
                    Palette.scrim
                        .opacity(progress)
                        .ignoresSafeArea()
                        .allowsHitTesting(progress > 0)
                        .onTapGesture { withAnimation(.spring(response: 0.35, dampingFraction: 1)) { open = false } }
                        .accessibilityLabel("关闭侧边栏")
                        .accessibilityAddTraits(.isButton)
                        .accessibilityHidden(!open)
                    // The hairline keeps the drawer's edge apart from the dimmed page beside it: in
                    // dark mode both are near black.
                    drawer
                        .frame(width: width)
                        .overlay(alignment: .trailing) {
                            Rectangle()
                                .fill(Color(uiColor: .separator))
                                .frame(width: 0.5)
                                .ignoresSafeArea()
                        }
                        .offset(x: (progress - 1) * travel)
                        .accessibilityHidden(!open)
                }
            }
            .background {
                DrawerEdgePan(enabled: on && !open) { translation in
                    if drag == 0 {
                        dismissKeyboard()
                        taken()
                    }
                    drag = max(0, translation)
                } ended: { velocity in
                    settle(velocity: velocity, width: width)
                }
            }
            // A leftward swipe closes, from the dimmed side or anywhere in the drawer but a session
            // row (there it reveals the row's actions). It follows the finger and settles by distance
            // or speed. A recogniser that only begins sideways, not a drag gesture on this view: that
            // one ran through every scroll of the session list, and redrew this view as each began and ended.
            .background {
                DrawerClosePan(enabled: on && open) { start in
                    start.x > width || !rowFrames.hasRow(atY: start.y)
                } changed: { translation in
                    if drag == 0 { taken() }
                    drag = min(0, translation)
                } ended: { velocity in
                    settle(velocity: velocity, width: width)
                }
            }
        }
        .dshOnChangeValue(of: on) { on in if !on { drag = 0 } }
        // The first `prepare` a launch makes sets the system's selection feedback up, loading what it
        // needs then and there: tens of milliseconds on the main thread, which fell on the first
        // swipe's first frames (Instruments, on the phone). Made once launch has settled instead.
        .task {
            try? await Task.sleep(for: .seconds(2))
            feedback.prepare()
        }
    }

    /// The finger has taken the drawer: a spring still on its way no longer ticks, and the tick
    /// for this swipe is made ready.
    private func taken() {
        swipe &+= 1
        feedback.prepare()
    }

    /// Let go: open or closed by where the swipe would come to rest, back where it was when it was
    /// cancelled. The spring sets off at the finger's speed, so the drawer does not lurch or stall
    /// as the finger leaves it.
    ///
    /// Opened or closed, it ticks on the way, half of what was left behind it (`tickDelay`):
    /// as the finger let go, the tick fell on the spring's first frame and made any unevenness there
    /// feel stronger; at the spring's end it came well after the drawer looked there.
    private func settle(velocity: CGFloat?, width: CGFloat) {
        guard drag != 0 else { return }
        guard let velocity else {
            withAnimation(.spring(response: 0.35, dampingFraction: 1)) { drag = 0 }
            return
        }
        let toOpen = open ? drag + velocity * 0.2 > -width / 2 : drag + velocity * 0.2 > width / 2
        // The spring takes its speed as a share of the way left. No more than it can take without
        // going past the end (a critically damped spring overshoots beyond 2π over its duration):
        // the drawer would come away from the screen's edge. Not backwards either.
        let at = min(width, max(0, (open ? width : 0) + drag))
        let left = (toOpen ? width : 0) - at
        let speed = abs(left) < 1 ? 0 : min(max(0, velocity / left), 2 * .pi / 0.35)
        swipe &+= 1
        if toOpen != open {
            let mine = swipe
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.tickDelay(speed: speed)) {
                if mine == swipe { feedback.selectionChanged() }
            }
        }
        withAnimation(.interpolatingSpring(mass: 1, stiffness: 322.27, damping: 35.9, initialVelocity: speed)) {
            open = toOpen
            drag = 0
        }
    }

    /// When the spring has taken the drawer half the way it had left. The drawer's spring
    /// has no bounce, so it is critically damped: the share covered by time t is
    /// 1 − (1 + (ω − v)·t)·e^(−ω·t), with ω = 2π / duration and v its starting speed (as a share of the
    /// way per second). About 0.09 s from a standstill, 0.04 s at the fastest it starts.
    private static func tickDelay(speed: Double) -> TimeInterval {
        let omega = 2 * .pi / 0.35
        var t = 0.0
        while t < 0.35, 1 - (1 + (omega - speed) * t) * exp(-omega * t) < 0.5 { t += 0.002 }
        return t
    }
}


/// A swipe from the screen's left edge, reported as it follows the finger. On the root view:
/// sheets above it keep their own edges.
private struct DrawerEdgePan: UIViewRepresentable {
    let enabled: Bool
    let changed: (CGFloat) -> Void
    /// The finger's speed, in points a second, as it let go; nil when the swipe was cancelled.
    let ended: (CGFloat?) -> Void

    func makeUIView(context: Context) -> Catcher { Catcher() }

    func updateUIView(_ view: Catcher, context: Context) {
        view.enabled = enabled
        view.changed = changed
        view.ended = ended
    }

    final class Catcher: UIView, UIGestureRecognizerDelegate {
        var enabled = true
        var changed: (CGFloat) -> Void = { _ in }
        var ended: (CGFloat?) -> Void = { _ in }
        private lazy var recognizer: UIScreenEdgePanGestureRecognizer = {
            let recognizer = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(panned))
            recognizer.edges = .left
            recognizer.delegate = self
            return recognizer
        }()

        override func didMoveToWindow() {
            recognizer.view?.removeGestureRecognizer(recognizer)
            window?.rootViewController?.view.addGestureRecognizer(recognizer)
        }

        /// Not over a pushed page: there the edge is the way back, and the drawer is one more back away.
        override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            enabled && !Self.pagePushed(in: window)
        }

        /// A sideways list (Mini Apps on 活动, the browsers' cards) waits to see whether a touch at the
        /// edge is this swipe: it starts there only if this one does not.
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other.view is UIScrollView && other is UIPanGestureRecognizer
        }

        /// Whether the stack in front, the tab bar's tab's where there is one, has a page over its first.
        private static func pagePushed(in window: UIWindow?) -> Bool {
            guard let root = window?.rootViewController else { return false }
            let front = tabBarController(in: root)?.selectedViewController ?? root
            return stacks(in: front).contains { $0.viewControllers.count > 1 }
        }

        private static func tabBarController(in controller: UIViewController) -> UITabBarController? {
            if let tabs = controller as? UITabBarController { return tabs }
            for child in controller.children {
                if let tabs = tabBarController(in: child) { return tabs }
            }
            return nil
        }

        /// The navigation controllers on screen under `controller`.
        private static func stacks(in controller: UIViewController) -> [UINavigationController] {
            var found: [UINavigationController] = []
            if let stack = controller as? UINavigationController, stack.viewIfLoaded?.window != nil { found.append(stack) }
            for child in controller.children { found += stacks(in: child) }
            return found
        }

        @objc private func panned(_ recognizer: UIScreenEdgePanGestureRecognizer) {
            let translation = recognizer.translation(in: recognizer.view).x
            switch recognizer.state {
            case .began, .changed: changed(translation)
            case .ended: ended(recognizer.velocity(in: recognizer.view).x)
            default: ended(nil)
            }
        }
    }
}

/// The numbers on the tab bar's 会话 and Bot tabs.
struct HomeBadges: Equatable {
    var waiting = 0
    var botPending = 0
}

/// Counts the tab bar's badges and hands `MainView` the numbers, which change far less often than
/// what they are counted from.
private struct HomeBadgeCounter: View {
    @EnvironmentObject private var app: AppModel
    @Binding var badges: HomeBadges

    var body: some View {
        Color.clear.dshOnChangeInitial(of: HomeBadges(waiting: waitingCount, botPending: botPendingCount)) { counts in
            badges = counts
        }
    }

    /// What the 会话 tab's list shows waiting on the user: this phone's conversations and those on
    /// the computers. The Bots' and the groups' sessions are left out, as the list leaves them out:
    /// they count on the Bot tab.
    private var waitingCount: Int {
        let team = app.botTeam
        let teamSessions = team.teamSessionIds
        let local = app.sessions.keys.filter { id in
            app.isWaiting(id) && !app.isArchived(id) && !teamSessions.contains(id) && !MiniAppAgent.shared.isMiniAppSession(id)
                && (team.teamWorkspaceId == nil || app.workspace(of: id)?.id != team.teamWorkspaceId)
        }
        let remote = app.remote.signedIn ? app.remote.listed().filter { $0.deviceOnline && $0.waiting }.count : 0
        return local.count + remote
    }

    /// What the Bots wait on the user for, on the Bot tab: each Bot's, and each group that stopped
    /// for the user (work handed within it paused, or members going back and forth without end).
    private var botPendingCount: Int {
        let team = app.botTeam
        return team.bots.reduce(0) { $0 + team.pendingCount(of: $1) } + team.rooms.filter(team.roomPaused).count
    }
}
