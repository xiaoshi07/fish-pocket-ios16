import SwiftUI
import UIKit

/// The mainland edition, each time the user sets up a model, image or speech service of their own
/// (their own key or address): what using one means. Those requests go from this device straight
/// to the provider the user picked, never through Fish Pocket, so the provider answers
/// for what its model makes. 「取消」 leaves the setup without saving anything. Each of those setup
/// pages also says it in a line at its foot (`OwnServiceFooter`).
///
/// Where it is asked: the pages that set such a service up, each time one opens (`ownServiceGate`),
/// and the buttons that start one, each tap (`confirm`). Services set up before keep working.
@MainActor
enum OwnServiceNotice {
    /// Shown at all: the mainland edition.
    static var pending: Bool { Edition.isMainland }

    /// The one on screen, which a second ask waits for instead of showing another.
    private static var showing: Task<Bool, Never>?
    /// When it was last read: the page a button opens just after does not ask again.
    private static var acceptedAt: Date?

    /// True once the user has read it, and at once where it is not shown; false when they cancel
    /// it or swipe it away.
    static func confirm() async -> Bool {
        guard pending else { return true }
        if let showing { return await showing.value }
        let task = Task { await present() }
        showing = task
        let accepted = await task.value
        showing = nil
        if accepted { acceptedAt = Date() }
        return accepted
    }

    /// Read a moment ago, by the tap that brought the page asking now.
    static var justAccepted: Bool {
        acceptedAt.map { Date().timeIntervalSince($0) < 3 } ?? false
    }

    private static func present() async -> Bool {
        guard let top = Wellbeing.topController() else { return false }
        return await withCheckedContinuation { continuation in
            let answer = Answer(continuation)
            let fit = Fit()
            let controller = UIHostingController(rootView: OwnServiceNoticeSheet(answer: answer, fit: fit))
            controller.view.backgroundColor = UIColor(Palette.background)
            controller.modalPresentationStyle = .formSheet
            if let sheet = controller.sheetPresentationController {
                sheet.detents = [.custom(identifier: .init("fit")) { context in min(fit.height, context.maximumDetentValue) }]
                sheet.preferredCornerRadius = 36
                sheet.prefersGrabberVisible = false
            }
            fit.changed = { [weak controller] in
                controller?.sheetPresentationController?.animateChanges {
                    controller?.sheetPresentationController?.invalidateDetents()
                }
            }
            top.present(controller, animated: true)
        }
    }

    /// The sheet's measured height, for its detent.
    final class Fit {
        var height: CGFloat = 460
        var changed: (() -> Void)?
    }

    /// Resumes the caller once, whichever way the sheet goes.
    final class Answer {
        private var continuation: CheckedContinuation<Bool, Never>?
        init(_ continuation: CheckedContinuation<Bool, Never>) { self.continuation = continuation }
        func give(_ value: Bool) {
            continuation?.resume(returning: value)
            continuation = nil
        }
    }
}

private struct OwnServiceNoticeSheet: View {
    let answer: OwnServiceNotice.Answer
    let fit: OwnServiceNotice.Fit
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("使用你自己的模型服务")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Palette.ink)
                    .accessibilityAddTraits(.isHeader)
                VStack(alignment: .leading, spacing: 16) {
                    point("iphone", "你填写的 API Key 和服务地址只保存在这台设备上。使用时，内容从这台设备直接发给你选择的服务商，不经过 Fish Pocket 的服务器。Fish Pocket 不转发、不存储，也看不到这些内容。")
                    point("checkmark.shield", "回复由该服务商的模型生成，内容安全由该服务商按照它的服务协议和相关法律法规负责。请选择已经依法完成生成式人工智能服务备案的服务。")
                    point("person", "你应当遵守法律法规和服务商的使用协议，并对使用自己的服务产生的内容负责。")
                }
                HStack(spacing: 10) {
                    Button("取消") {
                        Haptics.tap()
                        answer.give(false)
                        dismiss()
                    }
                    .buttonStyle(.capsule(.secondary))
                    Button("我已了解，继续") {
                        Haptics.success()
                        answer.give(true)
                        dismiss()
                    }
                    .buttonStyle(.capsule())
                }
            }
            .padding(EdgeInsets(top: 28, leading: 22, bottom: 22, trailing: 22))
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                guard abs(height - fit.height) > 0.5 else { return }
                fit.height = height
                fit.changed?()
            }
        }
        .dshScrollBounceBehavior(.basedOnSize)
        .background(Palette.background)
        // Swiped away: nothing is set up.
        .onDisappear { answer.give(false) }
    }

    private func point(_ symbol: String, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(Palette.ink)
                .frame(width: 28)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(Palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The line at the foot of each page that sets up a service of the user's own: requests on it go
/// straight to the provider. The mainland edition only.
struct OwnServiceFooter: View {
    var body: some View {
        if Edition.isMainland {
            Section {
            } footer: {
                Text(Self.line)
            }
        }
    }

    static let line: LocalizedStringKey = "使用自己的 Key 时，内容从这台设备直接发给你选择的服务商，不经过 Fish Pocket 的服务器，内容安全由该服务商负责。"
}

extension View {
    /// A page that sets up a service of the user's own: each time it opens, the notice comes first
    /// (`OwnServiceNotice`), and 「取消」 there closes the page, or runs `cancel`, without saving.
    /// `active` false leaves the page alone (one of the account's own ways in, say).
    func ownServiceGate(_ active: Bool = true, cancel: (() -> Void)? = nil) -> some View {
        modifier(OwnServiceGate(active: active, cancel: cancel))
    }
}

private struct OwnServiceGate: ViewModifier {
    let active: Bool
    let cancel: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    /// Asked on this page already: back to it from a page it pushed, it does not ask again.
    @State private var asked = false

    func body(content: Content) -> some View {
        content.task(id: active) {
            guard active, OwnServiceNotice.pending, !asked else { return }
            // Turned on by a choice on the page that has just asked (the user's own key in a picker).
            if OwnServiceNotice.justAccepted { asked = true; return }
            // After the page has finished coming in: a sheet presented mid-push can be refused.
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }
            asked = true
            if await !OwnServiceNotice.confirm() {
                if let cancel { cancel() } else { dismiss() }
            }
        }
    }
}
