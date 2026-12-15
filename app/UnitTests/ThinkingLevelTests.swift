import Foundation

// The thinking level shown when none is picked (`app/DshIOS/Models/ThinkingLevel.swift`).
// Run with `scripts/test-swift-units.sh`.

@main
enum ThinkingLevelTests {
    static func main() {
        var failures = 0
        func expect(_ ok: Bool, _ what: String) {
            if ok { print("ok   \(what)") } else { failures += 1; print("FAIL \(what)") }
        }

        // A pi-ai route (Fish Pocket): levels, no default. A request without a level is its off level.
        expect(ThinkingLevel.implicit(defaultEffort: nil, ids: ["off", "high"]) == "off", "no default: the off level is in force")
        expect(ThinkingLevel.implicit(defaultEffort: nil, ids: ["none", "low", "high"]) == "none", "an off level named none")
        // A route that reports its default (DeepSeek): that one, thinking or not.
        expect(ThinkingLevel.implicit(defaultEffort: "high", ids: ["off", "low", "high", "max"]) == "high", "the reported default wins")
        expect(ThinkingLevel.implicit(defaultEffort: "off", ids: ["off", "high"]) == "off", "a default of off")
        // Neither a default nor an off level: nothing to show.
        expect(ThinkingLevel.implicit(defaultEffort: nil, ids: ["low", "high"]) == nil, "no default and no off level")
        expect(ThinkingLevel.off(in: ["low", "disabled", "high"]) == "disabled", "the off level found by its id")
        expect(ThinkingLevel.off(in: ["low", "high"]) == nil, "a model that cannot stop thinking")

        print(failures == 0 ? "all passed" : "\(failures) failed")
        exit(failures == 0 ? 0 : 1)
    }
}
