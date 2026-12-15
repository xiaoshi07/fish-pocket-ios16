import UIKit

/// Who wants the screen kept on. iOS has one switch for it (`isIdleTimerDisabled`); a voice call
/// and a Mini App each hold it, and it goes off only when neither does, whichever ends first.
@MainActor
enum ScreenAwake {
    private static var holders: Set<String> = []

    static func hold(_ holder: String) {
        holders.insert(holder)
        apply()
    }

    static func release(_ holder: String) {
        guard holders.remove(holder) != nil else { return }
        apply()
    }

    private static func apply() {
        UIApplication.shared.isIdleTimerDisabled = !holders.isEmpty
    }
}
