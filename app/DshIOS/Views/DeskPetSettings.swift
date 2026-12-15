import SwiftUI
import UniformTypeIdentifiers
import Combine

/// 探索 → 桌宠, in the settings look as 模型设置 is: the switches, the pets to pick from, the ways
/// to add one, size and position, the keyboard theme in use, and where KuroCat comes from.
struct DeskPetSettingsPage: View {
    var onCreate: (() -> Void)?
    var onRevise: ((StoredDeskPet.CreationOrigin) -> Void)?
    @EnvironmentObject private var app: AppModel
    @StateObject private var imports = DeskPetImports()
    @State private var choosingFile = false
    @AppStorage(PetDefaults.standby) private var standbyEnabled = true
    @AppStorage(PetDefaults.enabled) private var enabled = PetDefaults.initiallyEnabled
    @AppStorage(PetDefaults.style) private var style = PetDefaults.initialStyle
    @AppStorage(PetDefaults.size) private var size = PetDefaults.initialSize
    @AppStorage(PetDefaults.x) private var x = 0.0
    @AppStorage(PetDefaults.y) private var y = 1.0
    /// `-dshOpen deskpetworkshop` (Debug): 从工坊添加 pushed on top, for screenshots.
    @State private var workshopForChecks = false

    var body: some View { statsBody.statsPage("desk-pet") }

    @ViewBuilder private var statsBody: some View {
        let selected = DeskPetStyle(id: style, library: .shared)
        let shown = enabled && selected != nil
        List {
            Section {
                Toggle(isOn: Binding(get: { shown }, set: { enabled = $0 })) {
                    Label("显示桌宠", systemImage: "pawprint")
                }
                .disabled(selected == nil)
                // Greyed out the switch alone; the label fades with it.
                Toggle(isOn: $standbyEnabled) { Label("待机动作", systemImage: "moon.zzz").opacity(shown ? 1 : 0.4) }
                    .disabled(!shown)
            } footer: {
                Text("桌宠显示在会话和 Bot 聊天里，跟着你打字、陪 AI 干活，拖动可以换位置，长按可以关闭。开着待机动作时，10 秒没有动静它会打个盹。")
            }

            Section {
                DeskPetGallery(style: $style, enabled: $enabled, onRevise: onRevise)
            } header: {
                Text("桌宠外观")
            }

            Section {
                NavigationLink { DeskPetWorkshopPage().settingsStyle() } label: {
                    row("从 KuroCat 工坊添加", "storefront", detail: "社区作者做的猫咪外观和键盘主题")
                }
                Button {
                    onCreate?()
                    app.newSessionRequest = NewSessionRequest(draft: DeskPetAgent.draft)
                } label: {
                    row("用 AI 创建", "sparkles", detail: "说说想要什么样的猫咪外观或键盘，AI 来做")
                }
                .disabled(app.workspaces.isEmpty)
                Button { choosingFile = true } label: {
                    row("从文件导入", "folder", detail: "图片（PNG、JPEG、GIF、WebP）或下载的工坊文件") {
                        if imports.busy { ProgressView() }
                    }
                }
                .disabled(imports.busy)
            } header: {
                Text("添加宠物")
            } footer: {
                Text(DeskPetWorkshopPage.thirdParty)
            }

            if shown, let selected {
                Section {
                    selected.sprite(activity: .resting)
                        .frame(width: CGFloat(size), height: CGFloat(size))
                        .frame(maxWidth: .infinity, minHeight: PetDefaults.sizes.upperBound / 2)
                        .padding(.vertical, 8)
                        .accessibilityHidden(true)
                    HStack(spacing: 12) {
                        Image(systemName: "pawprint").font(.caption2).foregroundStyle(.secondary)
                        // Whole points without `step`: from iOS 26 a stepped slider draws a dot per step.
                        Slider(value: Binding(get: { size }, set: { size = $0.rounded() }), in: PetDefaults.sizes) { Text("大小") }
                        Image(systemName: "pawprint").font(.title3).foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .contain)
                    Button { x = 0; y = 1 } label: { Label("重置位置", systemImage: "arrow.counterclockwise") }
                } header: {
                    Text("大小和位置")
                } footer: {
                    Text("在会话里拖动桌宠来换位置，重置后回到左下角。")
                }
            }

            if let keyboard = DeskPetLibrary.shared.keyboard {
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: keyboard.title)
                        if let credit = keyboard.credit {
                            WorkshopAuthor(credit: credit)
                        } else if keyboard.creation != nil {
                            Text("AI 在对话里做的").font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    if let origin = keyboard.creation, let onRevise {
                        Button("继续修改") { onRevise(origin) }
                    }
                    Button("恢复默认键盘") {
                        do { try DeskPetLibrary.shared.selectKeyboard(nil) }
                        catch { app.showToast(error.localizedDescription, tone: .warning) }
                    }
                } header: {
                    Text("键盘主题")
                }
            }

            Section {
                Link(destination: AppLinks.fromApp(KuroWorkshop.homepage)) { outbound("KuroCat 官网", "globe") }
                Link(destination: KuroWorkshop.repository) { outbound("KuroCat GitHub", "chevron.left.forwardslash.chevron.right") }
            } header: {
                Text("关于 KuroCat")
            } footer: {
                Text("小黑猫来自开源桌宠 KuroCat（MIT 许可）。工坊里的作品由社区作者制作，版权归各自作者。")
            }
        }
        .groupedList()
        .navigationTitle("桌宠")
        .navigationBarTitleDisplayMode(.inline)
        .deskPetImports(imports, choosingFile: $choosingFile)
        #if DEBUG
        .navigationDestination(isPresented: $workshopForChecks) { DeskPetWorkshopPage().settingsStyle() }
        .task {
            guard UserDefaults.standard.string(forKey: "dshOpen") == "deskpetworkshop" else { return }
            try? await Task.sleep(for: .milliseconds(400))
            workshopForChecks = true
        }
        #endif
    }

    private func row(_ title: LocalizedStringKey, _ icon: String, detail: LocalizedStringKey) -> some View {
        row(title, icon, detail: detail) { EmptyView() }
    }

    /// A row's name with a line on what it does under it, as on 模型设置.
    private func row(_ title: LocalizedStringKey, _ icon: String, detail: LocalizedStringKey,
                     @ViewBuilder trailing: () -> some View) -> some View {
        HStack(spacing: 8) {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                    Text(detail).font(.footnote).foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: icon)
            }
            Spacer(minLength: 8)
            trailing()
        }
        .contentShape(Rectangle())
    }

    private func outbound(_ title: LocalizedStringKey, _ icon: String) -> some View {
        HStack {
            Label(title, systemImage: icon).foregroundStyle(Palette.ink)
            Spacer(minLength: 8)
            Image(systemName: "arrow.up.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
        }
    }
}

/// 从 KuroCat 工坊添加: the workshop's works stay on its site, so this page walks through getting
/// one from there — open the right plaza in Safari, copy a cat's link or download a keyboard,
/// come back and paste or pick the file. Each way ends on a preview before anything is installed.
struct DeskPetWorkshopPage: View {
    @StateObject private var imports = DeskPetImports()
    @State private var choosingFile = false

    /// The workshop is someone else's site with community uploads: said where the ways in are.
    static let thirdParty: LocalizedStringKey = "工坊是第三方网站，作品由社区作者发布。Fish Pocket 不审核也不对其内容负责，安装前请自行判断是否安全、合规。"

    var body: some View {
        List {
            Section {
                Label { Text(Self.thirdParty) } icon: { Image(systemName: "exclamationmark.shield") }
                    .font(.footnote)
                    .foregroundStyle(Palette.secondary)
            }
            Section {
                Link(destination: KuroWorkshop.plaza(.cat)) {
                    step(1) { Text("打开皮肤广场，挑一只喜欢的猫") } trailing: { leaves }
                }
                step(2) { Text("点开作品，在详情页点「复制链接」") }
                step(3) { Text("回到这里，粘贴链接") } trailing: {
                    if imports.busy {
                        ProgressView()
                    } else {
                        PasteButton(payloadType: String.self) { strings in
                            guard let link = strings.first else { return }
                            Task { @MainActor in imports.paste(link) }
                        }
                        .labelStyle(.titleOnly)
                        .buttonBorderShape(.capsule)
                        .tint(Palette.ink)
                    }
                }
            } header: {
                Text("猫咪外观")
            } footer: {
                Text("粘贴后先预览动作，确认了再安装。")
            }

            Section {
                Link(destination: KuroWorkshop.plaza(.keyboard)) {
                    step(1) { Text("打开键盘广场，挑一套配色") } trailing: { leaves }
                }
                step(2) { Text("点「下载 .kurokb」，文件会存进「文件」App 的「下载」") }
                Button { choosingFile = true } label: {
                    step(3) { Text("回到这里，选择下载的文件") } trailing: {
                        Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                    }
                }
                .disabled(imports.busy)
            } header: {
                Text("键盘主题")
            } footer: {
                Text("猫咪外观的「下载 .kurocat」文件也可以这样装。")
            }
        }
        .groupedList()
        .navigationTitle("从工坊添加")
        .navigationBarTitleDisplayMode(.inline)
        .deskPetImports(imports, choosingFile: $choosingFile)
    }

    private var leaves: some View {
        Image(systemName: "arrow.up.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
    }

    private func step(_ number: Int, @ViewBuilder _ text: () -> Text) -> some View {
        step(number, text) { EmptyView() }
    }

    /// A numbered step: the number in a ring, what to do, and the step's own control at the end.
    private func step(_ number: Int, @ViewBuilder _ text: () -> Text,
                      @ViewBuilder trailing: () -> some View) -> some View {
        HStack(spacing: 12) {
            Text(verbatim: "\(number)")
                .font(.footnote.weight(.semibold).monospacedDigit())
                .foregroundStyle(Palette.ink)
                .frame(width: 24, height: 24)
                .overlay(Circle().strokeBorder(Palette.stroke))
                .accessibilityHidden(true)
            text().foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            trailing()
        }
        .contentShape(Rectangle())
    }
}

/// Installing from a pasted link or a picked file: one at a time, each ending on a preview
/// (workshop works) or straight in the gallery (a picture). Shared by both pages.
@MainActor
final class DeskPetImports: ObservableObject  {
    @Published private(set) var busy = false
    @Published var preview: DeskPetLibrary.ImportPreview?
    fileprivate var app: AppModel?

    func paste(_ link: String) {
        run {
            let asset = try await KuroWorkshop.asset(from: link)
            self.preview = try await DeskPetLibrary.shared.prepareImport(asset)
        }
    }

    func open(_ result: Result<URL, Error>) {
        run {
            let file = try result.get()
            if KuroWorkshop.Kind(rawValue: file.pathExtension.lowercased()) != nil {
                let asset = try await KuroWorkshop.asset(at: file)
                self.preview = try await DeskPetLibrary.shared.prepareImport(asset)
            } else {
                try await DeskPetLibrary.shared.importFile(file)
                self.app?.showToast(String(localized: "宠物已加入桌宠外观"), tone: .success)
            }
        }
    }

    private func run(_ operation: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do { try await operation() }
            catch is CancellationError { }
            catch {
                if (error as NSError).code != NSUserCancelledError {
                    app?.showToast(error.localizedDescription, tone: .warning)
                }
            }
        }
    }
}

private struct DeskPetImportsModifier: ViewModifier {
    @ObservedObject var imports: DeskPetImports
    @Binding var choosingFile: Bool
    @EnvironmentObject private var app: AppModel

    func body(content: Content) -> some View {
        content
            .onAppear { imports.app = app }
            // Files providers can report a workshop download as JSON or generic data.
            .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.item]) { imports.open($0) }
            .sheet(item: $imports.preview) { preview in
                SheetStack { DeskPetImportPreview(preview: preview) }.sheetNotices()
            }
    }
}

private extension View {
    func deskPetImports(_ imports: DeskPetImports, choosingFile: Binding<Bool>) -> some View {
        modifier(DeskPetImportsModifier(imports: imports, choosingFile: choosingFile))
    }
}
