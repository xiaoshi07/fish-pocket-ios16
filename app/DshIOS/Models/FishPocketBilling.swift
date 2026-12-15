import Foundation

// What the Fish Pocket service reports about an account's credits: usage by day, the credits
// that came in, the subscription. Plain values read from its JSON, with no app around them, so
// `app/UnitTests/FishPocketBillingTests.swift` checks them on the Mac.

/// One month in Beijing time, which is what the Fish Pocket service counts days in.
struct FishPocketMonth: Hashable, Comparable {
    let year: Int
    let month: Int

    /// The calendar the service counts days in.
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? TimeZone(secondsFromGMT: 8 * 3600)!
        return calendar
    }()

    static var current: FishPocketMonth {
        let parts = calendar.dateComponents([.year, .month], from: Date())
        return FishPocketMonth(year: parts.year ?? 2026, month: parts.month ?? 1)
    }

    /// "2026-11"; nil for anything else.
    init?(_ text: String?) {
        guard let parts = text?.split(separator: "-"), parts.count == 2,
              let year = Int(parts[0]), let month = Int(parts[1]), (1...12).contains(month) else { return nil }
        self.init(year: year, month: month)
    }

    init(year: Int, month: Int) {
        self.year = year
        self.month = month
    }

    var text: String { String(format: "%04d-%02d", year, month) }
    var previous: FishPocketMonth { month == 1 ? .init(year: year - 1, month: 12) : .init(year: year, month: month - 1) }
    var next: FishPocketMonth { month == 12 ? .init(year: year + 1, month: 1) : .init(year: year, month: month + 1) }

    var days: Int {
        let start = Self.calendar.date(from: DateComponents(year: year, month: month, day: 1)) ?? Date()
        return Self.calendar.range(of: .day, in: .month, for: start)?.count ?? 30
    }

    static func < (a: Self, b: Self) -> Bool { (a.year, a.month) < (b.year, b.month) }
}

/// What one day (or a whole month) on Fish Pocket credits cost.
struct FishPocketUsage: Equatable {
    var credits = 0
    /// All input tokens, cache hits included.
    var inputTokens = 0
    /// The part of `inputTokens` the model served from its prompt cache, billed far cheaper.
    /// Nil from a service too old to report it.
    var cacheHitInputTokens: Int?
    var outputTokens = 0
    /// Model calls. A service that reports `breakdown` counts conversations only; an older one
    /// counted image generations too.
    var requests = 0
    /// The credits by what they went on; nil from a service too old to split them.
    var breakdown: Breakdown?

    /// Credits spent on chat, images and speech (recognising what was said, and reading aloud),
    /// with what each bought.
    struct Breakdown: Equatable {
        var chatCredits = 0
        var chatRequests = 0
        var imageCredits = 0
        var pictures = 0
        var recognitionCredits = 0
        /// How long the speech sent for recognition ran, in milliseconds.
        var audioMs = 0
        var synthesisCredits = 0
        /// Characters read aloud.
        var characters = 0

        var speechCredits: Int { recognitionCredits + synthesisCredits }
        /// Spent on anything but chat: worth a line of its own.
        var hasMoreThanChat: Bool { imageCredits > 0 || speechCredits > 0 || pictures > 0 || audioMs > 0 || characters > 0 }

        init() {}

        /// Nil when the reply has no breakdown.
        init?(_ json: JSON) {
            guard case .object = json else { return nil }
            chatCredits = json["chat"]["credits"].int ?? 0
            chatRequests = json["chat"]["requests"].int ?? 0
            imageCredits = json["image"]["credits"].int ?? 0
            pictures = json["image"]["pictures"].int ?? 0
            recognitionCredits = json["recognition"]["credits"].int ?? 0
            audioMs = json["recognition"]["audioMs"].int ?? 0
            synthesisCredits = json["synthesis"]["credits"].int ?? 0
            characters = json["synthesis"]["characters"].int ?? 0
        }
    }

    init() {}

    init(_ json: JSON) {
        credits = json["credits"].int ?? 0
        inputTokens = json["inputTokens"].int ?? 0
        cacheHitInputTokens = json["cacheHitInputTokens"].int
        outputTokens = json["outputTokens"].int ?? 0
        requests = json["requests"].int ?? 0
        breakdown = Breakdown(json["breakdown"])
    }

    /// Whether there is a token line to show: any conversation at all. Without a breakdown the
    /// requests are all there is to go on.
    var hasChat: Bool { breakdown.map { $0.chatRequests > 0 || $0.chatCredits > 0 } ?? (requests > 0) }
}

struct FishPocketUsageDay: Identifiable, Equatable {
    /// Day of the month, 1-based.
    let day: Int
    let usage: FishPocketUsage
    var id: Int { day }
}

/// `GET /v1/usage`: one month, the days with spending only.
struct FishPocketUsageMonth: Equatable {
    let month: FishPocketMonth
    /// The month of the account's first ledger entry: the earliest one worth showing.
    let since: FishPocketMonth?
    let total: FishPocketUsage
    let days: [FishPocketUsageDay]

    init(_ json: JSON, asked: FishPocketMonth) {
        month = FishPocketMonth(json["month"].string) ?? asked
        since = FishPocketMonth(json["since"].string)
        total = FishPocketUsage(json["total"])
        days = json["days"].array.compactMap { item in
            // "2026-11-23"
            guard let day = item["date"].string?.split(separator: "-").last.flatMap({ Int($0) }) else { return nil }
            return FishPocketUsageDay(day: day, usage: FishPocketUsage(item))
        }
    }
}

/// One line of `GET /v1/credit-history`: credits added, or taken back by a refund.
struct FishPocketCreditEntry: Identifiable, Equatable {
    enum Kind: String { case purchase, subscription, promotion, admin, refund, invite }

    let id: String
    let kind: Kind
    let credits: Int
    let at: Date

    init?(_ json: JSON) {
        guard let id = json["id"].string, let credits = json["credits"].int, let at = json["at"].double else { return nil }
        self.id = id
        kind = json["kind"].string.flatMap(Kind.init) ?? (credits < 0 ? .refund : .admin)
        self.credits = credits
        self.at = Date(timeIntervalSince1970: at / 1000)
    }
}

/// One subscription on sale, as `GET /v1/products` lists it under `subscriptions`: the App Store
/// product and the credits it grants each month. Every tier renews monthly (Go, Plus); one that
/// renews otherwise is not offered.
struct FishPocketPlanOffer: Equatable {
    let productCode: String
    let appleProductId: String
    let monthlyAllowance: Int

    init?(_ json: JSON) {
        guard let appleProductId = json["appleProductId"].string, !appleProductId.isEmpty,
              json["interval"].string == "month",
              let allowance = json["monthlyAllowance"].int, allowance > 0 else { return nil }
        productCode = json["productCode"].string ?? appleProductId
        self.appleProductId = appleProductId
        monthlyAllowance = allowance
    }

    /// The tier's name when the App Store gives none: "go_monthly" is "Go", "plus_monthly" "Plus".
    static func tierName(_ productCode: String) -> String {
        let tier = productCode.split(separator: "_").first.map(String.init) ?? productCode
        return tier.prefix(1).uppercased() + tier.dropFirst()
    }

    /// The offers in a `/v1/products` reply; none from a service that sells no subscription.
    static func all(in reply: JSON) -> [FishPocketPlanOffer] {
        reply["subscriptions"].array.compactMap(FishPocketPlanOffer.init)
    }
}

/// A chat model the account pays for with credits, as `GET /v1/products` lists it under `rates`:
/// its name, what one credit buys of it and what a million tokens of it cost. The service lists the models this app's edition is
/// offered (by the bundle every call names), so a model it adds shows here without an update.
struct FishPocketChatRate: Equatable {
    let model: String
    /// The name to show; the model id from a service too old to say.
    let name: String
    let inputTokensPerCredit: Int
    let outputTokensPerCredit: Int
    /// What a million tokens cost in credits, the way model prices are quoted; nil from a service
    /// too old to say.
    let perMillion: CreditsPerMillion?
    /// The price as a whole percentage of the model maker's own list price; nil when the service
    /// knows no list price, ours is not below it, or the service is too old to say.
    let percentOfOfficial: Int?

    /// Credits for a million tokens of uncached input and of output, at the full price (the
    /// service rounds them up).
    struct CreditsPerMillion: Equatable {
        let input: Double
        let output: Double

        init?(_ json: JSON) {
            guard let input = json["input"].double, input > 0,
                  let output = json["output"].double, output > 0 else { return nil }
            self.input = input
            self.output = output
        }

        /// A figure as shown: whole credits from 100 up (never under what is billed), else up
        /// to two decimals.
        static func text(_ credits: Double) -> String {
            credits >= 100
                ? credits.rounded(.up).formatted(.number.precision(.fractionLength(0)))
                : credits.formatted(.number.precision(.fractionLength(0...2)))
        }
    }

    init?(_ json: JSON) {
        guard let model = json["model"].string, !model.isEmpty,
              let input = json["inputTokensPerCredit"].int, input > 0,
              let output = json["outputTokensPerCredit"].int, output > 0 else { return nil }
        self.model = model
        name = json["name"].string.flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 } ?? model
        inputTokensPerCredit = input
        outputTokensPerCredit = output
        perMillion = CreditsPerMillion(json["creditsPerMillion"])
        percentOfOfficial = json["percentOfOfficial"].int.flatMap { (1..<100).contains($0) ? $0 : nil }
    }

    /// The models in a `/v1/products` reply, in its order.
    static func all(in reply: JSON) -> [FishPocketChatRate] {
        reply["rates"].array.compactMap(FishPocketChatRate.init)
    }
}

/// The account's subscription, as `GET /v1/me` reports it; nil there when it has none.
struct FishPocketSubscription: Equatable {
    enum Status: String {
        /// Paid up for the current period.
        case active
        /// A renewal payment failed; the App Store is retrying it and the credits still work.
        case grace
        case expired
    }

    let productCode: String
    /// When the current period ends: the next renewal, or the end when it will not renew.
    let periodEnd: Date?
    /// Whether it renews at `periodEnd`; nil when the service does not know.
    let autoRenew: Bool?
    let status: Status
    /// The tier the next renewal switches to (a downgrade waiting for the period to end); nil
    /// when it renews as it is, or from a service too old to say.
    let nextProductCode: String?

    init?(_ json: JSON) {
        guard case .object = json, let code = json["productCode"].string else { return nil }
        productCode = code
        periodEnd = Self.date(json["periodEndAt"])
        autoRenew = json["autoRenew"].bool
        nextProductCode = json["nextProductCode"].string.flatMap { $0.isEmpty || $0 == code ? nil : $0 }
        status = json["status"].string.flatMap(Status.init) ?? .active
    }

    /// Milliseconds since 1970, as the service's other times are, or an ISO 8601 string.
    private static func date(_ json: JSON) -> Date? {
        if let ms = json.double { return Date(timeIntervalSince1970: ms / 1000) }
        guard let text = json.string else { return nil }
        let full = ISO8601DateFormatter()
        full.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return full.date(from: text) ?? ISO8601DateFormatter().date(from: text)
    }

    /// Still in force: paid up, or in the grace period of a failed renewal.
    var current: Bool { status != .expired }
}

/// The purchase page's choices, on the App Store's prices for this storefront.
enum FishPocketPricing {
    /// What starts chosen on the purchase page: the cheapest subscription on sale (Go), else the
    /// first pack; nil while nothing is loaded.
    static func initialChoice(plans: [(id: String, price: Decimal)], packs: [String]) -> String? {
        plans.min { $0.price < $1.price }?.id ?? packs.first
    }
}
