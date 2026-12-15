import Foundation

// What the app reads from the Fish Pocket service (`app/DshIOS/Models/FishPocketBilling.swift`):
// the usage breakdown, the subscriptions on sale and the account's own, the chat models' rates,
// and what an older service without them comes to. Run with `scripts/test-swift-units.sh`.

private func json(_ text: String) -> JSON {
    try! JSONDecoder().decode(JSON.self, from: Data(text.utf8))
}

@main
enum FishPocketBillingTests {
    static func main() {
        var failures = 0
        func expect<T: Equatable>(_ value: T, _ wanted: T, _ what: String) {
            if value == wanted { print("ok   \(what)") } else { failures += 1; print("FAIL \(what): \(value) ≠ \(wanted)") }
        }

        // A day split by kind.
        let day = FishPocketUsage(json("""
        {"date":"2026-11-28","credits":5457,"inputTokens":120000,"cacheHitInputTokens":100000,"outputTokens":3000,"requests":12,
         "breakdown":{"chat":{"credits":2449,"requests":12},"image":{"credits":2274,"pictures":13},
                      "recognition":{"credits":200,"sessions":4,"audioMs":600000},"synthesis":{"credits":534,"sessions":3,"characters":1459}}}
        """))
        let breakdown = day.breakdown
        expect(breakdown != nil, true, "breakdown read")
        expect(breakdown?.chatCredits, 2449, "chat credits")
        expect(breakdown?.chatRequests, 12, "chat requests")
        expect(breakdown?.imageCredits, 2274, "image credits")
        expect(breakdown?.pictures, 13, "pictures")
        expect(breakdown?.speechCredits, 734, "speech is recognition and synthesis")
        expect(breakdown?.audioMs, 600000, "audio")
        expect(breakdown?.characters, 1459, "characters")
        expect(breakdown?.hasMoreThanChat, true, "more than chat")
        expect(day.hasChat, true, "has chat")

        // Speech only: no token line.
        let voice = FishPocketUsage(json("""
        {"credits":40,"inputTokens":0,"outputTokens":0,"requests":0,
         "breakdown":{"chat":{"credits":0,"requests":0},"image":{"credits":0,"pictures":0},
                      "recognition":{"credits":40,"sessions":2,"audioMs":118000},"synthesis":{"credits":0,"sessions":0,"characters":0}}}
        """))
        expect(voice.hasChat, false, "speech-only day has no chat")
        expect(voice.breakdown?.hasMoreThanChat, true, "speech-only day is more than chat")

        // Chat only: the breakdown adds nothing to the token line.
        let chat = FishPocketUsage(json("""
        {"credits":10,"requests":3,"breakdown":{"chat":{"credits":10,"requests":3}}}
        """))
        expect(chat.breakdown?.hasMoreThanChat, false, "chat-only day")
        expect(chat.hasChat, true, "chat-only day has chat")

        // An older service: no breakdown, the requests decide.
        let old = FishPocketUsage(json(#"{"credits":10,"inputTokens":100,"outputTokens":5,"requests":2}"#))
        expect(old.breakdown == nil, true, "no breakdown from an older service")
        expect(old.hasChat, true, "older service with requests")
        expect(FishPocketUsage(json(#"{"credits":10,"requests":0}"#)).hasChat, false, "older service without requests")

        // The month's total carries a breakdown too.
        let month = FishPocketUsageMonth(json("""
        {"month":"2026-11","since":"2026-10","total":{"credits":50,"requests":1,"breakdown":{"image":{"credits":50,"pictures":1}}},
         "days":[{"date":"2026-11-03","credits":50,"requests":1,"breakdown":{"image":{"credits":50,"pictures":1}}}]}
        """), asked: FishPocketMonth(year: 2026, month: 11))
        expect(month.total.breakdown?.pictures, 1, "total breakdown")
        expect(month.days.first?.day, 3, "day of month")
        expect(month.days.first?.usage.breakdown?.imageCredits, 50, "day breakdown")

        // Subscriptions on sale.
        let products = json("""
        {"products":[{"appleProductId":"pack","credits":9900}],
         "subscriptions":[{"productCode":"go_monthly","appleProductId":"app.sub.go","interval":"month","monthlyAllowance":50000,"unitAmount":4800,"currency":"cny"},
                          {"productCode":"plus_monthly","appleProductId":"app.sub.plus","interval":"month","monthlyAllowance":110000,"unitAmount":9800,"currency":"cny"},
                          {"productCode":"old_yearly","appleProductId":"app.sub.yearly","interval":"year","monthlyAllowance":20000,"unitAmount":16800,"currency":"cny"},
                          {"productCode":"broken","appleProductId":"app.sub.weekly","interval":"week","monthlyAllowance":1}]}
        """)
        let offers = FishPocketPlanOffer.all(in: products)
        expect(offers.map(\.productCode), ["go_monthly", "plus_monthly"], "monthly plans only")
        expect(offers.first?.monthlyAllowance, 50000, "monthly allowance")
        expect(offers.last?.appleProductId, "app.sub.plus", "product id")
        expect(FishPocketPlanOffer.tierName("go_monthly"), "Go", "tier name")
        expect(FishPocketPlanOffer.tierName("plus_monthly"), "Plus", "tier name")
        expect(FishPocketPlanOffer.tierName("plus"), "Plus", "tier name without a period")
        expect(FishPocketPlanOffer.all(in: json(#"{"products":[]}"#)).isEmpty, true, "no subscriptions from an older service")

        // The chat models, with what one credit buys of each.
        let rates = FishPocketChatRate.all(in: json("""
        {"rates":[{"model":"model-a","name":"Model A","inputTokensPerCredit":1250,"outputTokensPerCredit":312,
                   "creditsPerMillion":{"input":976,"output":3904},"percentOfOfficial":49},
                  {"model":"model-b","name":" ","inputTokensPerCredit":500,"outputTokensPerCredit":100},
                  {"model":"model-c","inputTokensPerCredit":0,"outputTokensPerCredit":100},
                  {"name":"No id","inputTokensPerCredit":10,"outputTokensPerCredit":10}]}
        """))
        expect(rates.map(\.model), ["model-a", "model-b"], "usable rates, in order")
        expect(rates.first?.name, "Model A", "model name")
        expect(rates.first?.inputTokensPerCredit, 1250, "input tokens per credit")
        expect(rates.first?.outputTokensPerCredit, 312, "output tokens per credit")
        expect(rates.last?.name, "model-b", "the id stands in for a missing name")
        expect(rates.first?.perMillion?.input, 976, "credits per million input tokens")
        expect(rates.first?.perMillion?.output, 3904, "credits per million output tokens")
        expect(rates.last?.perMillion == nil, true, "no per-million figures from an older service")
        expect(rates.first?.percentOfOfficial, 49, "share of the official price")
        expect(rates.last?.percentOfOfficial == nil, true, "no share without a list price")
        expect(FishPocketChatRate.CreditsPerMillion.text(19.52), "19.52", "small figures keep two decimals")
        expect(FishPocketChatRate.CreditsPerMillion.text(976.01), "977", "large figures round up to whole credits")
        expect(FishPocketChatRate.all(in: json(#"{"products":[]}"#)).isEmpty, true, "no rates")

        // The account's subscription.
        let active = FishPocketSubscription(json("""
        {"productCode":"go_monthly","periodEndAt":1798732800000,"autoRenew":false,"status":"active"}
        """))
        expect(active?.productCode, "go_monthly", "subscription code")
        expect(active?.periodEnd, Date(timeIntervalSince1970: 1798732800), "period end in milliseconds")
        expect(active?.autoRenew, false, "auto-renew off")
        expect(active?.current, true, "active is current")
        let grace = FishPocketSubscription(json(#"{"productCode":"plus_monthly","periodEndAt":"2026-12-28T00:00:00Z","status":"grace"}"#))
        expect(grace?.periodEnd, ISO8601DateFormatter().date(from: "2026-12-28T00:00:00Z"), "period end as ISO 8601")
        expect(grace?.current, true, "grace is current")
        expect(grace?.autoRenew == nil, true, "auto-renew unknown")
        expect(FishPocketSubscription(json(#"{"productCode":"go_monthly","status":"expired"}"#))?.current, false, "expired")
        expect(FishPocketSubscription(.null) == nil, true, "no subscription")

        // A downgrade waiting for the renewal.
        let downgrading = FishPocketSubscription(json(#"{"productCode":"plus_monthly","status":"active","autoRenew":true,"nextProductCode":"go_monthly"}"#))
        expect(downgrading?.nextProductCode, "go_monthly", "next tier")
        expect(active?.nextProductCode == nil, true, "no next tier from an older service")
        expect(FishPocketSubscription(json(#"{"productCode":"go_monthly","nextProductCode":"go_monthly"}"#))?.nextProductCode == nil, true, "next tier same as now")
        expect(FishPocketSubscription(json(#"{"productCode":"go_monthly","nextProductCode":""}"#))?.nextProductCode == nil, true, "empty next tier")

        // What starts chosen: the cheapest subscription, else the first pack.
        let tiers: [(id: String, price: Decimal)] = [("plus", 98), ("go", 48)]
        expect(FishPocketPricing.initialChoice(plans: tiers, packs: ["p1", "p2"]), "go", "Go starts chosen")
        expect(FishPocketPricing.initialChoice(plans: [], packs: ["p1", "p2"]), "p1", "first pack without subscriptions")
        expect(FishPocketPricing.initialChoice(plans: [], packs: []), nil, "nothing loaded")

        if failures > 0 { print("\(failures) failed"); exit(1) }
        print("all passed")
    }
}
