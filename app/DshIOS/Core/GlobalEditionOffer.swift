import Foundation
import StoreKit
import Combine

/// Fish Pocket Global, the edition for outside mainland China, where the features for there come.
/// The mainland edition always has a row for it under 探索 → 其他 (`listed`). While `announces` is on, a page says so once when the app opens
/// (`GlobalEditionSheet`), to those using an App Store outside mainland China (`applies`): the place
/// is the App Store's (`Storefront`), the one the user downloads from, not the device's region;
/// unknown, the page is not shown.
@MainActor
final class GlobalEditionOffer: ObservableObject  {
    static let shared = GlobalEditionOffer()

    /// The page when the app opens is off for now; `-dshOpen globaledition` still shows it. Turned on,
    /// it comes once to those who have not seen it.
    static let announces = false

    private static let storefrontKey = "edition.storefront"
    private static let announcedKey = "edition.globalAnnounced"

    /// The App Store's country (ISO 3166-1 alpha-3), as last read.
    @Published private(set) var storefront: String?

    private init() {
        storefront = UserDefaults.standard.string(forKey: Self.storefrontKey)
    }

    /// The row under 探索 → 其他: the mainland edition, wherever its App Store is.
    static var listed: Bool { Edition.isMainland && AppStoreApp.globalPage != nil }

    /// The mainland edition, with an App Store outside mainland China.
    var applies: Bool {
        guard Edition.isMainland, AppStoreApp.globalPage != nil, let storefront else { return false }
        return storefront != "CHN"
    }

    /// Reads the App Store's country. Debug builds take `-dshStorefront USA` instead.
    func refresh() async {
        #if DEBUG
        if let code = UserDefaults.standard.string(forKey: "dshStorefront") {
            remember(code)
            return
        }
        #endif
        guard let code = await Storefront.current?.countryCode else { return }
        remember(code)
    }

    /// Whether to say it now: the first time it applies, and never again.
    func takeAnnouncement() -> Bool {
        guard Self.announces, applies, !UserDefaults.standard.bool(forKey: Self.announcedKey) else { return false }
        UserDefaults.standard.set(true, forKey: Self.announcedKey)
        return true
    }

    private func remember(_ code: String) {
        guard code != storefront else { return }
        storefront = code
        UserDefaults.standard.set(code, forKey: Self.storefrontKey)
    }
}
