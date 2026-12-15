import SwiftUI
import Combine

/// What the storage page counts: measured once when the page opens, and again after a clear.
/// `progress` follows the real walk (the app, the engine's data, the caches), so the page can say
/// how far it has got instead of spinning.
@MainActor
final class StorageUsage: ObservableObject  {
    @Published private(set) var tally = StorageFootprint.Tally()
    @Published private(set) var deviceTotal: Int64 = 0
    @Published private(set) var deviceFree: Int64 = 0
    @Published private(set) var progress: Double = 0
    @Published private(set) var measured = false

    var cache: Int64 { tally[.cache] }
    /// The conversation itself, shown but never cleared from here.
    var conversation: Int64 { tally[.conversation] }
    /// What the app cannot run without: its own bundle (the engine and the built-in plugins are in
    /// it) and the plugins installed from the store.
    var necessary: Int64 { tally[.app] + tally[.plugins] }
    /// The rest of what the engine keeps: workspaces, Mini Apps, Bots' memory, logs, packages.
    var other: Int64 { tally[.other] }
    /// Everything the app takes.
    var app: Int64 { tally.total }

    /// The rest of the phone, this app aside.
    var deviceOther: Int64 { max(0, deviceTotal - deviceFree - app) }

    func measure() async {
        measured = false
        progress = 0.02
        let device = StorageFootprint.deviceSpace()
        deviceTotal = device.total
        deviceFree = device.free
        let groups: [(folder: URL, group: StorageFootprint.Group)] =
            StorageFootprint.Cache.allCases.map { ($0.url, .cache) }
            + StorageFootprint.conversationFolders.map { ($0, .conversation) }
            + [(StorageFootprint.pluginsFolder, .plugins)]
        progress = 0.06
        var tally = await StorageFootprint.walk(Bundle.main.bundleURL, into: StorageFootprint.Tally(), fallback: .app)
        progress = 0.3
        tally = await StorageFootprint.walk(EnginePaths.data, into: tally, groups: groups, fallback: .other)
        progress = 0.85
        tally = await StorageFootprint.walk(StorageFootprint.cachesRoot, into: tally, groups: groups, fallback: .other)
        self.tally = tally
        progress = 1
        measured = true
    }
}

/// 设置 → 存储空间: what the app keeps on the phone, in the shape people know from 微信's 存储空间 —
/// the phone's space at the top, then one card per kind of file. Only the caches can be cleared
/// here; the conversation card opens what takes the room, size only.
struct StoragePage: View {
    @StateObject private var usage = StorageUsage()
    @State private var route: Route?

    private enum Route: Hashable { case cache, data }

    var body: some View { statsBody.statsPage("storage") }

    @ViewBuilder private var statsBody: some View {
        List {
            Section {
                spaceBlock
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 4, trailing: 20))
            }

            Section { cacheCard }
            Section { dataCard }
            Section { otherCard }
            Section { necessaryCard }
        }
        .navigationTitle("存储空间")
        .navigationBarTitleDisplayMode(.inline)
        .task { if !usage.measured { await usage.measure() } }
        .dshNavigationDestination(item: $route) { route in
            switch route {
            case .cache: ClearCachePage(usage: usage) { self.route = nil }
            case .data: DataPage()
            }
        }
    }

    // MARK: The phone's space

    private var spaceBlock: some View {
        VStack(alignment: .leading, spacing: 10) {
            GeometryReader { proxy in
                let width = proxy.size.width
                HStack(spacing: 0) {
                    if usage.measured {
                        // At least the bar's rounded end: the app is usually well under 1% of the
                        // phone, which drew under a point and the legend's first colour was nowhere.
                        Rectangle().fill(Palette.ink)
                            .frame(width: usage.app > 0 ? max(6, width * fraction(usage.app)) : 0)
                        Rectangle().fill(Palette.secondary).frame(width: width * fraction(usage.deviceOther))
                    }
                    Rectangle().fill(Palette.control)
                }
            }
            .frame(height: 10)
            .clipShape(Capsule())

            HStack(spacing: 14) {
                legend("Fish Pocket 已用", Palette.ink)
                legend("设备已用", Palette.secondary)
                legend("设备可用", Palette.control)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("Fish Pocket 已用空间")
                    .font(.subheadline)
                    .foregroundStyle(Palette.secondary)
                if usage.measured {
                    Text(StorageFootprint.text(usage.app))
                        .font(.system(size: 34, weight: .semibold))
                        .foregroundStyle(Palette.ink)
                        .monospacedDigit()
                } else {
                    Text("正在计算 \(percentText)")
                        .font(.system(size: 33, weight: .semibold))
                        .foregroundStyle(Palette.ink)
                        .monospacedDigit()
                }
                Text(usage.measured ? shareLine : String(localized: "可能需要一些时间，请稍等。"))
                    .font(.footnote)
                    .foregroundStyle(Palette.secondary)
            }
            .padding(.top, 4)
        }
        .padding(.vertical, 10)
    }

    private func legend(_ title: LocalizedStringKey, _ color: Color) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(color)
                .frame(width: 9, height: 9)
            Text(title)
        }
        .font(.caption2)
        .foregroundStyle(Palette.secondary)
    }

    /// The percentage goes in as a string: a `%` inside a format string is not worth the risk.
    private var percentText: String { "\(Int(usage.progress * 100))%" }

    /// How much of the phone the app takes, in the words the legend uses.
    private var shareLine: String {
        guard usage.deviceTotal > 0 else { return " " }
        let share = Double(usage.app) / Double(usage.deviceTotal) * 100
        let text = share >= 10 ? String(Int(share.rounded())) + "%" : share >= 0.1 ? String(format: "%.1f%%", share) : "< 0.1%"
        return String(localized: "占据设备 \(text) 存储空间")
    }

    private func fraction(_ bytes: Int64) -> CGFloat {
        guard usage.deviceTotal > 0 else { return 0 }
        return min(1, max(0, CGFloat(Double(bytes) / Double(usage.deviceTotal))))
    }

    // MARK: The cards

    private var cacheCard: some View {
        card("缓存",
             bytes: usage.cache,
             hint: "插件图标、图片请求缓存、语音消息和 Mini App 编译产物。清掉后用到时会重新生成或重新下载，会话和已经发出去的消息不受影响；语音消息要重新合成，会再消耗一次用量。") {
            let clearable = usage.measured && usage.cache > 0
            Button("清理") { route = .cache }
                .buttonStyle(.capsule(.primary, height: 36, fill: false))
                .disabled(!clearable)
                .opacity(clearable ? 1 : 0.4)
        }
    }

    private var dataCard: some View {
        card("对话数据",
             bytes: usage.conversation,
             hint: "附件、会话记录和发出的动图是对话内容本身，这里只显示占用。") {
            Button("查看") { route = .data }
                .buttonStyle(.capsule(.secondary, height: 36, fill: false))
                .disabled(!usage.measured)
                .opacity(usage.measured ? 1 : 0.4)
        }
    }

    private var otherCard: some View {
        card("其他数据",
             bytes: usage.other,
             hint: "工作区里的文件、Mini App、Bot 的记忆、日志和下载的依赖等。工作区里用不着的文件，可以让 Agent 帮你删掉。") { EmptyView() }
    }

    private var necessaryCard: some View {
        card("必要文件",
             bytes: usage.necessary,
             hint: "App 本体、内置引擎和装好的插件。用不着的插件可以卸载。") { EmptyView() }
    }

    private func card<Action: View>(_ title: LocalizedStringKey, bytes: Int64, hint: LocalizedStringKey, @ViewBuilder action: () -> Action) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.subheadline)
                    .foregroundStyle(Palette.ink)
                if usage.measured {
                    Text(StorageFootprint.text(bytes))
                        .font(.system(size: 28, weight: .semibold))
                        .foregroundStyle(Palette.ink)
                        .monospacedDigit()
                } else {
                    ProgressView()
                        .controlSize(.small)
                        .frame(height: 34, alignment: .leading)
                }
                Text(hint)
                    .font(.footnote)
                    .foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            action()
        }
        .padding(.vertical, 6)
    }
}
