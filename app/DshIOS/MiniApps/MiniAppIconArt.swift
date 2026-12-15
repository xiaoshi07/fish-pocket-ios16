import CryptoKit
import Foundation
import UIKit
import WebKit

/// A Mini App's icon is one picture the agent drew: `icon.svg` in the app's folder (or, from before,
/// `icon.png`). The app draws it where it shows: the icon itself (a square, edge to edge) and the
/// tab bar's mark when the app is pinned. The SVG says how each looks with CSS, by classes on the
/// page it is drawn in: `tab` in the tab bar, with `selected` for the chosen tab and `dark` in dark
/// mode. As with an iOS app's tab images, the rules are the app's and the agent fills them in:
/// `app.json` says whether there is a tab mark (`"tabIcon"`) and how its chosen look shows
/// (`MiniAppTabMark`); the tab bar colours the mark itself, like its other marks, except a chosen
/// one in colour. Without `"tabIcon"` the tab bar shows the default mark (`fp.miniapp`).
///
/// The mainland edition shows an icon the agent drew only once Fish Pocket's content review passed
/// it (`POST /v1/avatars/check`, kind `miniapp`), which needs the account: until then the app's
/// emoji shows, and the default mark in the tab bar. Icons on the phone when this came in, and the
/// examples', are shown as they are: only a new or changed picture is reviewed.
/// How the tab mark shows, as `app.json` says (`"tabIcon"`). Not chosen, the tab bar colours it in
/// either case, as it does its other marks: only its shape counts.
enum MiniAppTabMark: String, Sendable {
    /// Chosen too, coloured by the tab bar.
    case tint
    /// Chosen, in the colours the SVG draws.
    case color
}

struct MiniAppTabArt: Hashable, Sendable {
    /// Unselected light, unselected dark, selected light, selected dark.
    let files: [URL]
    /// The chosen look in its own colours (`MiniAppTabMark.color`).
    let colorWhenSelected: Bool

    static func index(selected: Bool, dark: Bool) -> Int { (selected ? 2 : 0) + (dark ? 1 : 0) }

    /// What the tab bar shows chosen or not: one picture with its light and dark looks, which the
    /// tab bar picks between itself. Not the app's appearance: on iOS 26 the bar's glass turns
    /// light over a light page in dark mode, and its own marks with it.
    @MainActor func image(selected: Bool) -> UIImage? {
        let mode: UIImage.RenderingMode = selected && colorWhenSelected ? .alwaysOriginal : .alwaysTemplate
        let key = "\(files[0].path)-\(selected)-\(mode.rawValue)" as NSString
        if let hit = Self.made.object(forKey: key) { return hit }
        let light = Self.index(selected: selected, dark: false), dark = Self.index(selected: selected, dark: true)
        guard files.indices.contains(dark),
              let day = MiniAppIconBook.picture(files[light]), let night = MiniAppIconBook.picture(files[dark]) else { return nil }
        let traits = { (style: UIUserInterfaceStyle) in
            UITraitCollection { $0.userInterfaceStyle = style; $0.displayScale = day.scale }
        }
        let asset = UIImageAsset()
        asset.register(day.withRenderingMode(mode), with: traits(.light))
        asset.register(night.withRenderingMode(mode), with: traits(.dark))
        let image = asset.image(with: traits(.light))
        Self.made.setObject(image, forKey: key)
        return image
    }

    private static let made = NSCache<NSString, UIImage>()
}

/// Where an app's picture stands with the content review.
enum MiniAppIconReview: Hashable, Sendable {
    /// Shown: no picture, nothing to review, or reviewed and passed.
    case clear
    /// Not shown until the account is signed in and the review has passed it.
    case waiting
    /// The review turned it down: the emoji and the default mark show instead.
    case refused
}

/// What the app shows of one app's icon, worked out from its folder.
struct MiniAppIconLook: Sendable {
    var image: URL?
    var tab: MiniAppTabArt?
    var review: MiniAppIconReview = .clear
}

/// The drawn icons and what the review said of them, kept outside the apps' folders (in Application
/// Support), where the agent cannot write: a picture is shown only as the review saw it.
final class MiniAppIconBook: @unchecked Sendable {
    static let shared = MiniAppIconBook()

    static let svgFile = "icon.svg"
    static let pngFile = "icon.png"
    /// Bumped when the drawing changes, so every icon is drawn again.
    static let drawing = 1
    /// The longest `icon.svg` drawn.
    static let largestSVG = 256 * 1024

    private let lock = NSLock()
    private let root = URL.applicationSupportDirectory.appending(path: "mini-app-icons", directoryHint: .isDirectory)
    private var hashes: [String: (stamp: String, hash: String)] = [:]
    private var state: Stored
    /// Asks that failed this run: shown (a failed ask lets the picture through), asked again next run.
    private var letThrough: Set<String> = []
    private var bundled: Set<String>?

    private struct Stored: Codable {
        /// The pictures on the phone when reviewing came in: never reviewed.
        var baseline: Set<String>?
        /// What the review said, by picture.
        var verdicts: [String: Bool] = [:]
    }

    private var stateFile: URL { root.appending(path: "review.json") }

    private init() {
        state = (try? Data(contentsOf: root.appending(path: "review.json"))).flatMap { try? JSONDecoder().decode(Stored.self, from: $0) } ?? Stored()
    }

    // MARK: Looking

    /// The icon's file and what is in it: the SVG when there is one.
    struct Source: Sendable {
        let file: URL
        let hash: String
        var isSVG: Bool { file.pathExtension == "svg" }
    }

    func source(of folder: URL) -> Source? {
        for name in [Self.svgFile, Self.pngFile] {
            let file = folder.appending(path: name)
            if let hash = hash(file) { return Source(file: file, hash: hash) }
        }
        return nil
    }

    /// `tabMark`: what `app.json` says of the tab mark; none, none shows.
    func look(_ folder: URL, tabMark: MiniAppTabMark?) -> MiniAppIconLook {
        guard let source = source(of: folder) else { return MiniAppIconLook() }
        var look = MiniAppIconLook()
        let art = source.isSVG ? drawn(source.hash) : nil
        // An SVG not drawn yet (the first launch with it) or that cannot be: the PNG beside it, if
        // any, as before; it goes through the same review as the SVG.
        let png = folder.appending(path: Self.pngFile)
        let image = source.isSVG ? art?.icon ?? (FileManager.default.fileExists(atPath: png.path) ? png : nil) : source.file
        lock.lock()
        takeBaselineIfNeeded()
        let review = review(of: source.hash)
        lock.unlock()
        look.review = review
        guard review == .clear else { return look }
        look.image = image
        if let tabMark, let files = art?.tab {
            look.tab = MiniAppTabArt(files: files, colorWhenSelected: tabMark == .color)
        }
        return look
    }

    /// Whether the edition reviews pictures at all: the mainland one, with the service.
    static var reviewing: Bool { Edition.isMainland && FishPocketAPI.baseURL != nil }

    /// Called with the lock held.
    private func review(of hash: String) -> MiniAppIconReview {
        guard Self.reviewing else { return .clear }
        if state.baseline?.contains(hash) == true || bundledHashes().contains(hash) || letThrough.contains(hash) { return .clear }
        switch state.verdicts[hash] {
        case true?: return .clear
        case false?: return .refused
        case nil: return .waiting
        }
    }

    /// Asked of a picture that waits: whether to ask the service about it now.
    func needsAsking(_ hash: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return review(of: hash) == .waiting
    }

    func record(_ hash: String, usable: Bool?) {
        lock.lock()
        defer { lock.unlock() }
        if let usable {
            state.verdicts[hash] = usable
            save()
        } else {
            letThrough.insert(hash)
        }
    }

    /// Signing in again asks again about what failed.
    func forgetFailures() {
        lock.lock()
        letThrough.removeAll()
        lock.unlock()
    }

    /// The first time: every picture now in `~/apps` is taken as it is.
    private func takeBaselineIfNeeded() {
        guard state.baseline == nil else { return }
        var baseline: Set<String> = []
        let folders = (try? FileManager.default.contentsOfDirectory(at: MiniAppStore.root, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        for folder in folders {
            for name in [Self.svgFile, Self.pngFile] {
                if let hash = hash(folder.appending(path: name), locked: true) { baseline.insert(hash) }
            }
        }
        state.baseline = baseline
        save()
    }

    /// The examples' own icons, as they come with the app.
    private func bundledHashes() -> Set<String> {
        if let bundled { return bundled }
        var found: Set<String> = []
        if let source = Bundle.main.url(forResource: "MiniAppExamples", withExtension: nil) {
            for id in (try? FileManager.default.contentsOfDirectory(atPath: source.path)) ?? [] {
                for name in [Self.svgFile, Self.pngFile] {
                    if let data = try? Data(contentsOf: source.appending(path: id).appending(path: name)) { found.insert(Self.digest(data)) }
                }
            }
        }
        bundled = found
        return found
    }

    private func save() {
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(state) { try? data.write(to: stateFile, options: .atomic) }
    }

    /// The file's digest, read again only when its size or date changed.
    private func hash(_ file: URL, locked: Bool = false) -> String? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: file.path),
              (attributes[.type] as? FileAttributeType) == .typeRegular else { return nil }
        let stamp = "\(attributes[.size] as? Int ?? 0)-\((attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)"
        if !locked { lock.lock() }
        let known = hashes[file.path]
        if !locked { lock.unlock() }
        if let known, known.stamp == stamp { return known.hash }
        guard let data = try? Data(contentsOf: file) else { return nil }
        let hash = Self.digest(data)
        if !locked { lock.lock() }
        hashes[file.path] = (stamp, hash)
        if !locked { lock.unlock() }
        return hash
    }

    static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Drawn

    /// What drawing an SVG made: the icon, and the tab bar's four looks (`MiniAppTabArt.files`).
    struct Art: Sendable {
        let icon: URL
        let tab: [URL]?
    }

    private struct ArtFile: Codable {
        var failed = false
    }

    func folder(for hash: String) -> URL { root.appending(path: "\(hash)-\(Self.drawing)", directoryHint: .isDirectory) }

    /// What was drawn of this SVG; nil when it is not drawn yet, or could not be.
    func drawn(_ hash: String) -> Art? {
        let folder = folder(for: hash)
        guard let data = try? Data(contentsOf: folder.appending(path: "art.json")),
              let file = try? JSONDecoder().decode(ArtFile.self, from: data), !file.failed else { return nil }
        let tab = (0..<4).map { folder.appending(path: "tab-\($0).png") }
        return Art(icon: folder.appending(path: "icon.png"),
                   tab: tab.allSatisfy { FileManager.default.fileExists(atPath: $0.path) } ? tab : nil)
    }

    func isDrawn(_ hash: String) -> Bool {
        FileManager.default.fileExists(atPath: folder(for: hash).appending(path: "art.json").path)
    }

    func store(_ hash: String, icon: UIImage?, tab: [UIImage]?) {
        let folder = folder(for: hash)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var file = ArtFile()
        if let png = icon?.pngData() {
            try? png.write(to: folder.appending(path: "icon.png"), options: .atomic)
            if let tab, tab.count == 4 {
                for (index, image) in tab.enumerated() {
                    try? image.pngData()?.write(to: folder.appending(path: "tab-\(index).png"), options: .atomic)
                }
            }
        } else {
            file.failed = true
        }
        if let data = try? JSONEncoder().encode(file) { try? data.write(to: folder.appending(path: "art.json"), options: .atomic) }
    }

    /// Drawings no app uses any more.
    func prune(keeping hashes: Set<String>) {
        let wanted = Set(hashes.map { "\($0)-\(Self.drawing)" })
        for name in (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? [] where name != "review.json" && !wanted.contains(name) {
            try? FileManager.default.removeItem(at: root.appending(path: name))
        }
    }

    // MARK: Pictures

    private static let pictures = NSCache<NSString, UIImage>()

    /// A drawn file as a picture at the scale it was drawn at.
    @MainActor static func picture(_ file: URL) -> UIImage? {
        let key = file.path as NSString
        if let hit = pictures.object(forKey: key) { return hit }
        guard let data = try? Data(contentsOf: file), let image = UIImage(data: data, scale: MiniAppIconRenderer.scale) else { return nil }
        pictures.setObject(image, forKey: key)
        return image
    }
}

/// Draws `icon.svg` in a web view that is never on screen, with no scripts and nothing loaded from
/// anywhere: the icon at 120 points, and the tab bar's four looks at 28, each a snapshot of the page.
@MainActor
final class MiniAppIconRenderer: NSObject, WKNavigationDelegate {
    static let shared = MiniAppIconRenderer()

    nonisolated static let scale: CGFloat = 3
    nonisolated static let iconSize: CGFloat = 120
    nonisolated static let tabSize: CGFloat = 28

    private var webView: WKWebView?
    private var loaded: CheckedContinuation<Bool, Never>?
    /// Which load the continuation waits for: a late timeout of an earlier one leaves it alone.
    private var loading = 0

    /// The page an SVG is drawn in: `classes` on `<html>`, what `currentColor` is, the picture at
    /// `size` points. The agent's preview (`MiniAppServer`) shows the same page.
    nonisolated static func page(_ svg: String, classes: String, color: String, size: CGFloat) -> String {
        """
        <!doctype html><html class="\(classes)"><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; img-src data:; font-src data:">
        <style>html,body{margin:0;padding:0;background:transparent;color:\(color);overflow:hidden}
        body>svg{display:block;width:\(Int(size))px;height:\(Int(size))px}</style>
        </head><body>\(svg)</body></html>
        """
    }

    /// The icon, and the tab bar's four looks (`MiniAppTabArt.files`), drawn for every SVG: whether
    /// they show is `app.json`'s to say. Nil when the icon cannot be drawn.
    func draw(_ svg: String) async -> (icon: UIImage, tab: [UIImage]?)? {
        guard svg.utf8.count <= MiniAppIconBook.largestSVG, svg.range(of: "<svg", options: .caseInsensitive) != nil,
              let icon = await picture(svg, classes: "", size: Self.iconSize), !Self.blank(icon) else { return nil }
        var tab: [UIImage] = []
        for (selected, dark) in [(false, false), (false, true), (true, false), (true, true)] {
            let classes = ["tab", selected ? "selected" : nil, dark ? "dark" : nil].compactMap { $0 }.joined(separator: " ")
            guard let image = await picture(svg, classes: classes, size: Self.tabSize), !Self.blank(image) else { return (icon, nil) }
            tab.append(image)
        }
        return (icon, tab)
    }

    private func picture(_ svg: String, classes: String, size: CGFloat) async -> UIImage? {
        let view = webView ?? makeWebView()
        view.frame = CGRect(x: 0, y: 0, width: size, height: size)
        loading += 1
        let load = loading
        let ok = await withCheckedContinuation { continuation in
            loaded = continuation
            view.loadHTMLString(Self.page(svg, classes: classes, color: "#000", size: size), baseURL: nil)
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(5))
                guard let self, self.loading == load else { return }
                self.finish(false)
            }
        }
        guard ok else {
            webView = nil
            return nil
        }
        // A snapshot, not a PDF: drawn through a PDF, WebKit's linear gradients came out white.
        let configuration = WKSnapshotConfiguration()
        configuration.rect = CGRect(x: 0, y: 0, width: size, height: size)
        configuration.afterScreenUpdates = true
        guard let shot = try? await view.takeSnapshot(configuration: configuration) else { return nil }
        // At one scale on every screen, so a drawn file means the same size everywhere.
        let format = UIGraphicsImageRendererFormat()
        format.opaque = false
        format.scale = Self.scale
        let target = CGSize(width: size, height: size)
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            shot.draw(in: CGRect(origin: .zero, size: target))
        }
    }

    private func makeWebView() -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.suppressesIncrementalRendering = true
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 400, height: 400), configuration: configuration)
        view.isOpaque = false
        view.backgroundColor = .clear
        view.scrollView.backgroundColor = .clear
        view.scrollView.contentInsetAdjustmentBehavior = .never
        view.navigationDelegate = self
        webView = view
        return view
    }

    private func finish(_ ok: Bool) {
        loaded?.resume(returning: ok)
        loaded = nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finish(true) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { finish(false) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { finish(false) }
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        // The page itself and nothing it links to.
        action.request.url?.scheme == "about" || action.navigationType == .other ? .allow : .cancel
    }

    // MARK: Looking at pictures

    private static func pixels(_ image: UIImage) -> (bytes: [UInt8], width: Int, height: Int)? {
        guard let cg = image.cgImage else { return nil }
        let width = cg.width, height = cg.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(data: &bytes, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
        return (bytes, width, height)
    }

    static func blank(_ image: UIImage) -> Bool {
        guard let (bytes, _, _) = pixels(image) else { return true }
        return !stride(from: 3, to: bytes.count, by: 4).contains { bytes[$0] > 8 }
    }
}

/// Draws the icons the apps' folders hold now and asks the review about new ones, after each read
/// of the apps' folders (`MiniAppStore`), and again when the account signs in. When anything
/// changed, the folders are read again, which shows it.
@MainActor
final class MiniAppIconWork {
    static let shared = MiniAppIconWork()

    private var running = false
    private var again = false
    /// Asked once a run: a failed ask is not repeated until the next launch or sign-in.
    private var asked: Set<String> = []

    func process(_ apps: [MiniApp]) {
        guard !running else {
            again = true
            return
        }
        running = true
        Task {
            var changed = false
            var hashes: Set<String> = []
            for app in apps {
                guard let source = MiniAppIconBook.shared.source(of: app.folder) else { continue }
                if source.isSVG {
                    hashes.insert(source.hash)
                    if !MiniAppIconBook.shared.isDrawn(source.hash) {
                        await draw(source)
                        changed = true
                    }
                }
                if await review(source) { changed = true }
            }
            MiniAppIconBook.shared.prune(keeping: hashes)
            running = false
            if changed || again {
                again = false
                MiniAppStore.shared.refreshInBackground()
            }
        }
    }

    /// The account signed in or out: what waited is asked about now.
    func accountChanged() {
        asked.removeAll()
        MiniAppIconBook.shared.forgetFailures()
        MiniAppStore.shared.refreshInBackground()
    }

    private func draw(_ source: MiniAppIconBook.Source) async {
        let svg = (try? String(contentsOf: source.file, encoding: .utf8)) ?? ""
        let drawn = await MiniAppIconRenderer.shared.draw(svg)
        MiniAppIconBook.shared.store(source.hash, icon: drawn?.icon, tab: drawn?.tab)
    }

    /// Whether the review changed what shows.
    private func review(_ source: MiniAppIconBook.Source) async -> Bool {
        #if DEBUG
        // `-dshMiniAppIconReview pass` (or `refuse`): the review's answer without the account, to look at both.
        if let forced = UserDefaults.standard.string(forKey: "dshMiniAppIconReview"), MiniAppIconBook.reviewing,
           MiniAppIconBook.shared.needsAsking(source.hash), MiniAppIconBook.shared.drawn(source.hash) != nil || !source.isSVG {
            MiniAppIconBook.shared.record(source.hash, usable: forced == "pass")
            return true
        }
        #endif
        guard MiniAppIconBook.reviewing, FishPocketAccount.storedRuntimeKey != nil,
              MiniAppIconBook.shared.needsAsking(source.hash), !asked.contains(source.hash),
              let picture = sheet(source) else { return false }
        asked.insert(source.hash)
        switch await AvatarCheck.shared.decide(picture, kind: .miniapp, scene: .miniAppIcon) {
        case .usable(let usable): MiniAppIconBook.shared.record(source.hash, usable: usable)
        case .unknown: MiniAppIconBook.shared.record(source.hash, usable: nil)
        case .tooMany:
            // No verdict: it keeps waiting, and is asked about again at the next look.
            asked.remove(source.hash)
            return false
        }
        return true
    }

    /// What the review sees, as a `data:` URL: the icon, and beside it the tab bar's looks (dark ones
    /// on a dark ground; not chosen as the tab bar shows them, a shape in one colour; chosen as drawn,
    /// whatever `app.json` says, so the verdict holds either way); an `icon.png` as it is.
    private func sheet(_ source: MiniAppIconBook.Source) -> String? {
        guard source.isSVG else {
            return (try? Data(contentsOf: source.file)).map { "data:image/png;base64,\($0.base64EncodedString())" }
        }
        guard let art = MiniAppIconBook.shared.drawn(source.hash), let icon = MiniAppIconBook.picture(art.icon) else { return nil }
        let tabs = art.tab.map { files in files.compactMap(MiniAppIconBook.picture) } ?? []
        let side: CGFloat = 256
        let size = CGSize(width: tabs.count == 4 ? side * 2 : side, height: side)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let png = UIGraphicsImageRenderer(size: size, format: format).pngData { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            icon.draw(in: CGRect(x: 0, y: 0, width: side, height: side))
            for (index, image) in tabs.enumerated() {
                let cell = CGRect(x: side + CGFloat(index % 2) * side / 2, y: CGFloat(index / 2) * side / 2, width: side / 2, height: side / 2)
                if index % 2 == 1 {
                    UIColor(white: 0.11, alpha: 1).setFill()
                    context.fill(cell)
                }
                let chosen = index >= 2
                let drawn = chosen ? image : image.withTintColor(index % 2 == 1 ? .white : .black, renderingMode: .alwaysOriginal)
                drawn.draw(in: cell.insetBy(dx: 12, dy: 12))
            }
        }
        return "data:image/png;base64,\(png.base64EncodedString())"
    }
}
