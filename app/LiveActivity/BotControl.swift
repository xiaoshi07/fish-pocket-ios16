import AppIntents
import SwiftUI
import WidgetKit

/// A Bot's chat in Control Center, on the Lock Screen or on the Action button (iOS 18). Each control
/// opens the Bot picked for it when it was added. The control shows the Bot's current name; with
/// the Bot gone or hidden, or none picked, it shows Bot and opens the Bot page.
@available(iOS 18.0, *)
struct BotControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(kind: ShareTargets.botControlKind, provider: BotControlProvider()) { bot in
            ControlWidgetButton(action: ControlLinkIntent(bot.map { .bot($0.id) } ?? .bots)) {
                Label {
                    bot.map { Text(verbatim: $0.name) } ?? Text("Bot")
                } icon: {
                    // The Bot tab's icon: a control shows symbols only, not the Bot's avatar.
                    Image("fp.bot")
                }
            }
        }
        .displayName("Bot")
        .description("点一下打开和选好的 Bot 的聊天。")
        .promptsForUserConfiguration()
    }
}

/// Which Bot a control opens.
@available(iOS 18.0, *)
struct BotControlConfiguration: ControlConfigurationIntent {
    static var title: LocalizedStringResource = "打开 Bot"

    @Parameter(title: LocalizedStringResource(stringLiteral: "Bot"))
    var bot: BotEntity?

    init() {}
}

/// The picked Bot as the list the app last wrote has it: nil when it is gone or hidden, or none was picked.
@available(iOS 18.0, *)
struct BotControlProvider: AppIntentControlValueProvider {
    func previewValue(configuration: BotControlConfiguration) -> ShareTargets.Bot? {
        picked(configuration)
    }

    func currentValue(configuration: BotControlConfiguration) async throws -> ShareTargets.Bot? {
        picked(configuration)
    }

    private func picked(_ configuration: BotControlConfiguration) -> ShareTargets.Bot? {
        guard let id = configuration.bot?.id else { return nil }
        return ShareTargets.read().bots.first { $0.id == id }
    }
}
