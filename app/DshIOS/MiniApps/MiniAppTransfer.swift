import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    /// A Mini App as one file (`MiniAppArchive`), declared in app/project.yml.
    static let fishApp = UTType(exportedAs: MiniAppArchive.typeIdentifier, conformingTo: .json)
}

/// Exporting a Mini App to a file and importing one (MiniAppArchive.swift), in the international
/// edition only: the mainland edition tells the user Fish Pocket has no way to share a Mini App
/// (`MiniAppNotice`), and its safety assessment was told the same.
///
/// Exporting takes nothing away and checks nothing: whatever the app uses goes in the file. What
/// keeps someone else's code in its place is on the way in: an imported app lands in
/// `~/apps-imported` and runs restricted (`MiniApp.imported`) until the user's own Agent reads it
/// and makes it theirs (`MiniAppPresenter.adoptDraft`).
@MainActor
enum MiniAppTransfer {
    static var available: Bool { !Edition.isMainland }

    /// The app has data of its own (`.data`) that could go with it.
    static func hasData(_ app: MiniApp) -> Bool {
        let keys = (try? FileManager.default.contentsOfDirectory(atPath: app.folder.appending(path: MiniAppData.folderName).path)) ?? []
        return keys.contains { $0.hasSuffix(".json") && !$0.hasPrefix(".") }
    }

    /// The file, named after the app, in a folder of its own under the temporary directory.
    static func export(_ app: MiniApp, includeData: Bool) async throws -> URL {
        let folder = app.folder, name = app.name
        return try await Task.detached(priority: .userInitiated) {
            let data = try MiniAppArchive.pack(folder, name: name, includeData: includeData)
            let directory = FileManager.default.temporaryDirectory.appending(path: "miniapp-exports/\(UUID().uuidString)", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let url = directory.appending(path: "\(fileName(name)).\(MiniAppArchive.fileExtension)")
            try data.write(to: url, options: .atomic)
            return url
        }.value
    }

    /// The app's name, made safe for a file name.
    nonisolated static func fileName(_ name: String) -> String {
        let cleaned = name.components(separatedBy: CharacterSet(charactersIn: "/\\:?*\"<>|\0"))
            .joined(separator: "-").trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty || cleaned.hasPrefix(".") ? "Mini App" : String(cleaned.prefix(60))
    }

    /// The file at `url` as a new app under `~/apps-imported`; its id.
    static func importFile(_ url: URL) async throws -> String {
        try await Task.detached(priority: .userInitiated) {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            guard size <= MiniAppArchive.maxBytes / 3 * 4 + (1 << 20) else { throw MiniAppArchive.Failure.tooLarge }
            let contents = try MiniAppArchive.read(Data(contentsOf: url))
            return try MiniAppArchive.install(contents, into: MiniAppStore.importedRoot, others: [MiniAppStore.root])
        }.value
    }

    /// Each file imported, then the last one opened: its note says what restricted means and how
    /// to make it the user's own. What went wrong, said with a toast.
    static func importAndOpen(_ urls: [URL], model: AppModel?) async {
        var opened: String?
        for url in urls {
            do { opened = try await importFile(url) }
            catch { model?.showToast(message(error), tone: .warning) }
        }
        MiniAppStore.shared.refresh()
        if let opened { MiniAppPresenter.open(opened) }
    }

    /// What went wrong, for the user.
    static func message(_ error: Error) -> String {
        switch error as? MiniAppArchive.Failure {
        case .notArchive?: String(localized: "这个文件不是 Fish Pocket 导出的 Mini App。")
        case .newerVersion?: String(localized: "这个 Mini App 是用更新版本的 Fish Pocket 导出的，更新 App 后再导入。")
        case .tooLarge?: String(localized: "这个 Mini App 太大了，没法导出或导入。")
        case .unsafePath?: String(localized: "这个文件里有会写到 Mini App 文件夹外面的内容，没有导入。")
        case .notMiniApp?: String(localized: "这个文件里没有能打开的 Mini App 页面。")
        case nil: error.localizedDescription
        }
    }
}

extension View {
    /// 导出: asked first whether the app's data goes with it, when it has any; then the file, through
    /// the share sheet.
    func miniAppExport(_ app: Binding<MiniApp?>) -> some View {
        modifier(MiniAppExportDialog(app: app))
    }
}

private struct MiniAppExportDialog: ViewModifier {
    @Binding var app: MiniApp?
    /// Not there over the startup screen (a widget opened the app before the rest).
    @Environment(\.dshAppModel) private var model: AppModel?

    func body(content: Content) -> some View {
        content.confirmationDialog(Text("导出「\(app?.name ?? "")」"),
                                  isPresented: Binding(get: { app != nil }, set: { if !$0 { app = nil } }),
                                  titleVisibility: .visible, presenting: app) { app in
            if MiniAppTransfer.hasData(app) {
                Button("不含数据") { export(app, data: false) }
                Button("包含数据") { export(app, data: true) }
            } else {
                Button("导出") { export(app, data: false) }
            }
            Button("取消", role: .cancel) {}
        } message: { app in
            if MiniAppTransfer.hasData(app) {
                Text("导出成一个文件，可以自己留着，也可以发给别人。别人导入后，它先在受限模式下运行。数据是你在里面记下的内容，发给别人时一般不带。")
            } else {
                Text("导出成一个文件，可以自己留着，也可以发给别人。别人导入后，它先在受限模式下运行。")
            }
        }
    }

    private func export(_ app: MiniApp, data: Bool) {
        Task {
            do { presentShareSheet([try await MiniAppTransfer.export(app, includeData: data)]) }
            catch { model?.showToast(MiniAppTransfer.message(error), tone: .warning) }
        }
    }
}
