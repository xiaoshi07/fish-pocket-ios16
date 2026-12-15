import Foundation

// The chat's picture of the browser, closed by the user (`app/DshIOS/Browser/BrowserPreviewSetting.swift`).
// Run with `scripts/test-swift-units.sh`.

@main
enum BrowserPreviewSettingTests {
    static func main() {
        var failures = 0
        func expect(_ value: Bool, _ wanted: Bool, _ what: String) {
            if value == wanted { print("ok   \(what)") } else { failures += 1; print("FAIL \(what): \(value) ≠ \(wanted)") }
        }

        let suite = "browser-preview-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let setting = BrowserPreviewSetting(defaults: defaults)

        expect(setting.isShown("s1"), true, "shown until the user closes it")
        expect(setting.isShown("bot:b1"), true, "a Bot's too")

        setting.setShown(false, for: "s1")
        expect(setting.isShown("s1"), false, "closed")
        expect(setting.isShown("s2"), true, "only for that conversation")
        expect(setting.isShown("bot:b1"), true, "not for a Bot")
        // As after a relaunch: what was kept is read again.
        expect(BrowserPreviewSetting(defaults: defaults).isShown("s1"), false, "still closed after a relaunch")

        setting.setShown(false, for: "bot:b1")
        expect(setting.isShown("bot:b1"), false, "a Bot's closed")
        setting.forget("bot:b1")
        expect(setting.isShown("bot:b1"), true, "a deleted Bot's setting goes with it")

        setting.setShown(true, for: "s1")
        expect(setting.isShown("s1"), true, "the menu's switch brings it back")

        expect(setting.firstTurnedOff(), true, "the hint, the first time")
        expect(setting.firstTurnedOff(), false, "and only once")
        expect(BrowserPreviewSetting(defaults: defaults).firstTurnedOff(), false, "not again after a relaunch")

        if failures > 0 { print("\(failures) failed"); exit(1) }
        print("all passed")
    }
}
