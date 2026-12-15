import SwiftUI
import UIKit

extension View {
    /// `.sheet(item:)` for a card (`PinnedActionsSheet`): as tall as its content on every device.
    /// An item `isCard` turns down (a detail sharing the one sheet with the cards) goes up as an
    /// ordinary sheet.
    ///
    /// iPadOS 17 shows a SwiftUI sheet in a regular-width window as a page sheet, which takes no
    /// notice of its detents: a card of a few lines stood as tall as the screen, empty under its
    /// words, and a page sheet cannot be resized once it is up. There the card goes up through
    /// UIKit as a form sheet, which keeps to the height the card asks for; iPadOS 18 sizes the
    /// SwiftUI sheet to its detent by itself.
    ///
    /// A card that comes while a full-screen page or a sheet covers this page (DeepSeek's web UI,
    /// the browser full screen, the workbench) goes up over that, through UIKit too (`CardLayer`):
    /// a SwiftUI sheet from the page under it takes the cover down to get up (#623), and what the
    /// person was reading or filling in there is gone. The page covering it stays, as it is;
    /// closed with the card still unanswered, the card comes back over this page. A Mini App
    /// full screen, which UIKit presents, stops SwiftUI's updates of the page under it: its
    /// card waits for the Mini App to close.
    func cardSheet<Item: Identifiable, Content: View>(item: Binding<Item?>, isCard: @escaping (Item) -> Bool = { _ in true }, @ViewBuilder content: @escaping (Item) -> Content) -> some View {
        modifier(CardSheetModifier(item: item, isCard: isCard, card: content))
    }
}

/// How tall a card is, and whether what is behind it stays usable: what the form sheet of
/// `cardSheet` takes from the card's own presentation settings.
struct CardSheetSize: Equatable {
    var height: CGFloat = 320
    var behindUsable = true
}

/// Where a card that UIKit presents (`cardSheet` on iPadOS 17) reports its size. One for each
/// presentation: a closure of its own in the environment would change it with every update.
final class CardSheetSizing {
    let report: (CardSheetSize) -> Void
    init(_ report: @escaping (CardSheetSize) -> Void) { self.report = report }
}

extension EnvironmentValues {
    @Entry var cardSheetSizing: CardSheetSizing?
}

@MainActor
private enum CardSheet {
    static var throughUIKit: Bool {
        if #available(iOS 18, *) { return false }
        return UIDevice.current.userInterfaceIdiom == .pad
    }
}

private struct CardSheetModifier<Item: Identifiable, Card: View>: ViewModifier {
    @Binding var item: Item?
    let isCard: (Item) -> Bool
    let card: (Item) -> Card
    /// A card from UIKit is up or still on its way down: an ordinary sheet waits for it, as
    /// UIKit presents only one at a time.
    @State private var cardUp = false
    @Environment(\.dshAppModel) private var app: AppModel?

    func body(content: Content) -> some View {
        if CardSheet.throughUIKit {
            content
                .sheet(item: Binding(
                    get: { cardUp ? nil : item.flatMap { isCard($0) ? nil : $0 } },
                    // Only a detail pulled down clears the slot: one hidden for a card that took its place does not.
                    set: { if $0 == nil, let shown = item, !isCard(shown) { item = nil } }
                ), content: card)
                .background(CardPresenter(
                    item: item.flatMap { isCard($0) ? $0 : nil },
                    card: card,
                    app: app,
                    up: { cardUp = $0 },
                    dismissed: { id in if item?.id == id { item = nil } }
                ))
        } else {
            content.modifier(CardSlot(item: $item, isCard: isCard, card: card))
        }
    }
}

/// SwiftUI's own sheet, with the sheet of one item down before that of the next goes up.
///
/// Handed a new item while the last one's sheet is up, SwiftUI takes that sheet down and puts
/// the next one up itself. On iPadOS 26 a card that came back that way (a question that gave way
/// to an approval, the approval answered) came up without its presentation settings: it dimmed
/// the page and stood at a form sheet's height, empty under its words, until its content next
/// changed. A sheet going up from nothing has them.
private struct CardSlot<Item: Identifiable, Card: View>: ViewModifier {
    @Binding var item: Item?
    let isCard: (Item) -> Bool
    let card: (Item) -> Card
    /// The item the sheet is for: a new one waits for the sheet of the last to be down.
    @State private var slot: Item.ID?
    /// The sheet of `slot` has come up, and is not down yet.
    @State private var up = false
    /// The item whose card goes up through UIKit over what covers this page (`CardLayer`).
    @State private var over: Item.ID?
    @State private var anchor = CardAnchor()
    @Environment(\.dshAppModel) private var app: AppModel?

    func body(content: Content) -> some View {
        content
            .sheet(item: Binding(
                get: { item.flatMap { $0.id == slot ? $0 : nil } },
                // Pulled down by hand: one taken down for the next item does not clear it.
                set: { if $0 == nil, let shown = item, shown.id == slot { item = nil } }
            ), onDismiss: {
                up = false
                place(item)
            }) { shown in
                card(shown).onAppear { up = true }
            }
            .background(CardPresenter(
                item: item.flatMap { $0.id == over ? $0 : nil },
                card: card,
                app: app,
                anchorBox: anchor,
                overSheets: true,
                up: { _ in },
                dismissed: { id in if item?.id == id { item = nil } },
                // Taken down with the page it stood on: over this page now, as a sheet.
                gone: { id in if over == id { over = nil; place(item) } }
            ))
            .dshOnChangeInitial(of: item?.id) { id in
                // Nothing up to take down first (or never got up): straight to the new one.
                if !up || id == nil { place(item) }
            }
    }

    /// A SwiftUI sheet from this page, or over what covers it. Decided as the item comes, before
    /// SwiftUI is handed it: given it, SwiftUI takes the cover down to put the sheet up.
    private func place(_ item: Item?) {
        if let item, isCard(item), anchor.covered {
            slot = nil
            over = item.id
        } else {
            over = nil
            slot = item?.id
        }
    }
}

/// Where `CardSlot` stands among the presentations of the window: the controller `CardPresenter`
/// puts on its page.
@MainActor
final class CardAnchor {
    weak var controller: UIViewController?

    /// Something is presented over this page and staying up: a full-screen page or a sheet.
    var covered: Bool {
        guard let controller, let base = CardLayer.base(of: controller) else { return false }
        return CardLayer.cover(over: base) != nil
    }
}

/// The layers of presentation a card finds itself among.
@MainActor
enum CardLayer {
    /// The top of the presentation layer `anchor` is on: the window's root, or the sheet or
    /// full-screen page it sits in. That page need not hold the one under it: a Mini App opened
    /// from a sheet is presented by the sheet but stands beside it in the window, so a layer
    /// without the anchor is passed over, not the end. Covered by a full-screen page, the anchor
    /// is out of the window (UIKit takes the page under such a page away): its own controllers
    /// lead to the layer.
    static func base(of anchor: UIViewController) -> UIViewController? {
        if let window = anchor.viewIfLoaded?.window, var layer = window.rootViewController {
            var next = layer
            while let presented = next.presentedViewController {
                next = presented
                if anchor.view.isDescendant(of: presented.view) { layer = presented }
            }
            return layer
        }
        var root = anchor
        while let parent = root.parent { root = parent }
        return root === anchor ? nil : root
    }

    /// The page or sheet presented over `base`, not on its way down. A menu, a popover or an
    /// alert is not one: SwiftUI takes it down for the card, as before.
    static func cover(over base: UIViewController) -> UIViewController? {
        guard let presented = base.presentedViewController, !presented.isBeingDismissed, !(presented is UIAlertController) else { return nil }
        switch presented.modalPresentationStyle {
        case .fullScreen, .overFullScreen, .pageSheet, .formSheet: return presented
        default: return nil
        }
    }

    /// The last of what is presented from `cover` on.
    static func top(from cover: UIViewController) -> UIViewController {
        var top = cover
        while let presented = top.presentedViewController, !presented.isBeingDismissed { top = presented }
        return top
    }

    static func isFullScreen(_ controller: UIViewController) -> Bool {
        controller.modalPresentationStyle == .fullScreen || controller.modalPresentationStyle == .overFullScreen
    }
}

/// Presents the card as a form sheet from the layer of the app this view is on, as SwiftUI
/// would present its sheet, and takes it down when the item goes or the view does.
private struct CardPresenter<Item: Identifiable, Card: View>: UIViewControllerRepresentable {
    let item: Item?
    let card: (Item) -> Card
    let app: AppModel?
    /// Told where this page stands (`CardSlot`).
    var anchorBox: CardAnchor? = nil
    /// Goes over a sheet covering this page as well as over a full-screen page. Off, it waits for
    /// the sheet: on iPadOS 17 that is the detail sheet `cardSheet` shares with the cards.
    var overSheets = false
    /// The card is up, or on its way down.
    let up: (Bool) -> Void
    /// Pulled down, or closed with a tap beside it.
    let dismissed: (Item.ID) -> Void
    /// Taken down with the page it stood on, still the item. Without it, the card goes up again.
    var gone: ((Item.ID) -> Void)? = nil

    func makeCoordinator() -> CardPresentation<Item, Card> { CardPresentation() }

    func makeUIViewController(context: Context) -> UIViewController {
        let anchor = UIViewController()
        anchor.view.isUserInteractionEnabled = false
        return anchor
    }

    func updateUIViewController(_ anchor: UIViewController, context: Context) {
        context.coordinator.anchor = anchor
        anchorBox?.controller = anchor
        context.coordinator.update(self, environment: context.environment)
    }

    static func dismantleUIViewController(_ anchor: UIViewController, coordinator: CardPresentation<Item, Card>) {
        coordinator.leave()
    }
}

private let cardDetent = UISheetPresentationController.Detent.Identifier("card")

@MainActor
private final class CardPresentation<Item: Identifiable, Card: View>: NSObject, UIAdaptivePresentationControllerDelegate {
    weak var anchor: UIViewController?
    private var presenter: CardPresenter<Item, Card>?
    private var environment = EnvironmentValues()
    private var host: UIHostingController<CardRoot<Card>>?
    private var shown: Item.ID?
    private var size = CardSheetSize()
    /// Being taken down: the next card goes up once it is.
    private var closing = false
    private var retrying = false
    private var reportedUp = false
    private lazy var sizing = CardSheetSizing { [weak self] in self?.resize($0) }

    func update(_ presenter: CardPresenter<Item, Card>, environment: EnvironmentValues) {
        self.presenter = presenter
        self.environment = environment
        settle()
    }

    /// The view that presented it is gone: so is the card, as a SwiftUI sheet would be.
    func leave() {
        presenter = nil
        if let host, !closing { host.presentingViewController?.dismiss(animated: true) }
        host = nil
        shown = nil
    }

    private func settle() {
        defer { reportUp() }
        // Taken down along with the page under it.
        if let host, !closing, !host.isBeingPresented, host.presentingViewController == nil {
            self.host = nil
            if let shown, let gone = presenter?.gone {
                self.shown = nil
                gone(shown)
                return
            }
            shown = nil
        }
        if let host {
            guard !closing else { return }
            if let item = presenter?.item, item.id == shown {
                host.rootView = root(item)
            } else if host.isBeingPresented {
                retry()
            } else {
                close(host)
            }
        } else if let item = presenter?.item {
            present(item)
        }
    }

    private func present(_ item: Item) {
        // Not on screen yet, or something on its way up or down: the card waits for it.
        guard let layer = target() else { return retry() }
        size = CardSheetSize()
        let host = UIHostingController(rootView: root(item))
        host.modalPresentationStyle = .formSheet
        // From the asset catalogue: `UIColor(Palette.background)` is resolved once on iOS 17 and
        // stays light (or dark) when the appearance changes under the card.
        host.view.backgroundColor = UIColor(named: "Background")
        host.preferredContentSize = CGSize(width: 0, height: size.height)
        host.presentationController?.delegate = self
        if let sheet = host.sheetPresentationController {
            // In a compact width (Split View, Slide Over) the form sheet is a bottom sheet as on iPhone.
            sheet.detents = [.custom(identifier: cardDetent) { [weak self] context in
                min(self?.size.height ?? 0, context.maximumDetentValue)
            }]
            sheet.prefersGrabberVisible = true
            sheet.preferredCornerRadius = 36
            undim(sheet)
        }
        self.host = host
        shown = item.id
        layer.present(host, animated: true)
    }

    private func close(_ host: UIHostingController<CardRoot<Card>>) {
        guard let presenting = host.presentingViewController else {
            self.host = nil
            shown = nil
            return settle()
        }
        closing = true
        presenting.dismiss(animated: true) { [weak self] in
            guard let self, self.host === host else { return }
            self.host = nil
            self.shown = nil
            self.closing = false
            self.settle()
        }
    }

    private func retry() {
        guard !retrying else { return }
        retrying = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            guard let self else { return }
            self.retrying = false
            self.settle()
        }
    }

    /// Where the card goes up from: this page's layer, or the top of what covers it (`cardSheet`).
    private func target() -> UIViewController? {
        guard let anchor, let base = CardLayer.base(of: anchor) else { return nil }
        if base.presentedViewController == nil { return base }
        // A sheet on its way down; or one opened over the page where the card waits for sheets.
        guard let cover = CardLayer.cover(over: base), presenter?.overSheets == true || CardLayer.isFullScreen(cover) else { return nil }
        let top = CardLayer.top(from: cover)
        if top.isBeingPresented || top is UIAlertController { return nil }
        return top
    }

    private func root(_ item: Item) -> CardRoot<Card> {
        CardRoot(card: presenter?.card(item), app: presenter?.app, environment: environment, sizing: sizing) { [weak self] in self?.left() }
    }

    /// The card left the screen. Taken down with the page it stood on (a full-screen page closed
    /// under it), it is told no more than that: found out here, once that page is down.
    private func left(tries: Int = 10) {
        guard host != nil, !closing else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            guard let self, let host = self.host, !self.closing else { return }
            if host.presentingViewController == nil, !host.isBeingPresented {
                self.settle()
            } else if host.viewIfLoaded?.window == nil, tries > 0 {
                self.left(tries: tries - 1)
            }
        }
    }

    private func resize(_ size: CardSheetSize) {
        guard size != self.size, let host else { return }
        self.size = size
        host.preferredContentSize = CGSize(width: 0, height: size.height)
        if let sheet = host.sheetPresentationController {
            sheet.animateChanges {
                undim(sheet)
                sheet.invalidateDetents()
            }
        }
    }

    /// The page behind stays usable, as SwiftUI leaves it behind a card on other systems: the
    /// form sheet in the middle of a regular width as well as the bottom sheet of a compact one.
    private func undim(_ sheet: UISheetPresentationController) {
        sheet.largestUndimmedDetentIdentifier = size.behindUsable ? cardDetent : nil
    }

    private func reportUp() {
        let up = host != nil
        guard up != reportedUp, let report = presenter?.up else { return }
        reportedUp = up
        // Not during the update that called this.
        DispatchQueue.main.async { report(up) }
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        guard let host, presentationController.presentedViewController === host, let shown else { return }
        self.host = nil
        self.shown = nil
        presenter?.dismissed(shown)
        reportUp()
    }
}

/// The card UIKit presents, with what it reads from the page behind: a SwiftUI sheet inherits
/// that page's environment, a view UIKit presents starts from nothing. A card that comes to read
/// another value of its environment adds it here.
private struct CardRoot<Card: View>: View {
    let card: Card?
    let app: AppModel?
    let environment: EnvironmentValues
    let sizing: CardSheetSizing
    let left: () -> Void

    var body: some View {
        card
            .environment(\.cardSheetSizing, sizing)
            .dshAppEnvironment(app)
            .environment(\.sessionModel, environment.sessionModel)
            .environment(\.fileLinkScope, environment.fileLinkScope)
            .environment(\.fileMentions, environment.fileMentions)
            .environment(\.browserLinks, environment.browserLinks)
            .environment(\.browserPreviewRoom, environment.browserPreviewRoom)
            .environment(\.systemLists, environment.systemLists)
            .environment(\.openURL, environment.openURL)
            // The tint is not carried over with the rest: the app's own, as everywhere else.
            .inkTint()
            .onDisappear(perform: left)
    }
}
