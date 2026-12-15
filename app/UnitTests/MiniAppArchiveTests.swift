import Foundation

/// `MiniAppArchive`: an app packed and installed again is the same files, its data only when asked
/// for, nothing hidden or linked out of the folder; a file whose paths would leave the folder, of
/// another kind or of a later version is refused before anything is written; ids already taken,
/// here or among the user's own apps, are not reused.
@main
enum MiniAppArchiveTests {
    static func main() throws {
        let files = FileManager.default
        let base = files.temporaryDirectory.appendingPathComponent("miniapp-archive-\(UUID().uuidString)")
        defer { try? files.removeItem(at: base) }

        // An app as the agent leaves one: its files, its data, the published copy, git, a log, and a
        // link out of the folder.
        let app = base.appendingPathComponent("apps/habits")
        func write(_ path: String, _ text: String) throws {
            let url = app.appendingPathComponent(path)
            try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
        }
        try write("App.jsx", "export default () => null\n")
        try write("app.json", #"{"name":"习惯打卡","icon":"✅"}"#)
        try write("lib/days.js", "export const days = 7\n")
        try write(".data/streak.json", "12")
        try write(".data/notes", "not a key file")
        try write(".build/App.js", "compiled")
        try write(".git/config", "[core]")
        try write(".background.log", "log")
        let secret = base.appendingPathComponent("secret.txt")
        try "outside".write(to: secret, atomically: true, encoding: .utf8)
        try files.createSymbolicLink(at: app.appendingPathComponent("leak.txt"), withDestinationURL: secret)

        // Without its data: the app's own files only.
        let bare = try MiniAppArchive.read(MiniAppArchive.pack(app, name: "习惯打卡", includeData: false))
        precondition(bare.id == "habits" && bare.name == "习惯打卡")
        precondition(Set(bare.files.map(\.path)) == ["App.jsx", "app.json", "lib/days.js"], "\(bare.files.map(\.path))")
        precondition(!bare.includesData)

        // With it: the key files under .data, nothing else hidden.
        let full = try MiniAppArchive.read(MiniAppArchive.pack(app, name: nil, includeData: true))
        precondition(Set(full.files.map(\.path)) == ["App.jsx", "app.json", "lib/days.js", ".data/streak.json"], "\(full.files.map(\.path))")
        precondition(full.includesData)

        // In: under its own id, the files as they were.
        let imported = base.appendingPathComponent("apps-imported")
        let own = base.appendingPathComponent("apps")
        let first = try MiniAppArchive.install(full, into: imported, others: [own])
        // `habits` is the user's own already: the next free id.
        precondition(first == "habits-2", first)
        let days = try String(contentsOf: imported.appendingPathComponent("habits-2/lib/days.js"), encoding: .utf8)
        precondition(days == "export const days = 7\n")
        let streak = try String(contentsOf: imported.appendingPathComponent("habits-2/.data/streak.json"), encoding: .utf8)
        precondition(streak == "12")
        let second = try MiniAppArchive.install(full, into: imported, others: [own])
        precondition(second == "habits-3", second)
        // Nothing half-written left behind.
        let left = try files.contentsOfDirectory(atPath: imported.path)
        precondition(Set(left) == ["habits-2", "habits-3"], "\(left)")

        // Paths that leave the folder or hide something are refused, and nothing is written.
        for path in ["../escape.js", "/etc/passwd", "lib/../../x.js", ".git/config", "a\\b.js", "lib/.hidden",
                     ".data/../../x.json", ".data/a/b.json", ".data/.x.json", ".build/App.js", "", "lib//x.js"] {
            do {
                _ = try MiniAppArchive.read(document(files: [("App.jsx", "x"), (path, "x")]))
                preconditionFailure("accepted \(path)")
            } catch MiniAppArchive.Failure.unsafePath {}
        }
        // Two names for one file on a case-insensitive disk.
        do {
            _ = try MiniAppArchive.read(document(files: [("App.jsx", "x"), ("app.jsx", "y")]))
            preconditionFailure("accepted a duplicate")
        } catch MiniAppArchive.Failure.unsafePath {}

        // Not ours, a later version, nothing to open.
        do { _ = try MiniAppArchive.read(Data(#"{"hello": 1}"#.utf8)); preconditionFailure() } catch MiniAppArchive.Failure.notArchive {}
        do { _ = try MiniAppArchive.read(Data("not json".utf8)); preconditionFailure() } catch MiniAppArchive.Failure.notArchive {}
        do { _ = try MiniAppArchive.read(document(version: 2, files: [("App.jsx", "x")])); preconditionFailure() } catch MiniAppArchive.Failure.newerVersion(2) {}
        do { _ = try MiniAppArchive.read(document(files: [("lib/x.js", "x")])); preconditionFailure() } catch MiniAppArchive.Failure.notMiniApp {}

        // An id that is no host name becomes a plain one; a long one keeps within 63 characters.
        let odd = try MiniAppArchive.read(document(id: "../Bad Id", files: [("index.html", "<p>")]))
        precondition(odd.id == nil)
        let plain = try MiniAppArchive.install(odd, into: imported)
        precondition(plain == "imported-app", plain)
        let long = String(repeating: "a", count: 63)
        let free = MiniAppArchive.freeId(long) { $0 == long }
        precondition(free.count == 63 && free.hasSuffix("-2"), free)

        print("MiniAppArchiveTests passed")
    }

    /// A `.fishapp` written by hand, to try what `pack` never writes.
    private static func document(version: Int = 1, id: String? = "x", files: [(String, String)]) -> Data {
        var object: [String: Any] = ["format": "fishpocket.miniapp", "version": version,
                                     "files": files.map { ["path": $0.0, "data": Data($0.1.utf8).base64EncodedString()] }]
        if let id { object["id"] = id }
        return try! JSONSerialization.data(withJSONObject: object)
    }
}
