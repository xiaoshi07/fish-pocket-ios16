import SwiftUI
import Combine

/// A conversation's browser (S-87): its tabs, which one is in front, and the one the agent works in.
/// A Bot's chat has one for the Bot, across every part of it (`BrowserOwnership`).
///
/// It is one browser, as on a desktop: the user and the agent see and use the same tabs. The agent
/// lists them, opens, switches and closes them through the browser capability, and its other
/// operations act on the tab it names or, without one, the tab it last used. So a link the user
/// opens in a new tab, or a tab the user brings to the front, does not move the agent elsewhere.
@MainActor
final class BrowserModel: ObservableObject  {
    @MainActor
    final class Tab: Identifiable, ObservableObject {
        /// Short and stable while the app runs (`t1`, `t2`…): the agent names tabs by it.
        let id: String
        /// The live page; nil once it was let go to save memory, until it is wanted again.
        fileprivate(set) var page: BrowserPage?
        /// Where a page that was let go (or not loaded yet) is to come back to.
        @Published fileprivate var savedURL: String?
        @Published fileprivate var savedTitle: String?
        /// When it was last in front or used by the agent, to choose which page to let go.
        @Published fileprivate var used = Date()
        /// How its page looked when the chat last drew it in small (`BrowserThumbnail.swift`).
        @Published var thumbnail: UIImage?

        fileprivate init(id: String) { self.id = id }

        var url: String? { page?.lastURL ?? savedURL }
        var title: String? { page?.title ?? savedTitle }
        /// It has (or had) a page, rather than being a blank new tab.
        var started: Bool { page?.started == true || savedURL != nil }
    }

    /// A tab as kept across launches.
    struct Saved: Codable, Equatable {
        var url: String
        var title: String?
    }

    @Published private(set) var tabs: [Tab] = []
    @Published private(set) var selectedId: String?
    /// The tabs open when the app last ran, until they are restored or something else is opened.
    @Published private(set) var restorable: [Saved] = []
    /// The tab the agent last worked in: its operations go there unless they name another.
    private(set) var agentTabId: String?
    /// The user opened a blank tab: its address bar takes the keyboard when it shows.
    var focusesAddress = false

    let origin: URL
    /// Whose browser it is (`BrowserOwnership`): a conversation's session id, or `bot:<id>`.
    let owner: String
    /// The conversation last at work in it, a Bot's latest part for a Bot's browser: downloads go to
    /// its working directory.
    var conversation: String
    /// The agent's kept scripts (`addScript`), run in every tab on every page load until the app restarts.
    var keptScripts: [BrowserScript] = []
    var scriptCount = 0
    /// Files any tab downloaded, and the ones still coming.
    var downloads: [BrowserDownload] = []
    private let storageKey: String
    private var restorableSelected = 0
    private var nextId = 1
    /// The chat's small picture of the tab in front (`BrowserThumbnail.swift`): how many chats show
    /// it, what takes one every few seconds while they do, the one picture being taken, whether the
    /// page changed since, and when the last was taken.
    var thumbnailWatchers = 0
    var thumbnailTicker: Task<Void, Never>?
    var thumbnailTask: Task<Void, Never>?
    var thumbnailDue = false
    var thumbnailTaken = Date.distantPast

    var selected: Tab? { tabs.first { $0.id == selectedId } }
    /// The address of the tab in front.
    var url: URL? { selected?.url.flatMap(URL.init(string:)) }
    /// Some tab has a page: the chat shows a way back to the browser.
    var hasPages: Bool { tabs.contains(where: \.started) }
    /// The agent is at work in one of the tabs.
    var agentBusy: Bool { tabs.contains { $0.page?.agentBusy == true } }
    /// The chat shows its small picture of the page (`BrowserPreviewSetting`). Closing it leaves the
    /// tabs as they are, and the agent goes on in them.
    @Published private(set) var previewShown = true
    /// When the agent or a link the user tapped last came here: a group chat shows the browser used
    /// last in front (`GroupBrowsers`).
    @Published private(set) var lastUsed: Date?

    func showPreview(_ shown: Bool) {
        previewShown = shown
        BrowserPreviewSetting().setShown(shown, for: owner)
    }

    func tab(_ id: String) -> Tab? { tabs.first { $0.id == id } }

    // MARK: One per owner

    /// The browsers, by owner. Observed, so a conversation can show that its browser has a page.
    @MainActor final class Registry: ObservableObject  {
        fileprivate(set) var models: [String: BrowserModel] = [:]
    }
    static let registry = Registry()

    /// The owner's browser if it has one, without making one. Owners come from `BrowserOwnership`.
    static func existing(_ owner: String) -> BrowserModel? { registry.models[owner] }

    /// The owner's browser, made on first use by the workbench, a link or the agent. Owners come
    /// from `BrowserOwnership`, which every caller goes through.
    static func owned(by owner: String, origin: URL) -> BrowserModel {
        if let model = registry.models[owner] { return model }
        let model = BrowserModel(owner: owner, origin: origin)
        registry.models[owner] = model
        return model
    }

    /// The owner is gone (a Bot was deleted): its pages close, and the tabs kept across launches go.
    static func forget(_ owner: String) {
        if let model = registry.models.removeValue(forKey: owner) {
            for tab in model.tabs { tab.page?.close() }
            model.tabs = []
            model.thumbnailTicker?.cancel()
        }
        UserDefaults.standard.removeObject(forKey: storageKey(of: owner))
        BrowserPreviewSetting().forget(owner)
    }

    private static func storageKey(of owner: String) -> String { "dsh.browser.tabs.\(owner)" }

    private init(owner: String, origin: URL) {
        self.origin = origin
        self.owner = owner
        // A Bot's browser starts with its owner until a conversation uses it, which is at once.
        conversation = owner
        storageKey = Self.storageKey(of: owner)
        let defaults = UserDefaults.standard
        previewShown = BrowserPreviewSetting(defaults: defaults).isShown(owner)
        if let data = defaults.data(forKey: storageKey), let kept = try? JSONDecoder().decode(Kept.self, from: data) {
            restorable = kept.tabs
            restorableSelected = kept.selected
        } else if let last = defaults.string(forKey: "dsh.browser.last.\(owner)") {
            // Kept by the one-page browser before tabs.
            restorable = [Saved(url: last, title: nil)]
        }
        let blank = makeTab()
        tabs = [blank]
        selectedId = blank.id
        revive(blank)
    }

    // MARK: Tabs

    /// Each page is a web process of its own: across every conversation, at most this many are live.
    /// The least recently used tab that is not on screen lets its page go and reloads when wanted again.
    private static let livePageLimit = 6
    /// A conversation keeps at most this many tabs; one more closes the least recently used in the back.
    private static let tabLimit = 20

    /// A new tab, in front, opening `url` if there is one.
    @discardableResult
    func newTab(_ url: String? = nil) -> Tab {
        let tab = makeTab()
        tabs.append(tab)
        selectedId = tab.id
        let page = revive(tab)
        if let url { page.go(url) }
        while tabs.count > Self.tabLimit,
              let stale = tabs.filter({ $0.id != selectedId && $0.id != agentTabId && $0.page?.agentBusy != true }).min(by: { $0.used < $1.used }) {
            close(stale)
        }
        save()
        return tab
    }

    /// A link the user tapped: always a tab of its own, so no page is replaced; a blank tab in front takes it.
    func openLink(_ url: String) {
        lastUsed = Date()
        if let tab = selected, !tab.started, let page = tab.page {
            page.go(url)
        } else {
            newTab(url)
        }
    }

    func select(_ tab: Tab) {
        guard tabs.contains(where: { $0 === tab }) else { return }
        selectedId = tab.id
        tab.used = Date()
        revive(tab)
        save()
    }

    func close(_ tab: Tab) {
        guard let index = tabs.firstIndex(where: { $0 === tab }) else { return }
        tab.page?.close()
        tab.page = nil
        tabs.remove(at: index)
        if agentTabId == tab.id { agentTabId = nil }
        if tabs.isEmpty {
            // As in Safari, closing the last tab leaves a blank one.
            let blank = makeTab()
            tabs = [blank]
            selectedId = blank.id
            revive(blank)
        } else if selectedId == tab.id {
            select(tabs[min(index, tabs.count - 1)])
        }
        save()
    }

    /// The tab in front has its page, after it was let go to save memory.
    func reviveSelected() {
        if let tab = selected, tab.page == nil { revive(tab) }
    }

    /// Bring back the tabs open when the app last ran. A blank tab in front makes way for them.
    func restore() {
        guard !restorable.isEmpty else { return }
        if tabs.count == 1, let blank = tabs.first, !blank.started {
            blank.page?.close()
            tabs = []
        }
        let restored = restorable.map { saved in
            let tab = makeTab()
            tab.savedURL = saved.url
            tab.savedTitle = saved.title
            return tab
        }
        tabs.append(contentsOf: restored)
        let front = restored[min(max(restorableSelected, 0), restored.count - 1)]
        restorable = []
        // Only the one in front loads now; the others when they are chosen.
        select(front)
    }

    /// The tab's page, made (and sent back to its address) if it was let go.
    @discardableResult
    func revive(_ tab: Tab) -> BrowserPage {
        if let page = tab.page { return page }
        let page = BrowserPage(origin: origin, browser: self)
        page.changed = { [weak self] in self?.pageChanged() }
        tab.page = page
        tab.used = Date()
        if let url = tab.savedURL { page.go(url) }
        Self.trimLivePages(keeping: page)
        return page
    }

    private func makeTab() -> Tab {
        defer { nextId += 1 }
        return Tab(id: "t\(nextId)")
    }

    /// Every live page of every browser.
    static var livePages: [BrowserPage] { registry.models.values.flatMap { $0.tabs.compactMap(\.page) } }

    private static func trimLivePages(keeping kept: BrowserPage) {
        while true {
            let live = registry.models.values.flatMap { model in model.tabs.filter { $0.page != nil }.map { (model, $0) } }
            guard live.count > livePageLimit else { return }
            let candidates = live.filter { _, tab in
                guard let page = tab.page else { return false }
                return page !== kept && !page.onScreen && !page.agentBusy
            }
            guard let (model, stale) = candidates.min(by: { $0.1.used < $1.1.used }) else { return }
            model.letGo(stale)
        }
    }

    /// These conversations were archived: their pages go, so they no longer run or hold memory. The
    /// tabs stay, and so does the set kept across launches, so a page comes back if it is opened
    /// again, as after 撤销. A page the user is looking at right now stays until it is put away
    /// (`WorkbenchBrowser`).
    static func releasePages(of archived: Set<String>) {
        for id in archived {
            guard let model = registry.models[id] else { continue }
            for tab in model.tabs where tab.page?.onScreen == false { model.letGo(tab) }
        }
    }

    /// Release the tab's page, keeping where it was.
    private func letGo(_ tab: Tab) {
        guard let page = tab.page else { return }
        tab.savedURL = page.lastURL ?? tab.savedURL
        tab.savedTitle = page.title ?? tab.savedTitle
        page.close()
        tab.page = nil
    }

    // MARK: Kept across launches

    private struct Kept: Codable {
        var tabs: [Saved]
        var selected: Int
    }

    private func pageChanged() {
        // A page opened in this launch replaces the set kept from the last one.
        if !restorable.isEmpty, hasPages { restorable = [] }
        save()
    }

    private func save() {
        let kept = tabs.compactMap { tab in tab.url.map { Saved(url: $0, title: tab.title) } }
        guard !kept.isEmpty else {
            // Nothing opened yet in this launch: the last launch's set stays to be restored.
            if restorable.isEmpty { UserDefaults.standard.removeObject(forKey: storageKey) }
            return
        }
        let front = tabs.filter { $0.url != nil }.firstIndex { $0.id == selectedId } ?? 0
        if let data = try? JSONEncoder().encode(Kept(tabs: kept, selected: front)) {
            UserDefaults.standard.set(data, forKey: storageKey)
        }
    }

    // MARK: The agent's tab

    /// Which tab an agent operation goes to: the one it names, else the one it last used. Without
    /// either, `open` takes a blank tab in front or opens a new one, so it never replaces a page the
    /// user is on; the other operations take the tab in front.
    func agentTarget(_ id: String?, opening: Bool) throws -> Tab {
        if let id {
            guard let tab = tab(id) else {
                throw BrowserAgentError("There is no tab '\(id)'. Use `tabs` to see the open ones.")
            }
            return tab
        }
        if let id = agentTabId, let tab = tab(id) { return tab }
        if opening {
            if let tab = selected, !tab.started { return tab }
            return newTab()
        }
        if let tab = selected, tab.started { return tab }
        throw BrowserAgentError("No page is open in this conversation's browser yet. Use `open` with a URL first.")
    }

    /// The agent works in this tab from now on, until it names another.
    func agentUses(_ tab: Tab) {
        agentTabId = tab.id
        tab.used = Date()
        lastUsed = tab.used
    }

    func forgetAgentTab() { agentTabId = nil }
}

/// The tabs of a conversation's browser: switch, open, close.
struct BrowserTabsSheet: View {
    @ObservedObject var model: BrowserModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(model.tabs) { tab in
                    row(tab)
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) { close(tab) } label: { Label("关闭", systemImage: "xmark") }
                                .tint(Palette.swipeDestructive)
                        }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle(Text("\(model.tabs.count) 个标签页"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        Haptics.tap()
                        model.focusesAddress = true
                        model.newTab()
                        dismiss()
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("新建标签页")
                }
            }
            .closeButton(action: { dismiss() })
        }
        .presentationDetents([.medium, .large])
    }

    private func row(_ tab: BrowserModel.Tab) -> some View {
        let selected = tab.id == model.selectedId
        return HStack(spacing: 12) {
            Button {
                Haptics.select()
                model.select(tab)
                dismiss()
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "globe")
                        .font(.body)
                        .foregroundStyle(selected ? Palette.ink : Palette.secondary)
                        .overlay(alignment: .topTrailing) {
                            // The agent is at work there.
                            if tab.page?.agentBusy == true {
                                Circle().fill(Palette.running).frame(width: 7, height: 7).offset(x: 3, y: -3)
                            }
                        }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(tab.title ?? Self.host(tab.url) ?? String(localized: "新标签页"))
                            .font(.body.weight(selected ? .semibold : .regular))
                            .foregroundStyle(Palette.ink)
                            .lineLimit(1)
                        if let url = tab.url {
                            Text(Self.host(url) ?? url).font(.footnote).foregroundStyle(Palette.secondary).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                    if selected {
                        Image(systemName: "checkmark").font(.footnote.weight(.semibold)).foregroundStyle(Palette.ink)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
            Button { close(tab) } label: {
                Image(systemName: "xmark").font(.footnote.weight(.semibold)).foregroundStyle(Palette.secondary).hitTarget(36)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭标签页")
        }
    }

    private func close(_ tab: BrowserModel.Tab) {
        Haptics.tap()
        withAnimation(.spring(response: 0.2, dampingFraction: 0.85)) { model.close(tab) }
    }

    private static func host(_ url: String?) -> String? { FullScreenBrowser.site(url.flatMap(URL.init(string:))) }
}
