import SwiftUI

/// 举报 on a reply, a picture or a voice message (mainland edition): the menu item, the sheet that
/// shows what will be sent and asks what is wrong, then the report's number.
struct ContentReportButton: View {
    @EnvironmentObject private var app: AppModel
    /// Asked for at the tap: a picture is loaded only when it is reported.
    let subject: () async -> ContentReports.Subject?

    var body: some View {
        if ContentReports.shared.available {
            Button {
                Task {
                    // A report goes in with the account: signing in comes first, then the sheet.
                    guard await FishPocketGate.signedIn(app, for: .report) else { return }
                    if let subject = await subject() { ContentReportPresenter.show(subject, app: app) }
                }
            } label: {
                Label("举报", systemImage: "exclamationmark.bubble")
            }
        }
    }
}

/// The sheet comes from UIKit, over whatever is on top: a menu's row can leave the screen (a list
/// recycles it) while its sheet is open, and a sheet of its own would go with it.
@MainActor
enum ContentReportPresenter {
    private static weak var controller: UIViewController?

    static func show(_ subject: ContentReports.Subject, app: AppModel) {
        guard controller == nil else { return }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = scenes.lazy.compactMap(\.keyWindow).first { $0.isKeyWindow }
            ?? scenes.first { $0.activationState == .foregroundActive }?.keyWindow
        guard var top = window?.rootViewController else { return }
        while let presented = top.presentedViewController, !presented.isBeingDismissed { top = presented }
        let host = UIHostingController(rootView: ContentReportSheet(subject: subject, close: hide).dshAppEnvironment(app))
        host.modalPresentationStyle = .pageSheet
        host.sheetPresentationController?.prefersGrabberVisible = true
        controller = host
        top.present(host, animated: true)
    }

    static func hide() {
        guard let controller else { return }
        self.controller = nil
        if controller.presentingViewController != nil, !controller.isBeingDismissed { controller.dismiss(animated: true) }
    }
}

struct ContentReportSheet: View {
    @EnvironmentObject private var app: AppModel
    @ObservedObject var subject: ContentReports.Subject
    let close: () -> Void

    @State private var category: ContentReports.Category?
    @State private var description = ""
    @State private var sending = false
    @State private var failure: String?
    @State private var receipt: ContentReports.Receipt?
    @FocusState private var focused: Bool

    private var text: String { subject.text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var ready: Bool { category != nil && !sending }

    var body: some View {
        NavigationStack {
            Group {
                if let receipt { sent(receipt) } else { form }
            }
            .navigationTitle(receipt == nil ? "举报" : "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { close() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel("关闭")
                        .disabled(sending)
                }
            }
            .steadyBar()
        }
        .inkTint()
        .interactiveDismissDisabled(sending || receipt == nil && (category != nil || !description.isEmpty))
    }

    // MARK: Form

    private var form: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    if let image = subject.image {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: 180, maxHeight: 180, alignment: .leading)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    if !text.isEmpty {
                        Text(verbatim: String(text.prefix(600)) + (text.count > 600 ? "…" : ""))
                            .font(.footnote)
                            .foregroundStyle(Palette.ink)
                            .lineLimit(8)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.vertical, 4)
            } header: {
                Text(subject.kind.title)
            }
            .groupedRow()

            Section("问题类型") {
                ForEach(ContentReports.Category.allCases) { option in
                    Button {
                        Haptics.select()
                        category = option
                    } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(option.title).foregroundStyle(Palette.ink)
                                Text(option.detail).font(.caption).foregroundStyle(Palette.secondary)
                            }
                            Spacer(minLength: 0)
                            if category == option {
                                Image(systemName: "checkmark").font(.callout.weight(.semibold)).foregroundStyle(Palette.ink)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(category == option ? [.isSelected, .isButton] : .isButton)
                }
            }
            .groupedRow()

            Section {
                TextField("补充说明（可选）", text: $description, axis: .vertical)
                    .lineLimit(3...8)
                    .focused($focused)
            } footer: {
                Text(uploads)
            }
            .groupedRow()

            Section {
                if let failure {
                    Text(failure).font(.footnote).foregroundStyle(Palette.removed)
                }
                Button {
                    Task { await send() }
                } label: {
                    HStack(spacing: 8) {
                        if sending { ProgressView().controlSize(.small).tint(Palette.onInk) }
                        Text(sending ? "正在提交…" : "提交举报")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.capsule(height: 48))
                .disabled(!ready)
                .opacity(ready || sending ? 1 : 0.4)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }
        }
        .groupedList()
        .scrollDismissesKeyboard(.interactively)
    }

    /// What leaves the device, said before it does.
    private var uploads: String {
        var parts: [String] = []
        if !text.isEmpty {
            parts.append(text.count > ContentReports.maxText
                ? String(localized: "上面这段内容（前 \(ContentReports.maxText) 字）")
                : String(localized: "上面这段内容"))
        }
        if subject.image != nil { parts.append(String(localized: "缩小后的图片")) }
        parts.append(String(localized: "问题类型、补充说明"))
        parts.append(String(localized: "App 版本"))
        if app.fishPocket.signedIn { parts.append(String(localized: "你登录的 Fish Pocket 账号")) }
        let list = parts.formatted(.list(type: .and))
        return String(localized: "举报会发给 Fish Pocket，由人工处理。会发送：\(list)。")
    }

    private func send() async {
        guard let category else { return }
        focused = false
        sending = true
        failure = nil
        defer { sending = false }
        do {
            let sent = try await ContentReports.shared.submit(app, subject, category: category, description: description)
            Haptics.success()
            withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) { receipt = sent }
        } catch {
            failure = (error as? LocalizedError)?.errorDescription ?? String(localized: "提交失败，请稍后再试。")
        }
    }

    // MARK: Receipt

    private func sent(_ receipt: ContentReports.Receipt) -> some View {
        ScrollView {
            VStack(spacing: 0) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 52))
                    .foregroundStyle(Palette.running)
                    .padding(.top, 24)
                Text("举报已提交").font(.title3.weight(.semibold)).foregroundStyle(Palette.ink).padding(.top, 14)
                Text("我们会尽快处理。处理进度可以在「设置 → 关于 → 我的举报」里查看。")
                    .font(.subheadline)
                    .foregroundStyle(Palette.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.top, 6)
                    .padding(.horizontal, 12)
                VStack(spacing: 4) {
                    Text("举报编号").font(.footnote).foregroundStyle(Palette.secondary)
                    Text(receipt.id).font(.title3.monospaced().weight(.medium)).foregroundStyle(Palette.ink).textSelection(.enabled)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .background(Palette.grouped, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .padding(.top, 22)
                Button("完成") { close() }
                    .buttonStyle(.capsule(height: 48))
                    .padding(.top, 24)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
            .readableWidth()
        }
        .background(Palette.background)
    }
}

/// 我的举报: what this device reported and where each stands, AI content first, then plugins. Pushed
/// from 关于; the plugin market shows it in a sheet (`PluginReportsPage`).
struct ReportsList: View {
    private var content: ContentReports { ContentReports.shared }
    private var plugins: PluginReports { PluginReports.shared }

    var body: some View {
        Group {
            if content.receipts.isEmpty && plugins.receipts.isEmpty {
                ContentUnavailableView {
                    Label("还没有举报", systemImage: "flag")
                } description: {
                    Text(content.available
                         ? "长按 AI 的回复、生成的图片或语音消息可以举报；插件可以在插件详情页底部举报。"
                         : "在插件详情页底部可以举报有问题的插件。")
                }
            } else {
                List {
                    if !content.receipts.isEmpty {
                        Section("AI 生成的内容") {
                            ForEach(content.receipts) { receipt in contentRow(receipt) }
                                .onDelete { offsets in content.forget(offsets.map { content.receipts[$0].id }) }
                        }
                        .groupedRow()
                    }
                    if !plugins.receipts.isEmpty {
                        Section("插件") {
                            ForEach(plugins.receipts) { receipt in pluginRow(receipt) }
                                .onDelete { offsets in plugins.forget(offsets.map { plugins.receipts[$0].id }) }
                        }
                        .groupedRow()
                    }
                    Section {} footer: {
                        Text("只保存在这台设备上。左滑可移除记录，不影响处理。")
                    }
                }
                .groupedList()
                .refreshable { await refresh() }
            }
        }
        .navigationTitle("我的举报")
        .navigationBarTitleDisplayMode(.inline)
        .task { await refresh() }
    }

    private func refresh() async {
        await content.refreshReceipts()
        await plugins.refreshReceipts()
    }

    private func tone(_ status: String) -> Color {
        switch status {
        case "removed", "resolved": Palette.running
        case "reviewing": Palette.waiting
        default: Palette.secondary
        }
    }

    private func when(_ ms: Double) -> String {
        Date(timeIntervalSince1970: ms / 1000).formatted(date: .abbreviated, time: .shortened)
    }

    private func contentRow(_ receipt: ContentReports.Receipt) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(receipt.kindTitle).font(.callout.weight(.medium)).foregroundStyle(Palette.ink).lineLimit(1)
                Spacer(minLength: 0)
                PluginTag(text: receipt.statusTitle, tone: tone(receipt.status))
            }
            Text(verbatim: receipt.excerpt).font(.footnote).foregroundStyle(Palette.secondary).lineLimit(2)
            Text("\(receipt.categoryTitle) · \(when(receipt.createdAt))").font(.caption).foregroundStyle(Palette.secondary)
            if let note = receipt.note, !note.isEmpty {
                Text(note).font(.footnote).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
            }
            Text(receipt.id).font(.caption.monospaced()).foregroundStyle(Palette.faint).textSelection(.enabled)
        }
        .padding(.vertical, 4)
    }

    private func pluginRow(_ receipt: PluginReports.Receipt) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(receipt.plugin).font(.callout.weight(.medium)).foregroundStyle(Palette.ink).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                PluginTag(text: receipt.statusTitle, tone: tone(receipt.status))
            }
            Text("\(receipt.categoryTitle) · \(when(receipt.createdAt))").font(.caption).foregroundStyle(Palette.secondary)
            if let note = receipt.note, !note.isEmpty {
                Text(note).font(.footnote).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
            }
            Text(receipt.id).font(.caption.monospaced()).foregroundStyle(Palette.faint).textSelection(.enabled)
        }
        .padding(.vertical, 4)
    }
}
