import SwiftUI

/// The voice-message half of 模型设置 → 朗读和语音消息 (`ReadAloudSettingsPage`): where the agent
/// may answer with a voice message (ordinary sessions and Bot chats apart) and the rule it follows
/// for when one fits. They are read in the service and voice picked above, as replies are.
struct VoiceMessageSections: View {
    @EnvironmentObject private var app: AppModel
    @StateObject private var settings = VoiceMessageSettings.shared
    /// The rule as typed; saved after a pause and when leaving, not on every key. In the mainland
    /// edition a rule of the user's own is checked first (`NameCheck`), so it waits for 保存.
    @State private var draft = VoiceMessageSettings.shared.guidance
    @State private var checking = false
    /// The service said the rule typed cannot be used.
    @State private var refused = false

    var body: some View {
        Section {
            Toggle("会话", isOn: $settings.allowSessions)
            Toggle("Bot 聊天", isOn: $settings.allowBots)
        } header: {
            Text("允许发送语音消息")
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                Text("允许后，AI 会自己判断什么时候用语音回复你，像微信里的语音消息一样，轻点就能听。")
                Text("群聊、子智能体、语音通话中，以及从微信等 IM 渠道发来的消息，都不会收到语音消息。")
            }
        }
        .groupedRow()

        Section {
            TextEditor(text: $draft)
                .frame(minHeight: 140)
                .font(.body)
            if Edition.isMainland, draft != settings.guidance {
                Button("保存") { saveChecked() }.disabled(checking)
            }
            if draft != VoiceMessageSettings.defaultGuidance {
                Button("恢复默认") {
                    Haptics.tap()
                    draft = VoiceMessageSettings.defaultGuidance
                    settings.setGuidance(draft)
                }
            }
        } header: {
            Text("什么时候发")
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                if refused { Text(NameCheck.Kind.voiceRule.refusalText).foregroundStyle(Palette.removed) }
                Text("这段话会告诉 AI 什么时候适合发语音，可以按你的习惯改。语音里怎么说（口语、简短、不念代码和链接）由 App 固定告诉它，不用写在这里。")
            }
        }
        .groupedRow()
        .dshOnChangeValue(of: draft) { _ in refused = false }
        .task(id: draft) {
            guard !Edition.isMainland else { return }
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            settings.setGuidance(draft)
        }
        .onDisappear { if !Edition.isMainland { settings.setGuidance(draft) } }
    }

    /// 保存 in the mainland edition: checked first, signed in first.
    private func saveChecked() {
        let text = draft
        checking = true
        Task {
            defer { checking = false }
            guard let turnedDown = await NameCheck.review([(.voiceRule, text)], scene: .voiceMessageRule, app: app) else { return }
            guard turnedDown.isEmpty else {
                refused = true
                Haptics.warning()
                return
            }
            settings.setGuidance(text)
            Haptics.success()
        }
    }
}
