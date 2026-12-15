import CryptoKit
import Foundation

/// The apps 我的应用 starts with (MiniAppExamples in the bundle, one folder each): copied into
/// `~/apps` once, so they are the user's like any other. One the user deletes stays deleted, and
/// one added in a later version arrives with it.
enum MiniAppExamples {
    private static let offeredKey = "dsh.miniApps.examplesOffered"
    /// The examples actually copied in: an app of the user's own by an example's name was not.
    private static let installedKey = "dsh.miniApps.examplesInstalled"
    @MainActor private static var done = false

    /// The apps Mini Apps marks as examples, so nobody takes them for a catalog of ours. Installs
    /// from before this was recorded fall back to what was offered.
    static var ids: Set<String> {
        let defaults = UserDefaults.standard
        return Set(defaults.stringArray(forKey: installedKey) ?? defaults.stringArray(forKey: offeredKey) ?? [])
    }

    /// The groups 示例 is set out in on Mini Apps, in this order. An example not listed here (one a
    /// later version dropped, still on the phone) goes under the last.
    enum Kind: CaseIterable {
        case agent, everyday, games, other

        var title: String {
            switch self {
            case .agent: String(localized: "AI 帮手")
            case .everyday: String(localized: "日常工具")
            case .games: String(localized: "小游戏")
            case .other: String(localized: "其他")
            }
        }
    }

    static func kind(of id: String) -> Kind {
        switch id {
        case "ai-camera", "receipts", "what-to-eat", "mood-mix", "out-the-door": .agent
        case "diary", "habits", "days", "pomodoro": .everyday
        case "fruit-flip": .games
        default: .other
        }
    }

    @MainActor
    static func install() {
        guard !done else { return }
        done = true
        guard let source = Bundle.main.url(forResource: "MiniAppExamples", withExtension: nil) else { return }
        let files = FileManager.default
        renew(from: source)
        var offered = Set(UserDefaults.standard.stringArray(forKey: offeredKey) ?? [])
        let ids = ((try? files.contentsOfDirectory(atPath: source.path)) ?? []).filter(MiniApp.validId).sorted()
        guard ids.contains(where: { !offered.contains($0) }) else { return }
        try? files.createDirectory(at: MiniAppStore.root, withIntermediateDirectories: true)
        var installed = self.ids
        for id in ids where !offered.contains(id) {
            let target = MiniAppStore.root.appending(path: id, directoryHint: .isDirectory)
            // An app of the user's own by that name stays as it is.
            if !files.fileExists(atPath: target.path),
               (try? files.copyItem(at: source.appending(path: id, directoryHint: .isDirectory), to: target)) != nil {
                installed.insert(id)
            }
            offered.insert(id)
        }
        UserDefaults.standard.set(offered.sorted(), forKey: offeredKey)
        UserDefaults.standard.set(installed.sorted(), forKey: installedKey)
    }

    /// Goes up when an example in the bundle is redone.
    private static let revision = 5
    private static let revisionKey = "dsh.miniApps.examplesRevision"
    /// The examples as earlier versions shipped them (`fingerprint`). A copy still like one of
    /// these is replaced by the bundle's; one the user had changed is theirs and stays. What the
    /// example stored is kept either way, so a redone example must still read it.
    private static let shipped: [String: Set<String>] = [
        "days": ["3f54f6ad6835d2b6ac046cb67ccd96b968d8dc32d39331529c14a9d5de15f8a1", "481a122d6f5596d6019031eacb23b8c785e61fe7cf7e0c4dc378779f7ecb8af7",
                 // Before it had sounds.
                 "f9213fccd8d93c1f5854e6ec419a7110f12694774f3085ac4d054eca69215753",
                 // Before it kept its data with fishpocket.storage (this and the rest below).
                 "d99460bd912f066ae07f75c471af9cfaeb8044b2dc371860bb6bb1d4bde0fd3c",
                 // Before it used the phone and the agent through the SDK (this and the second of each below).
                 "22377a3fa0d7831f1e5ce4f26d9f48e869c088bdf5be543730e02c8e62da614d"],
        "diary": ["e8524e0a99c4784a4955006aa38453d20413240dfbc03c4b2715b54ccf039a71", "d7e222597588a9b647ce4b4296954d335008ec2fe404b753b320f9c72d376b29"],
        "fruit-flip": ["96e31adcc741eb0546eb624a182bb4ef9cd7218b5477514522356754df8a19e1", "8c0e579fdb041662afd774abdd843ea5b2b613e8be2e5234306c53df1570d1fe",
                       // Before it had sounds.
                       "3d1d511f9ea001908f79458724d9e8810c810586b3997ef8f63988b0e678807c",
                       "8e03ad1c255d3c3239b5dd127b2203b7953e3a4ece04ff026010ddd86c908147",
                       "176e3879a9d94bf3744f38dd9fb95743d62075cd7bb1c3598d3da2df5057aada"],
        "habits": ["f53ade7247051e53e4f58ae8c6c5baed1cfab66d1444b98dbca1300dcad41fad", "1c5d80a09bf8a08c3e496ef9020167b6fe2b560f25687cad7fa0e44aac201b2b"],
        // It only gained its icon, then fishpocket.storage.
        "pomodoro": ["b788c2e2be8b9f37fb46bc8ecfadb80c8f7db44624e00660b6e9883d78cdfc84", "3518ba13ab3c5c3303a50911c4b4b96be445aa99235f90e1469f77f90cd108e1"],
        // Before it stopped listening for a shake of the phone.
        "what-to-eat": ["ecefcd9421b5111ab13b0daa07ddfc8851329b4c23dc6733d7b19246c329a773", "513c88fdf792cae37adebc0704e390fa0e4ce1732c5d18621b70ecc05987bff4",
                        "9476a99cb6d803d79260c0856d03fd3eecc8cb19b50a58d3ce59b79d19b7477b"],
    ]

    private static func renew(from source: URL) {
        let defaults = UserDefaults.standard
        guard defaults.integer(forKey: revisionKey) < revision else { return }
        defaults.set(revision, forKey: revisionKey)
        let files = FileManager.default
        for id in ids {
            let target = MiniAppStore.root.appending(path: id, directoryHint: .isDirectory)
            guard let earlier = shipped[id], let now = fingerprint(target), earlier.contains(now) else { continue }
            let fresh = MiniAppStore.root.appending(path: ".\(id)-renewed", directoryHint: .isDirectory)
            try? files.removeItem(at: fresh)
            guard (try? files.copyItem(at: source.appending(path: id, directoryHint: .isDirectory), to: fresh)) != nil else { continue }
            // What is not the example's code stays: the user's data (`.data`), a git history.
            guard keepHidden(from: target, in: fresh) else {
                try? files.removeItem(at: fresh)
                continue
            }
            _ = try? files.replaceItemAt(target, withItemAt: fresh)
        }
    }

    /// Copies the hidden entries of `folder` into `fresh`, but for the published copies, which are made
    /// again. False when one could not be copied: then the old folder stays as it is.
    private static func keepHidden(from folder: URL, in fresh: URL) -> Bool {
        let files = FileManager.default
        let names = (try? files.contentsOfDirectory(atPath: folder.path)) ?? []
        for name in names where name.hasPrefix(".") && name != ".build" && name != ".build-previous" {
            let copy = fresh.appending(path: name)
            try? files.removeItem(at: copy)
            guard (try? files.copyItem(at: folder.appending(path: name), to: copy)) != nil else { return false }
        }
        return true
    }

    /// SHA-256 over the example's three source files, in this order.
    private static func fingerprint(_ folder: URL) -> String? {
        var hash = SHA256()
        for name in ["App.jsx", "style.css", "i18n.js"] {
            guard let data = try? Data(contentsOf: folder.appending(path: name)) else { return nil }
            hash.update(data: data)
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
