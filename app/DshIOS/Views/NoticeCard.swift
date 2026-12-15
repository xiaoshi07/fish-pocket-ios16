import SwiftUI
import UIKit

/// A card from the bottom over whatever is on screen: a title, a few points and two capsule
/// buttons, in the look of `OwnServiceNotice`. What the mainland edition asks before going on:
/// switching to a model line that is not Fish Pocket and signing in to DeepSeek (`LineNotice`),
/// signing in to Fish Pocket first (`FishPocketGate`).
@MainActor
enum NoticeCard {
    struct Point {
        let symbol: String
        let text: String
    }

    /// The one on screen, which a second ask waits for instead of showing another.
    private static var showing: Task<Bool, Never>?

    /// True when the user takes the second button; false when they cancel or swipe it away. Returns
    /// once the card has gone, so what comes next can be presented from the same place.
    static func ask(title: String, points: [Point], cancel: String = String(localized: "取消"), confirm: String) async -> Bool {
        if let showing { _ = await showing.value }
        let task = Task { await present(title: title, points: points, cancel: cancel, confirm: confirm) }
        showing = task
        let answer = await task.value
        showing = nil
        return answer
    }

    private static func present(title: String, points: [Point], cancel: String, confirm: String) async -> Bool {
        guard let top = Wellbeing.topController() else { return false }
        return await withCheckedContinuation { continuation in
            let answer = OwnServiceNotice.Answer(continuation)
            let fit = OwnServiceNotice.Fit()
            let box = ControllerBox()
            let sheet = NoticeCardSheet(title: title, points: points, cancel: cancel, confirm: confirm, fit: fit) { value in
                guard !box.decided else { return }
                box.decided = true
                // The answer once the card is down: a sheet presented in its place is not refused.
                guard let controller = box.controller, controller.presentingViewController != nil else { return answer.give(value) }
                controller.dismiss(animated: true) { answer.give(value) }
            } swiped: {
                guard !box.decided else { return }
                box.decided = true
                answer.give(false)
            }
            let controller = UIHostingController(rootView: sheet)
            box.controller = controller
            controller.view.backgroundColor = UIColor(Palette.background)
            controller.modalPresentationStyle = .formSheet
            if let presentation = controller.sheetPresentationController {
                presentation.detents = [.custom(identifier: .init("fit")) { context in min(fit.height, context.maximumDetentValue) }]
                presentation.preferredCornerRadius = 36
                presentation.prefersGrabberVisible = false
            }
            fit.changed = { [weak controller] in
                controller?.sheetPresentationController?.animateChanges {
                    controller?.sheetPresentationController?.invalidateDetents()
                }
            }
            top.present(controller, animated: true)
        }
    }

    private final class ControllerBox {
        weak var controller: UIViewController?
        /// A button answered (or the card was swiped away): later calls change nothing.
        var decided = false
    }
}

private struct NoticeCardSheet: View {
    let title: String
    let points: [NoticeCard.Point]
    let cancel: String
    let confirm: String
    let fit: OwnServiceNotice.Fit
    let finish: (Bool) -> Void
    let swiped: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text(verbatim: title)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Palette.ink)
                    .accessibilityAddTraits(.isHeader)
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(points.indices, id: \.self) { index in point(points[index]) }
                }
                HStack(spacing: 10) {
                    Button {
                        Haptics.tap()
                        finish(false)
                    } label: { Text(verbatim: cancel) }
                    .buttonStyle(.capsule(.secondary))
                    Button {
                        Haptics.success()
                        finish(true)
                    } label: { Text(verbatim: confirm) }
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
        // Swiped away: as 取消 (a no-op once a button has answered).
        .onDisappear(perform: swiped)
    }

    private func point(_ point: NoticeCard.Point) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: point.symbol)
                .font(.title3)
                .foregroundStyle(Palette.ink)
                .frame(width: 28)
            Text(verbatim: point.text)
                .font(.subheadline)
                .foregroundStyle(Palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
