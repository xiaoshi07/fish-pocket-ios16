import AppIntents
import Foundation

/// Opens one Bot's chat.
struct OpenBotIntent: AppIntent {
    static var title: LocalizedStringResource = "打开 Bot"
    static var description = IntentDescription("打开和一个 Bot 的聊天。")
    static var openAppWhenRun = true

    @Parameter(title: LocalizedStringResource(stringLiteral: "Bot"))
    var bot: BotEntity

    static var parameterSummary: some ParameterSummary {
        Summary("打开\(\.$bot)")
    }

    init() {}

    init(bot: BotEntity) {
        self.bot = bot
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        DshIntentBridge.open?(.bot(bot.id))
        return .result()
    }
}

/// Opens the page with the balance: Fish Pocket's credits, or the DeepSeek account's wallets.
struct ShowBalanceIntent: AppIntent {
    static var title: LocalizedStringResource = "查看余额"
    static var description = IntentDescription("打开 Fish Pocket 的余额页面。")
    static var openAppWhenRun = true

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        DshIntentBridge.open?(.balance)
        return .result()
    }
}
