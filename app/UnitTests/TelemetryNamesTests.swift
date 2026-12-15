import Foundation

// What usage statistics take as a counter's and a page's name (`app/DshIOS/Core/TelemetryNames.swift`),
// and what they send (`app/DshIOS/Core/TelemetryUpload.swift`).
// Run with `scripts/test-swift-units.sh`.

@main
enum TelemetryNamesTests {
    static func main() {
        var failures = 0
        func expect(_ ok: Bool, _ what: String) {
            if ok { print("ok   \(what)") } else { failures += 1; print("FAIL \(what)") }
        }

        expect(TelemetryNames.counter("Send.Bot.Typed") == "send.bot.typed", "counters are lowercased")
        expect(TelemetryNames.counter("miniapp.example.fruit-flip") == "miniapp.example.fruit-flip", "hyphens are kept")
        expect(TelemetryNames.counter("turn.failed.用户") == nil, "anything else is dropped")
        expect(TelemetryNames.counter(String(repeating: "a", count: 49)) == nil, "too long is dropped")

        expect(TelemetryNames.counter("send..typed") == nil, "no empty word")
        expect(TelemetryNames.counter("a.b.c.d.e") == nil, "four words at most")
        expect(TelemetryNames.counter("cmd.device.calendar") == "cmd.device.calendar", "three words are fine")

        expect(TelemetryNames.screen("bots") == "bots", "a page by its name")
        expect(TelemetryNames.screen("Bots") == nil, "pages are named in lowercase")
        expect(TelemetryNames.screen("mini/app") == nil, "one word only")

        // What goes to the statistics.
        let client = TelemetryUpload.Client(bundle: "com.example.app", os: "iOS 18.2", model: "iPhone17,1", locale: "zh-Hans")
        let website = "00000000-0000-4000-8000-000000000001"
        let at = Date(timeIntervalSince1970: 1_765_600_000.789)
        let tag = TelemetryUpload.tag(version: "1.2.5", build: "140")
        expect(tag == "1.2.5 (140)", "the tag is the version and build")

        let view = TelemetryUpload.item(TelemetryUpload.event("view", ["screen": .string("bots")], at: at, tag: tag),
                                        website: website, installId: "install-1", client: client)
        let page = view?["payload"] ?? .null
        expect(view?["type"].string == "event", "a batch item is an event")
        expect(page["url"].string == "/bots" && page["name"].isNull, "a page is a page view at its path")
        expect(page["timestamp"].double == 1_765_600_000, "at its own time, in whole seconds")
        expect(page["id"].string == "install-1" && page["website"].string == website, "the install and the app's website")
        expect(page["ip"].string == TelemetryUpload.ip && page["userAgent"].string == TelemetryUpload.userAgent,
               "the same address and user agent for every install")
        expect(page["hostname"].string == "com.example.app" && page["tag"].string == "1.2.5 (140)", "the bundle and the version")
        expect(page["device"].string == "mobile" && page["os"].string == "iOS" && page["browser"].string == "app", "the kind of device")
        expect(page["language"].string == "zh-Hans", "the app's language")

        let sent = TelemetryUpload.item(TelemetryUpload.event("send.bot.typed", at: at, tag: tag),
                                        website: website, installId: "install-1", client: client)?["payload"] ?? .null
        expect(sent["name"].string == "send.bot.typed" && sent["data"].isNull && sent["url"].isNull, "an event by its name, nothing more")

        let counted = TelemetryUpload.item(TelemetryUpload.event("tool.bash", ["count": .number(7)], at: at, tag: tag),
                                           website: website, installId: "install-1", client: client)?["payload"] ?? .null
        expect(counted["data"]["count"].double == 7, "a counter carries its count")

        let config = TelemetryUpload.item(TelemetryUpload.event("config", ["bots": .number(2)], at: at, tag: tag),
                                          website: website, installId: "install-1", client: client)?["payload"] ?? .null
        expect(config["data"]["os"].string == "iOS 18.2" && config["data"]["device_model"].string == "iPhone17,1"
               && config["data"]["bots"].double == 2, "the setup carries the system and the model")

        expect(TelemetryUpload.item(TelemetryUpload.event("view", at: at, tag: tag), website: website, installId: "i", client: client) == nil,
               "a page without its name is dropped")
        expect(TelemetryUpload.item(.object(["name": .string("x")]), website: website, installId: "i", client: client) == nil,
               "an event without its time is dropped")
        expect(TelemetryUpload.device("iPad14,3") == "tablet" && TelemetryUpload.device("Mac14,2") == "desktop", "iPads and Macs")

        expect(TelemetryUpload.counted("tool.browser") && TelemetryUpload.counted("cmd.node") && TelemetryUpload.counted("turn.completed"),
               "what the agent does is counted")
        expect(!TelemetryUpload.counted("send.bot.typed") && !TelemetryUpload.counted("call.bot"), "what the user does goes one by one")

        if failures > 0 { print("\(failures) failed"); exit(1) }
        print("all passed")
    }
}
