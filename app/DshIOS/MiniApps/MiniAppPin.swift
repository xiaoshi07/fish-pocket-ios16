import Foundation
import Combine

/// The Mini App the person pinned to the tab bar: a tab of its own after 探索 (`MainView`), the app
/// running in it as it does full screen (`MiniAppScreen` without a close button). One at most: an
/// iPhone's bar holds five before the system folds the rest into 更多, and the four of the app's
/// own are there already. Pinning another takes its place.
///
/// Pinned and unpinned from the app's ··· menu, full screen, in the tab, and on the Mini Apps page.
/// Deleting the app unpins it.
@MainActor
final class MiniAppPin: ObservableObject  {
    static let shared = MiniAppPin()
    private static let key = "dsh.miniApp.pinned"

    /// The pinned app as its folder says now (its name and icon may have changed); nil when none,
    /// or when its folder is gone.
    @Published private(set) var app: MiniApp?
    /// Moves on when something opens the pinned app while it has a tab: that tab comes to the front
    /// instead of a second copy full screen (`MiniAppPresenter.open`).
    @Published private(set) var focus = 0
    private var id: String? {
        didSet { UserDefaults.standard.set(id, forKey: Self.key) }
    }

    private init() {
        id = UserDefaults.standard.string(forKey: Self.key)
        reload()
    }

    func isPinned(_ appId: String) -> Bool { id == appId }

    func pin(_ appId: String) {
        id = appId
        reload()
    }

    /// Pinned by the person. An icon the agent drew that waits for the content review (the mainland
    /// edition) asks for the account then; pinned either way, with the default mark until it passes.
    func pin(_ app: MiniApp, asking model: AppModel?) {
        pin(app.id)
        guard app.iconReview == .waiting, let model else { return }
        Task { _ = await FishPocketGate.signedIn(model, for: .miniAppIcon) }
    }

    func unpin() {
        id = nil
        app = nil
    }

    /// The app was deleted.
    func forget(_ appId: String) {
        if id == appId { unpin() }
    }

    /// Read its folder again: the agent may have renamed it.
    func reload() {
        guard let id else { app = nil; return }
        let found = MiniAppStore.shared.app(id)
        if found != app { app = found }
    }

    /// Opening `appId` from elsewhere: true when its tab is brought forward instead.
    func bringForward(_ appId: String) -> Bool {
        guard id == appId, app != nil else { return false }
        focus += 1
        return true
    }
}
