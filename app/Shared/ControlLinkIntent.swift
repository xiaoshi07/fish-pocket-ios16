import AppIntents
import Foundation

/// What a control in Control Center, on the Lock Screen or on the Action button opens (iOS 18):
/// a Mini App, a Bot, or the page listing them when the one it was set to is gone or not picked.
/// A control's button takes one kind of action whatever its state, so it carries the link rather
/// than a Mini App or a Bot. Compiled into the app and the widget extension; it runs in the app.
/// Not offered in Shortcuts, which has 打开 Mini App and 打开 Bot.
struct ControlLinkIntent: AppIntent {
    static var title: LocalizedStringResource = "打开"
    static var openAppWhenRun = true
    static var isDiscoverable = false

    /// A `fishpocket://` link (`DshLink.url`).
    @Parameter(title: "链接")
    var link: String

    init() {}

    init(_ link: DshLink) {
        self.link = link.url.absoluteString
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        if let target = URL(string: link).flatMap(DshLink.init(url:)) {
            DshIntentBridge.open?(target)
        }
        return .result()
    }
}
