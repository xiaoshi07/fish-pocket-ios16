import Darwin
import Foundation
import SwiftUI
import UniformTypeIdentifiers

/// Where the app keeps what 设置 → 存储空间 counts, in the groups that page shows. Every folder
/// here is one the app or the engine writes; the cache ones are derivatives, the conversation ones
/// are the messages themselves.
enum StorageFootprint {
    /// One cache, by the id the clear page lists it under.
    enum Cache: String, CaseIterable, Identifiable {
        case pluginStore = "plugin-store"
        case miniApps = "mini-apps"
        case voiceMessages = "voice-messages"
        case requestImages = "request-images"

        var id: String { rawValue }

        var url: URL {
            switch self {
            case .pluginStore: StorageFootprint.cachesRoot.appendingPathComponent("plugin-store", isDirectory: true)
            case .miniApps: StorageFootprint.cachesRoot.appendingPathComponent("miniapp-compiled", isDirectory: true)
            case .voiceMessages: StorageFootprint.cachesRoot.appendingPathComponent("voice-messages", isDirectory: true)
            // DSH's resized copies of every image a request carries: it makes them again on the
            // next read (dsh-attachment-local's README says the cache may be cleared between requests).
            case .requestImages: StorageFootprint.dshHome.appendingPathComponent("cache/attachments/request-images", isDirectory: true)
            }
        }
    }

    /// The conversation itself, plus the animated original of a picture a message went out with:
    /// the engine keeps only a still, so that copy is the only one there is.
    static var conversationFolders: [URL] { [attachmentsFolder, sessionsRoot, sentAnimationsFolder] }

    /// Plugins installed from the store (DSH's profile packages); the built-in ones are in the app.
    static var pluginsFolder: URL { dshHome.appendingPathComponent("profiles", isDirectory: true) }

    static var cachesRoot: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
    }

    /// One folder per workspace, one per session inside it.
    static var sessionsRoot: URL { dshHome.appendingPathComponent("sessions", isDirectory: true) }

    private static var dshHome: URL { EnginePaths.dshHome }
    private static var attachmentsFolder: URL { dshHome.appendingPathComponent("attachments", isDirectory: true) }
    /// dsh-attachment-local's store: `objects/` holds pictures, `file-objects/` every other file,
    /// and `files/<digest>/<name>` the names a file was sent under, each a hard link to its object.
    private static var attachmentStore: URL { attachmentsFolder.appendingPathComponent("v1", isDirectory: true) }
    private static var sentAnimationsFolder: URL { cachesRoot.appendingPathComponent("sent-animations", isDirectory: true) }

    // MARK: Sizes

    /// The groups the storage page shows; a file belongs to the first folder it is in.
    enum Group: Sendable { case app, cache, conversation, plugins, other }

    /// What the walks so far found, by group. A file with several names (hard links: every name an
    /// attachment was sent under, pnpm's packages and its store) counts once.
    struct Tally: Sendable {
        private(set) var bytes: [Group: Int64] = [:]
        private var seen: Set<FileID> = []

        subscript(group: Group) -> Int64 { bytes[group] ?? 0 }
        var total: Int64 { bytes.values.reduce(0, +) }

        fileprivate struct FileID: Hashable, Sendable {
            let device: Int64
            let inode: UInt64
        }

        /// Adds the files under `folder`, each to the group of the first of `groups` it is under,
        /// else to `fallback`.
        fileprivate mutating func add(_ folder: URL, groups: [(folder: URL, group: Group)], fallback: Group) {
            let prefixes = groups.map { ($0.folder.path + "/", $0.group) }
            guard let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil) else { return }
            while let file = walker.nextObject() as? URL {
                let path = file.path
                guard let size = allocated(path) else { continue }
                let group = prefixes.first { path.hasPrefix($0.0) }?.1 ?? fallback
                bytes[group, default: 0] += size
            }
        }

        /// Allocated bytes of a regular file not counted yet; nil for anything else.
        fileprivate mutating func allocated(_ path: String) -> Int64? {
            var info = stat()
            guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
            if info.st_nlink > 1, !seen.insert(FileID(device: Int64(info.st_dev), inode: UInt64(info.st_ino))).inserted { return nil }
            return Int64(info.st_blocks) * 512
        }
    }

    /// One more folder into `tally`, off the main thread.
    nonisolated static func walk(_ folder: URL, into tally: Tally, groups: [(folder: URL, group: Group)] = [], fallback: Group) async -> Tally {
        await Task.detached(priority: .utility) {
            var tally = tally
            tally.add(folder, groups: groups, fallback: fallback)
            return tally
        }.value
    }

    /// Allocated bytes under one folder.
    nonisolated static func size(of folder: URL) async -> Int64 {
        await walk(folder, into: Tally(), fallback: .other).total
    }

    /// Removes what is inside, not the folder itself: the caches write into it again.
    nonisolated static func empty(_ folder: URL) async {
        await Task.detached(priority: .utility) {
            let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            for file in files { try? FileManager.default.removeItem(at: file) }
        }.value
    }

    /// The phone's own capacity, not the app's.
    nonisolated static func deviceSpace() -> (total: Int64, free: Int64) {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        let values = try? home.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey])
        return (Int64(values?.volumeTotalCapacity ?? 0), values?.volumeAvailableCapacityForImportantUsage ?? 0)
    }

    nonisolated static func text(_ bytes: Int64) -> String {
        bytes == 0 ? "0 KB" : ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    // MARK: What takes the room

    /// One stored attachment. Pictures are stored by content alone; a file keeps the name it was
    /// sent under, and its type comes from that name.
    struct StoredAttachment: Identifiable, Sendable {
        enum Kind: Sendable {
            case image, animation, video, audio, document, archive, file

            init(fileName: String) {
                guard let type = UTType(filenameExtension: (fileName as NSString).pathExtension) else { self = .file; return }
                if type.conforms(to: .image) { self = .image }
                else if type.conforms(to: .movie) { self = .video }
                else if type.conforms(to: .audio) { self = .audio }
                else if type.conforms(to: .archive) { self = .archive }
                else if [UTType.pdf, .text, .presentation, .spreadsheet, .compositeContent].contains(where: { type.conforms(to: $0) }) { self = .document }
                else { self = .file }
            }

            var title: LocalizedStringKey {
                switch self {
                case .image: "图片"
                case .animation: "动图"
                case .video: "视频"
                case .audio: "音频"
                case .document: "文档"
                case .archive: "压缩包"
                case .file: "文件"
                }
            }

            var symbol: String {
                switch self {
                case .image: "photo"
                case .animation: "square.stack.3d.down.right"
                case .video: "film"
                case .audio: "waveform"
                case .document: "doc.text"
                case .archive: "archivebox"
                case .file: "doc"
                }
            }
        }

        let id: String
        /// The name it was sent under; nil for a picture.
        let name: String?
        let size: Int64
        let kind: Kind
        let stored: Date

        /// Every attachment on this phone and every animated original, biggest first.
        static func scan() async -> [StoredAttachment] {
            await Task.detached(priority: .utility) {
                let manager = FileManager.default
                let store = StorageFootprint.attachmentStore
                var found: [StoredAttachment] = []
                for object in objects(in: store.appendingPathComponent("objects")) {
                    found.append(object.attachment(name: nil, kind: .image))
                }
                for object in objects(in: store.appendingPathComponent("file-objects")) {
                    let names = store.appendingPathComponent("files").appendingPathComponent(object.url.deletingLastPathComponent().lastPathComponent)
                        .appendingPathComponent(object.url.lastPathComponent)
                    // Sent several times under different names: the shortest is most likely the
                    // plain one ("报告.pdf" before "报告 副本.pdf").
                    let name = ((try? manager.contentsOfDirectory(atPath: names.path)) ?? []).min { ($0.count, $0) < ($1.count, $1) }
                    found.append(object.attachment(name: name, kind: name.map(Kind.init(fileName:)) ?? .file))
                }
                let animations = (try? manager.contentsOfDirectory(at: StorageFootprint.sentAnimationsFolder, includingPropertiesForKeys: nil)) ?? []
                for file in animations {
                    if let object = Object(file) { found.append(object.attachment(name: nil, kind: .animation)) }
                }
                return found.sorted { $0.size > $1.size }
            }.value
        }

        /// A stored file and what `lstat` says about it.
        private struct Object {
            let url: URL
            let size: Int64
            let modified: Date

            init?(_ url: URL) {
                var info = stat()
                guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
                self.url = url
                size = Int64(info.st_blocks) * 512
                modified = Date(timeIntervalSince1970: TimeInterval(info.st_mtimespec.tv_sec))
            }

            func attachment(name: String?, kind: Kind) -> StoredAttachment {
                StoredAttachment(id: url.path, name: name, size: size, kind: kind, stored: modified)
            }
        }

        /// The objects of a content-addressed folder: one level of two-character buckets.
        private static func objects(in folder: URL) -> [Object] {
            let manager = FileManager.default
            let buckets = (try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            return buckets.flatMap { bucket in
                ((try? manager.contentsOfDirectory(at: bucket, includingPropertiesForKeys: nil)) ?? []).compactMap(Object.init)
            }
        }
    }

    /// One session's folder on disk: its record and whatever the engine keeps beside it.
    struct StoredSession: Sendable {
        let id: String
        let size: Int64
    }

    /// Every session's folder, in every workspace.
    static func sessionSizes() async -> [StoredSession] {
        await Task.detached(priority: .utility) {
            let manager = FileManager.default
            let workspaces = (try? manager.contentsOfDirectory(at: StorageFootprint.sessionsRoot, includingPropertiesForKeys: nil)) ?? []
            var found: [StoredSession] = []
            for workspace in workspaces {
                for session in (try? manager.contentsOfDirectory(at: workspace, includingPropertiesForKeys: nil)) ?? [] {
                    var tally = Tally()
                    tally.add(session, groups: [], fallback: .conversation)
                    found.append(StoredSession(id: session.lastPathComponent, size: tally.total))
                }
            }
            return found
        }.value
    }
}
