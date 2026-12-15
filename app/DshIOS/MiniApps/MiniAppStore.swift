import CryptoKit
import Foundation
import WidgetKit
import WebKit
import Combine

/// One app of 我的应用: a folder the agent wrote under `~/apps` (the engine's path), run full
/// screen in a web view of its own. The mini-apps skill (engine/skills/mini-apps) is what the
/// agent reads; the format is described there.
struct MiniApp: Identifiable, Hashable {
    /// The folder's name, and the app's address: `fishapp://<id>/`.
    let id: String
    let name: String
    let icon: String
    let color: String
    /// The icon the app drew (`icon.svg` as drawn, or `icon.png`), when there is one that may show:
    /// it stands in for the emoji (`MiniAppIconArt.swift`).
    let iconImage: URL?
    /// The tab bar's mark when the app is pinned, when its `icon.svg` draws one.
    var tabArt: MiniAppTabArt? = nil
    /// Whether the icon it drew waits for the content review, or was turned down.
    var iconReview: MiniAppIconReview = .clear
    let summary: String?
    let folder: URL
    /// The SDK version the app says it needs (`"sdk": "1.0"`); nil when it does not say.
    var sdk: String? = nil
    /// The phone's capabilities the app declared, each with the app's own reason (`permissions`).
    var permissions: [String: String] = [:]
    /// The script that runs with the page closed (`background`, a `.js` file in the folder;
    /// MiniAppBackground.swift).
    var background: String? = nil
    /// Brought in from a file (`~/apps-imported`, MiniAppArchive.swift): someone else's code, so it
    /// runs restricted, with what a web page in Safari has and no more (`inImported` in sdk.json),
    /// until the user's own Agent reads it and makes it theirs under `~/apps`.
    var imported = false

    var catalogEntry: MiniAppSummary {
        // Named by what the file is now, so a redrawn icon reaches the widget.
        let stamp = iconImage.flatMap { try? FileManager.default.attributesOfItem(atPath: $0.path) }
            .map { "\(id)-\($0[.size] as? Int ?? 0)-\(Int(($0[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)).png" }
        return MiniAppSummary(id: id, name: name, icon: icon, color: color, image: stamp)
    }
    /// Where the agent finds it.
    var enginePath: String { imported ? "~/apps-imported/\(id)" : "~/apps/\(id)" }

    static let defaultIcon = "🧩"
    static let defaultColor = "#8E8E93"
    /// A JSX or TypeScript entry exporting the app's component, when there is no `index.html`.
    static let componentEntries = ["App.jsx", "App.tsx", "App.js", "App.ts"]

    /// Lower-case letters, digits and hyphens: it is a host name.
    static func validId(_ id: String) -> Bool {
        guard (1...63).contains(id.count), id.first != "-", id.last != "-" else { return false }
        return id.unicodeScalars.allSatisfy { ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "-" }
    }

    /// The app in `folder`, if it is one: a valid name and something to open.
    static func load(_ folder: URL) -> MiniApp? {
        let id = folder.lastPathComponent
        guard validId(id), entry(in: folder) != nil else { return nil }
        let manifest = folder.appending(path: "app.json")
        let json = (try? Data(contentsOf: manifest)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        // A string, or one per language (`{"zh-Hans": …, "en": …}`): the app's language, else English.
        func text(_ raw: Any?) -> String? {
            let value: String?
            if let byLanguage = raw as? [String: String] {
                let language = Bundle.main.preferredLocalizations.first ?? "en"
                let base = language.split(separator: "-").first.map(String.init) ?? language
                value = byLanguage[language] ?? byLanguage[base] ?? byLanguage["en"] ?? byLanguage.values.first
            } else {
                value = raw as? String
            }
            return value.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 }
        }
        func text(_ key: String) -> String? { text(json[key]) }
        let look = MiniAppIconBook.shared.look(folder, tabMark: text("tabIcon").flatMap(MiniAppTabMark.init(rawValue:)))
        // Each with its reason, a string or one per language; a capability named without one still counts.
        var permissions: [String: String] = [:]
        for (name, reason) in json["permissions"] as? [String: Any] ?? [:] { permissions[name] = text(reason).map { String($0.prefix(300)) } ?? "" }
        return MiniApp(id: id, name: text("name").map { String($0.prefix(40)) } ?? id, icon: emoji(text("icon")) ?? defaultIcon,
                       color: text("color") ?? defaultColor, iconImage: look.image,
                       tabArt: look.tab, iconReview: look.review,
                       summary: text("description"), folder: folder, sdk: text("sdk"), permissions: permissions,
                       background: text("background").flatMap(backgroundScript),
                       imported: folder.deletingLastPathComponent().lastPathComponent == MiniAppStore.importedFolderName)
    }

    /// A `.js` file of the app's own, by its path in the folder: nothing hidden, nothing outside it.
    private static func backgroundScript(_ path: String) -> String? {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard path.hasSuffix(".js"), !path.hasPrefix("/"), path.count <= 200,
              parts.allSatisfy({ !$0.isEmpty && !$0.hasPrefix(".") }) else { return nil }
        return path
    }

    /// `index.html`, else the first of `componentEntries`.
    static func entry(in folder: URL) -> URL? {
        (["index.html"] + componentEntries).lazy.map { folder.appending(path: $0) }.first { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// Each app keeps its storage (localStorage, IndexedDB, cookies) in a store of its own,
    /// named by the app: deleting the app deletes it.
    var dataStoreId: UUID { Self.dataStoreId(id) }

    static func dataStoreId(_ id: String) -> UUID {
        var bytes = Array(SHA256.hash(data: Data("fishapp:\(id)".utf8)).prefix(16))
        bytes[6] = bytes[6] & 0x0F | 0x50
        bytes[8] = bytes[8] & 0x3F | 0x80
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }

    /// The first character of `icon`, if it is an emoji.
    private static func emoji(_ icon: String?) -> String? {
        guard let first = icon?.first, let scalar = first.unicodeScalars.first, scalar.properties.isEmoji,
              scalar.properties.isEmojiPresentation || first.unicodeScalars.count > 1 else { return nil }
        return String(first)
    }
}

/// The apps in `~/apps`, newest first by when each was made. Opening or changing one doesn't move
/// it: the grid keeps its order, as a home screen does.
@MainActor
final class MiniAppStore: ObservableObject  {
    static let shared = MiniAppStore()

    /// Where the agent writes them.
    nonisolated static let enginePath = "/home/dsh/apps"
    nonisolated static var root: URL { EnginePaths.real(enginePath) }
    /// Where an app brought in from a file goes, beside the user's own: out of the way of the
    /// agent's work in `~/apps`, and restricted while it is here (`MiniApp.imported`).
    nonisolated static let importedFolderName = "apps-imported"
    nonisolated static let importedEnginePath = "/home/dsh/\(importedFolderName)"
    nonisolated static var importedRoot: URL { EnginePaths.real(importedEnginePath) }

    /// The folder of the app `id`: the user's own, else an imported one. An id in both is the
    /// user's own: the imported copy behind it does not open.
    nonisolated static func folder(of id: String) -> URL {
        let own = root.appending(path: id, directoryHint: .isDirectory)
        let imported = importedRoot.appending(path: id, directoryHint: .isDirectory)
        if !FileManager.default.fileExists(atPath: own.path), FileManager.default.fileExists(atPath: imported.path) { return imported }
        return own
    }

    @Published private(set) var apps: [MiniApp] = []
    @Published private(set) var loaded = false

    /// The apps the person made, newest first: the examples, which came with the app, and the
    /// imported ones left out. What every count of their Mini Apps counts.
    var mine: [MiniApp] {
        let examples = MiniAppExamples.ids
        return apps.filter { !examples.contains($0.id) && !$0.imported }
    }

    /// The apps brought in from a file, newest first: restricted until the user's Agent makes them theirs.
    var imported: [MiniApp] { apps.filter(\.imported) }

    /// Read now, before returning: for those that go on to use what is there.
    func refresh() {
        MiniAppExamples.install()
        scans += 1
        apply(Self.scan(), scan: scans, waitForCatalog: true)
    }

    /// The list read once, the first time anything asks for it (the app starting, a page that lists
    /// the apps). After that it is read again only when the apps may have changed: an agent's turn
    /// ending (`refreshInBackground`) and the app's own changes (`refresh`). A page coming on screen
    /// reads nothing: reading means opening every app's `app.json` and walking every file of every
    /// app to see whether it needs publishing, which on every switch to 活动 or 探索 cost the tab
    /// bar's animation a frame or more on the phone.
    func loadIfNeeded() {
        guard scans == 0 else { return }
        refreshInBackground()
    }

    /// `refresh`, the folders read off the main thread: for an agent's turn ending. Until it is
    /// done, what was read last is what shows.
    func refreshInBackground() {
        MiniAppExamples.install()
        scans += 1
        let scan = scans
        Task {
            let read = await Task.detached(priority: .userInitiated) { Self.scan() }.value
            apply(read, scan: scan, waitForCatalog: false)
        }
    }

    /// The scans started, and the last one applied: one started before another that has been
    /// applied read the folders as they were earlier, and is dropped.
    @Published private var scans = 0
    @Published private var applied = 0

    /// What a scan read: the apps, newest first, and the widget's list of them.
    private struct Scan: Sendable {
        let apps: [MiniApp]
        let catalog: [MiniAppSummary]
        let images: [String: URL]
    }

    /// The widget's list is written in the order scans are applied, so an earlier one never
    /// overwrites a later one.
    nonisolated private static let catalogWrites = DispatchQueue(label: "MiniAppStore.catalog", qos: .utility)

    nonisolated private static func scan() -> Scan {
        func folders(_ root: URL) -> [URL] {
            (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)) ?? []
        }
        func made(_ app: MiniApp) -> Date {
            (try? FileManager.default.attributesOfItem(atPath: app.folder.path))?[.creationDate] as? Date ?? .distantPast
        }
        let own = folders(root).compactMap(MiniApp.load)
        let ownIds = Set(own.map(\.id))
        // An id in both is the user's own (`folder(of:)`).
        let imported = folders(importedRoot).compactMap(MiniApp.load).filter { !ownIds.contains($0.id) }
        let apps = (own + imported)
            .map { ($0, made($0)) }
            .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.id < $1.0.id }
            .map(\.0)
        let images = Dictionary(uniqueKeysWithValues: apps.compactMap { app in app.iconImage.map { (app.id, $0) } })
        return Scan(apps: apps, catalog: apps.map(\.catalogEntry), images: images)
    }

    private func apply(_ read: Scan, scan: Int, waitForCatalog: Bool) {
        guard scan > applied else { return }
        applied = scan
        // Set only when they changed: each setting redraws every page that lists them.
        if apps != read.apps { apps = read.apps }
        if !loaded { loaded = true }
        // The pinned app's tab follows a new name or icon.
        MiniAppPin.shared.reload()
        // Icons drawn or changed since: drawn, and reviewed where the edition reviews them. Not while an
        // agent works, which may be halfway through one.
        if !MiniAppPublisher.agentBusy { MiniAppIconWork.shared.process(apps) }
        // What the agent wrote while no one looked: published now, not when it is opened. Not while an
        // agent works, which may be halfway through an app; its turn's end comes back here.
        if !MiniAppPublisher.agentBusy {
            let apps = apps
            Task.detached(priority: .utility) {
                for app in apps { await MiniAppPublisher.shared.publish(app) }
            }
        }
        let write: @Sendable () -> Void = { [catalog = read.catalog, images = read.images] in
            guard MiniAppCatalog.write(catalog, images: images) else { return }
            WidgetCenter.shared.reloadTimelines(ofKind: MiniAppCatalog.widgetKind)
            // The Mini App controls show the new name, or Mini Apps for an app that is gone.
            if #available(iOS 18.0, *) { ControlCenter.shared.reloadControls(ofKind: MiniAppCatalog.controlKind) }
            // Siri's phrases that name a Mini App.
            DshShortcuts.updateAppShortcutParameters()
        }
        if waitForCatalog { Self.catalogWrites.sync(execute: write) } else { Self.catalogWrites.async(execute: write) }
    }

    func app(_ id: String) -> MiniApp? {
        guard MiniApp.validId(id) else { return nil }
        return MiniApp.load(Self.folder(of: id))
    }

    /// The folder and everything the app stored (its data is in the folder), what the user allowed
    /// it, and its sessions, archived.
    func delete(_ app: MiniApp) async {
        MiniAppBackground.shared.stop(app.id)
        try? FileManager.default.removeItem(at: app.folder)
        try? await WKWebsiteDataStore.remove(forIdentifier: app.dataStoreId)
        MiniAppGrants.shared.forget(app.id)
        MiniAppPin.shared.forget(app.id)
        await MiniAppAgent.shared.forget(app.id)
        refresh()
    }
}
