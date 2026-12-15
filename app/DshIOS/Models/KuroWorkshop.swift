import Foundation
import UniformTypeIdentifiers

struct WorkshopCredit: Codable, Equatable, Sendable {
    let slug: String
    let title: String
    let author: String
    let authorURL: URL?

    static let site = URL(string: "https://workshop.kurocat.cc/")!
}

enum KuroWorkshop {
    static let homepage = URL(string: "https://kurocat.cc/")!
    static let repository = URL(string: "https://github.com/chanke17/KuroCat")!

    /// The workshop's plaza of cats (`#plaza`) or of keyboards (`#keyboards`), from the app.
    static func plaza(_ kind: Kind) -> URL {
        let site = AppLinks.fromApp(WorkshopCredit.site)
        guard var parts = URLComponents(url: site, resolvingAgainstBaseURL: false) else { return site }
        parts.fragment = kind == .cat ? "plaza" : "keyboards"
        return parts.url ?? site
    }

    enum Kind: String, Sendable {
        case cat = "kurocat", keyboard = "kurokb"

        var type: UTType { UTType(importedAs: "cc.kurocat.\(rawValue)", conformingTo: .json) }
        var limit: Int { self == .cat ? 8 << 20 : 64 << 10 }
    }

    enum AssetError: LocalizedError {
        case invalid, artwork, unsupportedVersion, invalidLink, workMetadataUnavailable

        var errorDescription: String? {
            switch self {
            case .invalid: String(localized: "无法读取工坊素材。")
            case .artwork: String(localized: "这款外观依赖独立插画，暂不支持安装。")
            case .unsupportedVersion: String(localized: "暂不支持此工坊文件的格式版本。")
            case .invalidLink: String(localized: "这不是 KuroCat 工坊的作品链接。在作品详情页点「复制链接」后再粘贴。")
            case .workMetadataUnavailable: String(localized: "暂时读不到工坊的作品名称和署名，请稍后重试。")
            }
        }
    }

    struct WorkMetadata: Decodable, Sendable {
        let title: String
        let author: String
        let authorUrl: String?
    }

    struct Asset: Identifiable, Sendable {
        let id = UUID()
        let kind: Kind
        let data: Data
        let credit: WorkshopCredit
        let isGenerated: Bool

        enum Source: Equatable { case workshop, file }

        init(kind: Kind, data: Data, name: String, slug: String, source: Source = .workshop,
             metadata: WorkMetadata? = nil) throws {
            struct Header: Decodable {
                let formatVersion: Int?
                let name: String?
                let author: String?
                let authorUrl: String?
                let fishPocketGenerated: Bool?
            }
            guard !data.isEmpty, data.count <= kind.limit,
                  let header = try? JSONDecoder().decode(Header.self, from: data) else { throw AssetError.invalid }
            guard let version = header.formatVersion else { throw AssetError.invalid }
            guard (1...(kind == .cat ? 2 : 1)).contains(version) else { throw AssetError.unsupportedVersion }
            func label(_ value: String?, fallback: String) -> String {
                guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return fallback }
                return String(value.prefix(80))
            }
            // Choose a single credit source so a work never inherits a template author's link.
            let authorLink = metadata == nil ? header.authorUrl : metadata?.authorUrl
            let authorURL = authorLink.flatMap { URL(string: $0) }.flatMap { url in
                url.scheme == "https" && url.host != nil && url.user == nil && url.password == nil ? url : nil
            }
            // A skin made in Fish Pocket and exported again is the user's own, not a workshop work.
            let generated = kind == .cat && source == .file && header.fishPocketGenerated == true
            self.kind = kind
            self.isGenerated = generated
            self.data = data
            self.credit = WorkshopCredit(slug: slug, title: label(metadata?.title ?? header.name, fallback: name),
                                         author: label(metadata?.author ?? header.author, fallback: "KuroCat"), authorURL: authorURL)
        }
    }

    static func asset(at file: URL) async throws -> Asset {
        guard file.isFileURL, let kind = Kind(rawValue: file.pathExtension.lowercased()) else { throw AssetError.invalid }
        let data = try await DeskPetLibrary.readImportFile(file, limit: kind.limit)
        return try Asset(kind: kind, data: data, name: file.deletingPathExtension().lastPathComponent,
                         slug: UUID().uuidString, source: .file)
    }

    static func destination(for link: String) throws -> (kind: Kind, slug: String, url: URL) {
        guard let parts = URLComponents(string: link.trimmingCharacters(in: .whitespacesAndNewlines)),
              parts.scheme?.lowercased() == "https", parts.host?.lowercased() == WorkshopCredit.site.host,
              parts.user == nil, parts.password == nil, parts.port == nil else { throw AssetError.invalidLink }
        let path = parts.percentEncodedPath.split(separator: "/").map(String.init)
        let fragment = parts.percentEncodedFragment?.split(separator: "/").map(String.init) ?? []
        let kind: Kind, slug: String, filename: String
        if (path.isEmpty || path == ["index.html"]), fragment.count == 2, fragment[0] == "plaza" {
            // The workshop shares this public URL from the skin's detail sheet.
            (kind, slug, filename) = (.cat, fragment[1], "skin.kurocat")
        } else if path.count == 3, path[0] == "community", path[2] == "skin.kurocat" {
            (kind, slug, filename) = (.cat, path[1], path[2])
        } else if path.count == 3, path[0] == "community-keyboards", path[2] == "keyboard.json" {
            (kind, slug, filename) = (.keyboard, path[1], path[2])
        } else {
            throw AssetError.invalidLink
        }
        guard !slug.isEmpty, slug.utf8.count <= 100, slug.utf8.allSatisfy({
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95
        }) else { throw AssetError.invalidLink }
        let folder = kind == .cat ? "community" : "community-keyboards"
        let url = WorkshopCredit.site.appending(path: folder).appending(path: slug).appending(path: filename)
        return (kind, slug, url)
    }

    static func asset(from link: String) async throws -> Asset {
        let (kind, slug, url) = try destination(for: link)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        configuration.httpShouldSetCookies = false
        let session = URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        // Fetch only the selected work's public sidecar, not the workshop catalog.
        let metadataURL = url.deletingLastPathComponent().appending(path: "meta.json")
        async let metadata = workMetadata(from: metadataURL, session: session)
        let data = try await download(url, limit: kind.limit, session: session)
        let credit = try await metadata
        return try Asset(kind: kind, data: data, name: slug, slug: slug, metadata: credit)
    }

    private static func workMetadata(from url: URL, session: URLSession) async throws -> WorkMetadata {
        do {
            let data = try await download(url, limit: 16 << 10, session: session)
            let metadata = try JSONDecoder().decode(WorkMetadata.self, from: data)
            guard !metadata.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !metadata.author.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw AssetError.workMetadataUnavailable
            }
            return metadata
        } catch {
            try Task.checkCancellation()
            throw AssetError.workMetadataUnavailable
        }
    }

    private static func download(_ url: URL, limit: Int, session: URLSession) async throws -> Data {
        let (bytes, response) = try await session.bytes(from: url)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.expectedContentLength <= Int64(limit) else { throw AssetError.invalid }
        var data = Data()
        for try await byte in bytes {
            guard data.count < limit else { throw AssetError.invalid }
            data.append(byte)
        }
        return data
    }

    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }
}

struct WorkshopKeyboard: Codable, Equatable, Sendable {
    /// Who made it, for one from the workshop; nil for one an agent made (`creation`).
    let credit: WorkshopCredit?
    let json: String
    /// Made by an agent with `desk-pet keyboard`: the conversation it was made in, which 「继续修改」
    /// opens.
    var creation: StoredDeskPet.CreationOrigin? = nil

    /// What it is called: the workshop's title, or the `name` in the file.
    var title: String { credit?.title ?? Self.name(in: json) ?? "" }

    init(credit: WorkshopCredit, data: Data) throws {
        struct Theme: Decodable {
            let formatVersion: Int
            let colors: [String: ColorValue]
        }
        let theme = try JSONDecoder().decode(Theme.self, from: data)
        guard theme.formatVersion == 1 else { throw KuroWorkshop.AssetError.unsupportedVersion }
        let keys = ["mouseBody", "mouseBorder", "wheel", "base", "deck", "key", "keyBorder", "accent"]
        guard keys.allSatisfy({ key in
            guard case .string(let value)? = theme.colors[key] else { return false }
            return Self.isColor(value)
        }) else { throw KuroWorkshop.AssetError.invalid }
        self.credit = credit
        self.json = String(decoding: data, as: UTF8.self)
    }

    /// A keyboard an agent wrote (`desk-pet keyboard`), once `problem(in:)` found nothing wrong.
    init(agentFile text: String, creation: StoredDeskPet.CreationOrigin) {
        credit = nil
        json = text
        self.creation = creation
    }

    static let colorNames = ["base", "deck", "key", "keyBorder", "accent", "mouseBody", "mouseBorder", "wheel"]

    /// Why a keyboard file an agent wrote cannot be used, in words for it to fix, or nil. The rules
    /// are the workshop's guide to the format (its 投稿键盘 section), which the desk-pet skill gives.
    static func problem(in text: String) -> String? {
        let parsed: Any
        do { parsed = try JSONSerialization.jsonObject(with: Data(text.utf8)) }
        catch { return "not JSON: \((error as NSError).userInfo[NSDebugDescriptionErrorKey] as? String ?? error.localizedDescription)" }
        guard let theme = parsed as? [String: Any] else { return "the file must be a JSON object { … }" }
        guard let version = theme["formatVersion"] as? NSNumber, CFGetTypeID(version) == CFNumberGetTypeID() else {
            return "formatVersion must be 1"
        }
        if version.doubleValue > 1 { return "formatVersion \(version) is newer than this app reads (1)" }
        guard version.doubleValue == 1 else { return "formatVersion must be 1" }
        guard name(in: text) != nil else { return "name is missing" }
        guard let colors = theme["colors"] as? [String: Any] else { return "the colors object is missing" }
        for color in colorNames {
            guard let value = colors[color] else { return "colors.\(color) is missing" }
            guard let value = value as? String, isColor(value) else { return "colors.\(color) must be a \"#RRGGBB\" color" }
        }
        if let darkText = colors["darkText"] {
            guard let flag = darkText as? NSNumber, CFGetTypeID(flag) == CFBooleanGetTypeID() else {
                return "colors.darkText must be true or false"
            }
        }
        return nil
    }

    /// The file's `name`, trimmed, when it has one.
    static func name(in text: String) -> String? {
        guard let theme = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any],
              let name = (theme["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !name.isEmpty else { return nil }
        return name
    }

    private enum ColorValue: Decodable {
        case string(String), bool

        init(from decoder: Decoder) throws {
            let value = try decoder.singleValueContainer()
            if let string = try? value.decode(String.self) { self = .string(string) }
            else { _ = try value.decode(Bool.self); self = .bool }
        }
    }

    static func isColor(_ value: String) -> Bool {
        let digits = value.dropFirst().utf8
        return value.first == "#" && (digits.count == 6 || digits.count == 8) && digits.allSatisfy {
            (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0)
        }
    }
}
