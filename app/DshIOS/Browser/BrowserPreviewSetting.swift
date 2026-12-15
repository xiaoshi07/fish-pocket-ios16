import Foundation

/// Whether the chat shows its small picture of the browser's page (`BrowserThumbnail`), per browser
/// owner (`BrowserOwnership`: a conversation, or a Bot). The picture's ✕ turns it off for good: the
/// agent coming back to the browser, in this turn or a later one, and a link the user opens leave it
/// off. Only the switch in the browser's own menu turns it on again; opening the browser does not.
/// The page itself is still in the workbench. Kept across launches.
struct BrowserPreviewSetting {
    var defaults: UserDefaults = .standard

    func isShown(_ owner: String) -> Bool { !defaults.bool(forKey: Self.key(owner)) }

    func setShown(_ shown: Bool, for owner: String) {
        if shown {
            defaults.removeObject(forKey: Self.key(owner))
        } else {
            defaults.set(true, forKey: Self.key(owner))
        }
    }

    /// The owner is gone (a Bot was deleted).
    func forget(_ owner: String) { defaults.removeObject(forKey: Self.key(owner)) }

    /// True once, the first time the user turns a picture off anywhere: then the app says where the page went.
    func firstTurnedOff() -> Bool {
        guard !defaults.bool(forKey: Self.hintedKey) else { return false }
        defaults.set(true, forKey: Self.hintedKey)
        return true
    }

    private static func key(_ owner: String) -> String { "dsh.browser.previewOff.\(owner)" }
    private static let hintedKey = "dsh.browser.previewOffHinted"
}
