import Foundation

/// The mainland edition, before a conversation, a Bot or the default moves to a model line that is
/// not Fish Pocket, and before signing in to DeepSeek: what that means. Those requests go from this
/// device to the service picked, not through Fish Pocket, and nothing on Fish Pocket's
/// side looks at what is said; the user answers for it. Asked every time; 取消 leaves things as
/// they were.
@MainActor
enum LineNotice {
    /// Moving from the line in use (nil: none yet) to `line`, named `name` as the list shows it.
    /// Another model on the same line, or Fish Pocket, goes on without asking.
    static func asks(from current: String?, to line: String) -> Bool {
        Edition.isMainland && line != FishPocketAPI.provider && line != current
    }

    static func confirmSwitch(from current: String?, to line: String, name: String) async -> Bool {
        guard asks(from: current, to: line) else { return true }
        return await NoticeCard.ask(
            title: String(localized: "切换到「\(name)」"),
            points: [
                .init(symbol: "iphone", text: String(localized: "这条线路的对话从这台设备直接发给你选择的服务商，不经过 Fish Pocket 的服务器。")),
                responsibility,
                discernment,
            ],
            confirm: String(localized: "我已了解，继续"))
    }

    /// Before signing in to a DeepSeek account (the sign-in sheet's way in, from wherever it opened).
    static func confirmDeepSeekSignIn() async -> Bool {
        guard Edition.isMainland else { return true }
        return await NoticeCard.ask(
            title: String(localized: "使用你自己的模型服务"),
            points: [
                .init(symbol: "iphone", text: String(localized: "登录 DeepSeek 账号后，对话从这台设备直接发给 DeepSeek，不经过 Fish Pocket 的服务器。")),
                responsibility,
                discernment,
            ],
            confirm: String(localized: "我已了解，继续"))
    }

    private static var responsibility: NoticeCard.Point {
        .init(symbol: "checkmark.shield", text: String(localized: "Fish Pocket 不对这些内容做安全审核，内容安全需要你自己负责。"))
    }

    private static var discernment: NoticeCard.Point {
        .init(symbol: "exclamationmark.bubble", text: String(localized: "AI 的回复可能不准确，也可能不适当，请注意甄别，不要轻信或随意传播。"))
    }
}
