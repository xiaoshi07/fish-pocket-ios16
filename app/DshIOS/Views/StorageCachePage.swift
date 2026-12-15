import SwiftUI

/// 存储空间 → 清理缓存: the caches, each with its size, ticked to be cleared. Nothing goes before
/// the user has read what clearing may break and said yes; afterwards the toast says what it freed.
struct ClearCachePage: View {
    @EnvironmentObject private var app: AppModel
    @ObservedObject var usage: StorageUsage
    /// Back to the storage page, whose numbers have been measured again.
    let done: () -> Void

    @State private var selection: Set<String> = []
    @State private var sizes: [String: Int64] = [:]
    @State private var confirming = false
    @State private var clearing = false

    private var items: [StorageFootprint.Cache] { StorageFootprint.Cache.allCases }
    private var chosen: [StorageFootprint.Cache] { items.filter { selection.contains($0.id) } }

    /// What the ticked caches take now, which is what clearing them frees.
    private var selectedBytes: Int64 { chosen.reduce(0) { $0 + (sizes[$1.id] ?? 0) } }

    var body: some View {
        List {
            Section {
                ForEach(items) { item in row(item) }
            } header: {
                Text("缓存")
            } footer: {
                Text("语音消息清掉后要重新合成，会再消耗一次用量。")
            }
        }
        .navigationTitle("清理缓存")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) { bottomBar }
        .task { await measure() }
        .alert("清理缓存？", isPresented: $confirming) {
            Button("取消", role: .cancel) {}
            Button("仍要清理", role: .destructive) { Task { await clear() } }
        } message: {
            Text(warning)
        }
    }

    private func row(_ item: StorageFootprint.Cache) -> some View {
        let ticked = selection.contains(item.id)
        return Button {
            Haptics.select()
            if ticked { selection.remove(item.id) } else { selection.insert(item.id) }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: ticked ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(ticked ? Palette.ink : Palette.faint)
                Text(title(item))
                    .foregroundStyle(Palette.ink)
                Spacer(minLength: 8)
                Text(StorageFootprint.text(sizes[item.id] ?? 0))
                    .foregroundStyle(Palette.secondary)
                    .monospacedDigit()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(clearing)
    }

    private func title(_ item: StorageFootprint.Cache) -> LocalizedStringKey {
        switch item {
        case .pluginStore: "插件图标与索引"
        case .miniApps: "Mini App 编译产物"
        case .voiceMessages: "语音消息"
        case .requestImages: "图片请求缓存"
        }
    }

    /// What clearing a cache costs afterwards, one sentence each.
    private func cost(_ item: StorageFootprint.Cache) -> String {
        switch item {
        case .pluginStore: String(localized: "插件商店的图标和列表要重新下载，没联网时暂时看不到。")
        case .miniApps: String(localized: "Mini App 下次更新时要重新编译，会慢一些。")
        case .voiceMessages: String(localized: "语音消息清掉后要重新合成，会再消耗一次用量。")
        case .requestImages: String(localized: "发给模型的图片要重新处理，正在回复的这一轮可能发图失败。")
        }
    }

    /// The alert's message, three paragraphs: how much goes and that clearing carries a risk; what
    /// it costs for each ticked cache; what stays.
    private var warning: String {
        var risk = [
            String(localized: "将清理约 \(StorageFootprint.text(selectedBytes))。"),
            String(localized: "清理缓存有一定风险：正在用到这些文件的功能可能暂时出现异常。"),
        ]
        if !app.runningWork.isEmpty { risk.append(String(localized: "现在有任务正在进行，建议等它结束再清理。")) }
        return [
            risk.joined(separator: "\n"),
            chosen.map(cost).joined(separator: "\n"),
            String(localized: "会话记录、附件和已经发出去的消息不会被删除。"),
        ].joined(separator: "\n\n")
    }

    private var bottomBar: some View {
        HStack(spacing: 14) {
            Button("全选") { selection = Set(items.map(\.id)) }
            Button("取消选择") { selection = [] }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 1) {
                Text("预计腾出")
                    .font(.caption2)
                    .foregroundStyle(Palette.secondary)
                Text(StorageFootprint.text(selectedBytes))
                    .font(.callout.weight(.semibold))
                    .monospacedDigit()
            }
            Button("清理") { confirming = true }
                .buttonStyle(.capsule(.primary, height: 38, fill: false))
                .disabled(selection.isEmpty || clearing)
                .opacity(selection.isEmpty || clearing ? 0.4 : 1)
        }
        .font(.subheadline)
        .disabled(clearing)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Palette.background)
    }

    private func measure() async {
        var next: [String: Int64] = [:]
        for item in items { next[item.id] = await StorageFootprint.size(of: item.url) }
        sizes = next
        if selection.isEmpty {
            selection = Set(items.filter { (next[$0.id] ?? 0) > 0 }.map(\.id))
        }
    }

    private func clear() async {
        clearing = true
        let picked = chosen
        var freed: Int64 = 0
        for item in picked {
            let before = await StorageFootprint.size(of: item.url)
            await StorageFootprint.empty(item.url)
            freed += max(0, before - (await StorageFootprint.size(of: item.url)))
        }
        await usage.measure()
        clearing = false
        Haptics.success()
        app.showToast(String(localized: "已腾出 \(StorageFootprint.text(freed))"))
        done()
    }
}
