import Foundation

/// An app's own data (`fishpocket.storage`): one JSON file per key in the app's folder,
/// `~/apps/<id>/.data/<key>.json` (an imported app's in `~/apps-imported/<id>`). Plain files on purpose: the agent reads and writes them as it
/// does any file, with no command of its own, and git sees them. Hidden, so publishing (which skips
/// hidden files) leaves them out of `.build`, and they never collide with an app's own `data/`.
/// Deleting the app deletes them; nothing else ever does.
///
/// The agent's browser opens apps on a copy (`preview`), so what it clicks while trying an app out
/// does not land in the user's data.
struct MiniAppData {
    let directory: URL

    static let folderName = ".data"
    /// A value larger than this is refused: a page that stores it would read it back on every load.
    static let maxValueBytes = 10 << 20

    static func of(_ appId: String) -> MiniAppData {
        MiniAppData(directory: MiniAppStore.folder(of: appId).appending(path: folderName, directoryHint: .isDirectory))
    }

    /// The agent's browser's copy: taken from the user's data when that has changed since the last
    /// copy, so the agent sees the user's latest data, and keeps the preview's own writes otherwise.
    static func preview(_ appId: String) -> MiniAppData {
        MiniAppData(directory: previewRoot.appending(path: appId, directoryHint: .isDirectory).appending(path: folderName, directoryHint: .isDirectory))
    }

    private static let previewRoot = FileManager.default.temporaryDirectory.appending(path: "fishapp-preview", directoryHint: .isDirectory)
    private static let copied = Locked<[String: String]>([:])

    /// Called as the agent's browser loads an app's page.
    static func refreshPreview(_ appId: String) {
        let real = of(appId), copy = preview(appId)
        let stamp = real.fingerprint
        guard copied.value[appId] != stamp || !FileManager.default.fileExists(atPath: copy.directory.path) else { return }
        let files = FileManager.default
        try? files.removeItem(at: copy.directory)
        try? files.createDirectory(at: copy.directory.deletingLastPathComponent(), withIntermediateDirectories: true)
        if files.fileExists(atPath: real.directory.path) {
            try? files.copyItem(at: real.directory, to: copy.directory)
        } else {
            try? files.createDirectory(at: copy.directory, withIntermediateDirectories: true)
        }
        copied.mutate { $0[appId] = stamp }
    }

    /// Letters, digits, `_`, `-` and `.`, not first: the key is the file's name, so it can be
    /// nothing hidden, nothing outside the folder, and nothing a shell needs quoted.
    static func validKey(_ key: String) -> Bool {
        guard (1...128).contains(key.count), let first = key.unicodeScalars.first, first != "." && first != "-" else { return false }
        return key.unicodeScalars.allSatisfy { ("a"..."z").contains($0) || ("A"..."Z").contains($0) || ("0"..."9").contains($0) || "_-.".unicodeScalars.contains($0) }
    }

    func file(_ key: String) -> URL { directory.appending(path: key + ".json") }

    /// The stored JSON text, nil when there is none. Throws when the file is not valid JSON
    /// (someone wrote it by hand), rather than handing the page something it cannot parse.
    func read(_ key: String) throws -> String? {
        guard let data = try? Data(contentsOf: file(key)) else { return nil }
        guard Self.isJSON(data) else { throw MiniAppSDKError("invalid-data", "\(Self.folderName)/\(key).json is not valid JSON.") }
        return String(decoding: data, as: UTF8.self)
    }

    /// Written whole to a temporary file and moved into place, so a reader never sees half of it.
    func write(_ key: String, json: String) throws {
        let data = Data(json.utf8)
        guard data.count <= Self.maxValueBytes else { throw MiniAppSDKError("too-large", "A value can be at most 10 MB.") }
        guard Self.isJSON(data) else { throw MiniAppSDKError("invalid-argument", "The value is not JSON.") }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: file(key), options: .atomic)
    }

    func remove(_ key: String) throws {
        let url = file(key)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try FileManager.default.removeItem(at: url)
    }

    func keys() -> [String] { stamps().keys.sorted() }

    /// Each key's file as it is now: what changed since the last look is what someone else wrote.
    func stamps() -> [String: Stamp] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey], options: .skipsHiddenFiles)) ?? []
        var stamps: [String: Stamp] = [:]
        for url in files where url.pathExtension == "json" {
            let key = String(url.lastPathComponent.dropLast(5))
            guard Self.validKey(key), let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]) else { continue }
            stamps[key] = Stamp(modified: values.contentModificationDate ?? .distantPast, size: values.fileSize ?? 0)
        }
        return stamps
    }

    private var fingerprint: String {
        stamps().sorted { $0.key < $1.key }.map { "\($0.key):\($0.value.size):\($0.value.modified.timeIntervalSince1970)" }.joined(separator: "|")
    }

    struct Stamp: Equatable {
        let modified: Date
        let size: Int
    }

    static func isJSON(_ data: Data) -> Bool {
        (try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])) != nil
    }
}

/// Follows an open page's data folder, about once a second, and tells the page about every key
/// someone else changed: the agent, git, a script. Without it the page's next save would write its
/// stale copy over the agent's change. The page's own writes are noted as they are made and not
/// echoed back. A file that is not valid JSON is reported and not passed on; the page keeps what it had.
@MainActor
final class MiniAppDataWatcher {
    private let data: MiniAppData
    private var known: [String: MiniAppData.Stamp]
    private var timer: Timer?
    private let changed: (String, String?) -> Void
    private let invalid: (String) -> Void

    init(_ data: MiniAppData, changed: @escaping (_ key: String, _ json: String?) -> Void, invalid: @escaping (_ key: String) -> Void) {
        self.data = data
        self.changed = changed
        self.invalid = invalid
        known = data.stamps()
    }

    func start() {
        guard timer == nil else { return }
        known = data.stamps()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.look() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    /// The page wrote or removed `key` itself.
    func noteOwnWrite(_ key: String) {
        known[key] = data.stamps()[key]
    }

    private func look() {
        let now = data.stamps()
        guard now != known else { return }
        for (key, stamp) in now where known[key] != stamp {
            do {
                if let json = try data.read(key) { changed(key, json) }
            } catch {
                invalid(key)
            }
        }
        for key in known.keys where now[key] == nil { changed(key, nil) }
        known = now
    }
}

/// A value shared across threads behind a lock.
final class Locked<Value>: @unchecked Sendable {
    private var stored: Value
    private let lock = NSLock()

    init(_ value: Value) { stored = value }

    var value: Value { lock.withLock { stored } }

    func mutate(_ change: (inout Value) -> Void) { lock.withLock { change(&stored) } }
}
