import SwiftUI
import UniformTypeIdentifiers

struct DeskPetGallery: View {
    @Binding var style: String
    @Binding var enabled: Bool
    var onRevise: ((StoredDeskPet.CreationOrigin) -> Void)?
    @EnvironmentObject private var app: AppModel
    @State private var renameTarget: StoredDeskPet?
    @State private var previewTarget: StoredDeskPet?
    @State private var deleteTarget: StoredDeskPet?
    @State private var name = ""
    @State private var exporting = false
    @State private var document: PetExport?
    @State private var filename = ""
    private var library: DeskPetLibrary { .shared }

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 116), spacing: 12)], spacing: 12) {
            ForEach(library.styles, id: \.id) { option in tile(option) }
        }
        .padding(.vertical, 8)
        .alert("重命名", isPresented: presented($renameTarget), presenting: renameTarget) { pet in
            TextField("名称", text: $name)
            Button("取消", role: .cancel) {}
            Button("保存") {
                let name = name
                Task {
                    // Checked first, signed in first (mainland edition).
                    guard await NameCheck.approve([(.petName, name)], scene: .petRename, app: app) else { return }
                    do { try library.rename(pet, to: name) }
                    catch { report(error) }
                }
            }
            .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .confirmationDialog("删除宠物？", isPresented: presented($deleteTarget), titleVisibility: .visible, presenting: deleteTarget) { option in
            Button("删除", role: .destructive) {
                do { try library.remove(option) }
                catch { report(error) }
            }
        } message: { option in
            Text(verbatim: option.name)
        }
        .sheet(item: $previewTarget) { pet in
            SheetStack {
                DeskPetPreview(pet: pet) { origin in
                    previewTarget = nil
                    onRevise?(origin)
                }
            }.sheetNotices()
        }
        .fileExporter(isPresented: $exporting, document: document, contentType: document?.type ?? .png, defaultFilename: filename) { result in
            if case .failure(let error) = result { report(error) }
            document = nil
        }
    }

    /// Every tile is the same shape — picture, name, one line for the workshop author (blank when
    /// there is none) — so the rows line up however many pets there are. The menu sits on the card.
    private func tile(_ option: DeskPetStyle) -> some View {
        let selected = option.id == style
        let pet: StoredDeskPet? = if case .custom(let pet) = option { pet } else { nil }
        return Button {
            style = option.id
            enabled = true
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                ZStack(alignment: .topTrailing) {
                    option.thumbnail
                        .frame(height: 66)
                        .frame(maxWidth: .infinity)
                        .accessibilityHidden(true)
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(Palette.ink)
                            .accessibilityHidden(true)
                    }
                }
                .padding(.bottom, 4)
                // Shrinks a little before it cuts: at the grid's narrowest (Duo open) 「KuroCat 小黑猫」 lost its end.
                option.title.font(.subheadline.weight(selected ? .semibold : .regular)).lineLimit(1).minimumScaleFactor(0.8)
                Text(verbatim: pet?.workshop?.author ?? " ")
                    .font(.caption)
                    .foregroundStyle(Palette.secondary)
                    .lineLimit(1)
                    .accessibilityHidden(pet?.workshop == nil)
            }
            // Room for the menu in the bottom corner.
            .padding(.trailing, pet == nil ? 0 : 26)
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(Palette.ink)
            .background(selected ? Palette.bubble : Palette.field, in: RoundedRectangle(cornerRadius: 14))
            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(selected ? Palette.ink : Palette.stroke, lineWidth: selected ? 1.5 : 1) }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityActions {
            if let pet {
                Button("重命名") { beginRename(pet) }
                Button("删除") { deleteTarget = pet }
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if let pet {
                Menu { actions(pet) } label: {
                    Image(systemName: "ellipsis.circle")
                        .foregroundStyle(Palette.secondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(Text("管理宠物"))
            }
        }
    }

    @ViewBuilder private func actions(_ pet: StoredDeskPet) -> some View {
        Button { previewTarget = pet } label: { Label("预览宠物", systemImage: "eye") }
        if let url = pet.workshop?.authorURL {
            Link(destination: url) { Label("作者主页", systemImage: "person.crop.circle") }
        }
        Button { beginRename(pet) } label: { Label("重命名", systemImage: "pencil") }
        if pet.workshop == nil {
            Button {
                do {
                    let (data, type) = try library.export(pet)
                    document = PetExport(data: data, type: type)
                    filename = pet.name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: "\\", with: "-")
                    exporting = true
                } catch { report(error) }
            } label: { Label("导出宠物", systemImage: "square.and.arrow.up") }
        }
        Button(role: .destructive) { deleteTarget = pet } label: { Label("删除", systemImage: "trash") }
    }

    private func beginRename(_ pet: StoredDeskPet) { name = pet.name; renameTarget = pet }

    private func presented<Value>(_ target: Binding<Value?>) -> Binding<Bool> {
        Binding(get: { target.wrappedValue != nil }, set: { if !$0 { target.wrappedValue = nil } })
    }

    private func report(_ error: Error) {
        if (error as NSError).code != NSUserCancelledError { app.showToast(error.localizedDescription, tone: .warning) }
    }
}

private struct PetExport: FileDocument {
    static let readableContentTypes: [UTType] = [.png, .jpeg, .gif, .webP, KuroWorkshop.Kind.cat.type]
    let data: Data
    let type: UTType

    init(data: Data, type: UTType) { self.data = data; self.type = type }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.data = data
        type = configuration.contentType
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

struct DeskPetPreview: View {
    let pet: StoredDeskPet
    var onRevise: ((StoredDeskPet.CreationOrigin) -> Void)?
    @Environment(\.dismiss) private var dismiss
    @AppStorage(PetDefaults.style) private var style = PetDefaults.initialStyle
    @AppStorage(PetDefaults.enabled) private var enabled = PetDefaults.initiallyEnabled

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                DeskPetStyle.custom(pet).sprite(activity: .resting)
                    .frame(maxWidth: 240).frame(height: 200)
                    .accessibilityHidden(true)
                Text(verbatim: pet.name).font(.headline)
                Button("立即使用") {
                    guard DeskPetLibrary.shared.pets.contains(where: { $0.id == pet.id }) else { dismiss(); return }
                    style = pet.id.uuidString
                    enabled = true
                    dismiss()
                }
                .buttonStyle(.capsule())
                if let origin = pet.creation, let onRevise {
                    Button("继续修改") { onRevise(origin) }
                        .buttonStyle(.capsule(.secondary))
                }
            }
            .frame(maxWidth: .infinity)
            .padding(20)
        }
        .background(Palette.background)
        .navigationTitle("预览宠物")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct DeskPetImportPreview: View {
    @ObservedObject var preview: DeskPetLibrary.ImportPreview
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var activity = PetActivity.resting
    @State private var animation = 0

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                KuroWorkshopScene(skin: skin, keyboard: preview.keyboard, activity: activity.workshopName)
                    .id(animation)
                    .frame(maxWidth: 280)
                    .frame(height: 220)
                    .accessibilityHidden(true)
                Text(verbatim: preview.asset.credit.title).font(.headline)
                if !preview.asset.isGenerated { WorkshopAuthor(credit: preview.asset.credit) }
                Button("安装并使用") {
                    do {
                        try DeskPetLibrary.shared.install(preview)
                        dismiss()
                        app.showToast(String(localized: "已安装工坊素材"), tone: .success)
                    } catch {
                        app.showToast(error.localizedDescription, tone: .warning)
                    }
                }
                .buttonStyle(.capsule())
                Button("播放动作") {
                    activity = .celebrating
                    animation += 1
                }
                .buttonStyle(.capsule(.secondary))
            }
            .frame(maxWidth: .infinity)
            .padding(20)
        }
        .background(Palette.background)
        .navigationTitle("预览")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var skin: String? {
        guard preview.asset.kind == .cat else { return nil }
        return String(data: preview.asset.data, encoding: .utf8)
    }
}
