import ImageIO
import UIKit
import UniformTypeIdentifiers
import Combine

struct StoredDeskPet: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    var name: String
    let width: Int
    let height: Int
    var workshop: WorkshopCredit? = nil
    var generatedSkin: Bool? = nil
    /// Made by an agent with `desk-pet add`: the conversation it was made in, which 「继续修改」
    /// opens. Only these can an agent replace.
    var creation: CreationOrigin? = nil
    var imageRevision: UUID? = nil

    struct CreationOrigin: Codable, Equatable, Sendable {
        let sessionId: String
    }

    var hasSkin: Bool { workshop != nil || generatedSkin == true }
}

@MainActor
final class DeskPetLibrary: ObservableObject  {
    static let shared = DeskPetLibrary()
    private nonisolated static let maxBytes = 16 << 20
    @Published private(set) var pets: [StoredDeskPet] = []
    @Published private(set) var keyboard: WorkshopKeyboard?
    @Published var preview: StoredDeskPet?
    @Published var importPreview: ImportPreview?
    private let root = URL.applicationSupportDirectory.appending(path: "DeskPets", directoryHint: .isDirectory)

    var styles: [DeskPetStyle] { DeskPetStyle.builtIn + pets.map(DeskPetStyle.custom) }

    private init() {
        let folders = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        pets = folders.compactMap { folder in
            guard let id = UUID(uuidString: folder.lastPathComponent),
                  let data = try? Data(contentsOf: folder.appending(path: "pet.json")),
                  let pet = try? JSONDecoder().decode(StoredDeskPet.self, from: data),
                  pet.id == id, pet.width > 0, pet.height > 0,
                  FileManager.default.fileExists(atPath: imageURL(for: pet).path) else { return nil }
            return pet
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let defaults = UserDefaults.standard
        if let selection = defaults.string(forKey: PetDefaults.style),
           !styles.contains(where: { $0.id == selection }) {
            defaults.set(PetDefaults.initialStyle, forKey: PetDefaults.style)
        }
        if let data = try? Data(contentsOf: keyboardURL) {
            keyboard = try? JSONDecoder().decode(WorkshopKeyboard.self, from: data)
        }
    }

    private var keyboardURL: URL { root.appending(path: "keyboard.json") }

    func selectKeyboard(_ theme: WorkshopKeyboard?) throws {
        if let theme {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try JSONEncoder().encode(theme).write(to: keyboardURL, options: .atomic)
        } else if FileManager.default.fileExists(atPath: keyboardURL.path) {
            try FileManager.default.removeItem(at: keyboardURL)
        }
        keyboard = theme
    }

    struct ImportPreview: Identifiable {
        let asset: KuroWorkshop.Asset
        let thumbnail: Data?
        let keyboard: WorkshopKeyboard?

        var id: UUID { asset.id }
    }

    func prepareImport(_ asset: KuroWorkshop.Asset) async throws -> ImportPreview {
        switch asset.kind {
        case .cat:
            return ImportPreview(asset: asset, thumbnail: try await skinThumbnail(asset.data), keyboard: nil)
        case .keyboard:
            return ImportPreview(asset: asset, thumbnail: nil,
                                 keyboard: try WorkshopKeyboard(credit: asset.credit, data: asset.data))
        }
    }

    func install(_ preview: ImportPreview) throws {
        let asset = preview.asset
        let selected: String
        switch asset.kind {
        case .cat:
            guard let thumbnail = preview.thumbnail else { throw KuroWorkshop.AssetError.invalid }
            if asset.isGenerated {
                selected = try add(thumbnail, name: asset.credit.title, skin: asset.data).id.uuidString
            } else if let existing = pets.first(where: { $0.workshop?.slug == asset.credit.slug }) {
                let name = existing.name == existing.workshop?.title ? asset.credit.title : existing.name
                selected = try add(thumbnail, name: name, id: existing.id, workshop: asset.credit,
                                   skin: asset.data, replacing: true).id.uuidString
            } else {
                selected = try add(thumbnail, name: asset.credit.title, workshop: asset.credit, skin: asset.data).id.uuidString
            }
        case .keyboard:
            guard let keyboard = preview.keyboard else { throw KuroWorkshop.AssetError.invalid }
            try selectKeyboard(keyboard)
            selected = PetDefaults.kuroCatSelected
                ? UserDefaults.standard.string(forKey: PetDefaults.style) ?? PetDefaults.initialStyle
                : PetDefaults.initialStyle
        }
        let defaults = UserDefaults.standard
        defaults.set(selected, forKey: PetDefaults.style)
        defaults.set(true, forKey: PetDefaults.enabled)
    }

    /// A skin an agent wrote (`desk-pet add`). The renderer that will draw it checks it first, so
    /// a skin it cannot draw is refused with the reason, for the agent to fix. `replacing` is a pet
    /// an agent made before, changed in place.
    func addAgentSkin(_ skin: String, origin: StoredDeskPet.CreationOrigin,
                      replacing: StoredDeskPet?) async throws -> StoredDeskPet {
        let page = KuroWorkshopPage()
        let name: String
        switch try await page.check(skin: skin) {
        case .success(let checked): name = checked
        case .failure(let failure): throw failure
        }
        let thumbnail = try await page.thumbnail(skin: skin)
        try Task.checkCancellation()
        guard let replacing else { return try add(thumbnail, name: name, skin: Data(skin.utf8), creation: origin) }
        guard pets.contains(where: { $0.id == replacing.id }) else { throw CocoaError(.fileNoSuchFile) }
        return try add(thumbnail, name: name, id: replacing.id, skin: Data(skin.utf8), creation: origin, replacing: true)
    }

    private func skinThumbnail(_ data: Data) async throws -> Data {
        guard let skin = String(data: data, encoding: .utf8) else { throw KuroWorkshop.AssetError.invalid }
        let thumbnail = try await KuroWorkshopPage().thumbnail(skin: skin)
        try Task.checkCancellation()
        return thumbnail
    }

    func imageURL(for pet: StoredDeskPet) -> URL {
        folder(for: pet.id).appending(path: "image")
    }

    func skinJSON(for pet: StoredDeskPet) -> String? {
        try? String(contentsOf: folder(for: pet.id).appending(path: "skin.json"), encoding: .utf8)
    }

    private func folder(for id: UUID) -> URL {
        root.appending(path: id.uuidString, directoryHint: .isDirectory)
    }

    func rename(_ pet: StoredDeskPet, to name: String) throws {
        guard let index = pets.firstIndex(where: { $0.id == pet.id }) else { return }
        var updated = pets[index]
        updated.name = Self.displayName(name)
        try writeMetadata(updated)
        pets[index] = updated
        sortPets()
    }

    private func writeMetadata(_ pet: StoredDeskPet) throws {
        try JSONEncoder().encode(pet).write(to: folder(for: pet.id).appending(path: "pet.json"), options: .atomic)
    }

    func remove(_ pet: StoredDeskPet) throws {
        guard pets.contains(where: { $0.id == pet.id }) else { return }
        try FileManager.default.removeItem(at: folder(for: pet.id))
        pets.removeAll { $0.id == pet.id }
        if preview?.id == pet.id { preview = nil }
        let defaults = UserDefaults.standard
        if defaults.string(forKey: PetDefaults.style) == pet.id.uuidString {
            defaults.set(PetDefaults.initialStyle, forKey: PetDefaults.style)
        }
    }

    func export(_ pet: StoredDeskPet) throws -> (Data, UTType) {
        guard pet.workshop == nil else { throw CocoaError(.fileReadNoPermission) }
        if pet.generatedSkin == true {
            let data = try Data(contentsOf: folder(for: pet.id).appending(path: "skin.json"))
            // Marked, so importing the file again makes it the user's own skin, not a workshop work.
            guard var skin = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw InvalidPetImage() }
            skin["fishPocketGenerated"] = true
            return (try JSONSerialization.data(withJSONObject: skin, options: .withoutEscapingSlashes), KuroWorkshop.Kind.cat.type)
        }
        let data = try Data(contentsOf: imageURL(for: pet))
        guard let source = Self.source(data), let id = CGImageSourceGetType(source) as String?,
              let type = UTType(id) else { throw InvalidPetImage() }
        return (data, type)
    }

    func importFile(_ url: URL) async throws {
        let data = try await Self.readImportFile(url, limit: Self.maxBytes)
        try add(data, name: url.deletingPathExtension().lastPathComponent)
    }

    nonisolated static func readImportFile(_ url: URL, limit: Int) async throws -> Data {
        try await Task.detached(priority: .userInitiated) {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            // Let Files providers make cloud-backed documents available before reading them.
            var coordinationError: NSError?
            var result: Result<Data, Error>?
            NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &coordinationError) { source in
                result = Result {
                    let file = try FileHandle(forReadingFrom: source)
                    defer { try? file.close() }
                    return try file.read(upToCount: limit + 1) ?? Data()
                }
            }
            if let coordinationError { throw coordinationError }
            guard let result else { throw CocoaError(.fileReadUnknown) }
            return try result.get()
        }.value
    }

    @discardableResult
    func add(_ data: Data, name: String, id: UUID = UUID(), workshop: WorkshopCredit? = nil,
             skin: Data? = nil, creation: StoredDeskPet.CreationOrigin? = nil,
             replacing: Bool = false) throws -> StoredDeskPet {
        let index = pets.firstIndex { $0.id == id }
        if !replacing, let index { return pets[index] }
        guard let image = Self.source(data),
              let properties = CGImageSourceCopyPropertiesAtIndex(image, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              (1...4096).contains(width), (1...4096).contains(height),
              CGImageSourceCreateThumbnailAtIndex(image, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceThumbnailMaxPixelSize: 64,
              ] as CFDictionary) != nil else { throw InvalidPetImage() }
        let orientation = properties[kCGImagePropertyOrientation] as? Int ?? 1
        let rotated = (5...8).contains(orientation)
        let pet = StoredDeskPet(id: id, name: Self.displayName(name),
                                width: rotated ? height : width, height: rotated ? width : height,
                                workshop: workshop, generatedSkin: skin != nil && workshop == nil ? true : nil,
                                creation: creation, imageRevision: replacing ? UUID() : nil)
        let fm = FileManager.default
        let staging = root.appending(path: ".\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? fm.removeItem(at: staging) }
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        try data.write(to: staging.appending(path: "image"))
        if let skin { try skin.write(to: staging.appending(path: "skin.json")) }
        try JSONEncoder().encode(pet).write(to: staging.appending(path: "pet.json"))
        let destination = folder(for: id)
        if let index {
            _ = try fm.replaceItemAt(destination, withItemAt: staging)
            pets[index] = pet
        } else {
            try fm.moveItem(at: staging, to: destination)
            pets.append(pet)
        }
        sortPets()
        return pet
    }

    private func sortPets() {
        pets.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private static func displayName(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? String(localized: "桌宠") : String(trimmed.prefix(80))
    }

    private nonisolated static func source(_ data: Data) -> CGImageSource? {
        guard !data.isEmpty, data.count <= maxBytes,
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let type = CGImageSourceGetType(source) as String?,
              let contentType = UTType(type), [.png, .jpeg, .gif, .webP].contains(contentType) else { return nil }
        return source
    }

    nonisolated static func picture(at url: URL, thumbnail: Bool = false) -> UIImage? {
        guard let data = try? Data(contentsOf: url), let source = source(data) else { return nil }
        if !thumbnail, let animated = AnimatedPicture.decode(data, longEdge: 600) { return animated }
        guard let frame = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: thumbnail ? 160 : 600,
        ] as CFDictionary) else { return nil }
        return UIImage(cgImage: frame)
    }
}

private struct InvalidPetImage: LocalizedError {
    var errorDescription: String? { String(localized: "请选择 16 MB 以内、边长不超过 4096 像素的 PNG、JPEG、GIF 或 WebP 图片。") }
}
