import SwiftUI

/// 后台保活 in 设置: three switches (`BackgroundKeeper`).
///
/// - 仅在有未完成任务或计划时 (off by default): when to keep the app running off screen. Off, the
///   whole time it is off screen; on, only while the 活动 tab lists work that needs the engine. It
///   says when the silent audio plays, so it is greyed out while that is off.
/// - 静音音频 (on by default): how, with silent audio. Turning it off asks first.
/// - 任务续跑 (iOS 26+, off by default): the system's continued-processing task, which only ever
///   runs for turns still going when the app leaves the screen.
struct KeepAliveSection: View {
    @EnvironmentObject private var app: AppModel
    @AppStorage(BackgroundKeeper.onDemandKey) private var onDemand = BackgroundKeeper.onDemandDefault
    @AppStorage(BackgroundKeeper.enabledKey) private var silentAudio = true
    @AppStorage(BackgroundKeeper.continuedKey) private var continuedProcessing = BackgroundKeeper.continuedDefault
    @State private var confirmingOff = false

    var body: some View {
        Section {
            // Greyed out the switch alone; the label fades with it.
            Toggle(isOn: $onDemand) { Label("仅在有未完成任务或计划时", systemImage: "checklist").opacity(silentAudio ? 1 : 0.4) }
                .disabled(!silentAudio)
            // Turning it off asks first: without it the system may end the engine in the background.
            Toggle(isOn: Binding(get: { silentAudio }, set: { on in
                if on { silentAudio = true } else { confirmingOff = true }
            })) {
                Label("静音音频", systemImage: "speaker.slash")
            }
            // On the row, not the section: from there iOS 18 sets the alert in the header's capitals.
            .alert("关闭静音音频？", isPresented: $confirmingOff) {
                Button("取消", role: .cancel) {}
                // Its own key: the shared 关闭 is "Close", which reads wrong on a switch.
                Button(String(localized: "keepAlive.silentAudio.turnOff", defaultValue: "关闭",
                              comment: "Alert button: turns the silent audio switch off"), role: .destructive) {
                    silentAudio = false
                }
            } message: {
                Text([String(localized: "离开 App 时\(turnsOffScreen)，之后引擎可能被系统暂停，自动化和开发服务器会中断。"),
                      app.chatAppsOffWarning].compactMap { $0 }.joined(separator: "\n"))
            }
            // The system's continued-processing task exists from iOS 26 only.
            if #available(iOS 26.0, *) {
                Toggle(isOn: $continuedProcessing) { Label("任务续跑", systemImage: "hourglass") }
            }
        } header: {
            Text("后台保活")
        } footer: {
            Text([footer, app.chatAppsNote(keepingAlive: silentAudio)].compactMap { $0 }.joined(separator: "\n"))
        }
        .dshOnChangeValue(of: onDemand) { _ in BackgroundKeeper.shared.settingsChanged() }
        .dshOnChangeValue(of: silentAudio) { _ in BackgroundKeeper.shared.settingsChanged() }
        .dshOnChangeValue(of: continuedProcessing) { _ in BackgroundKeeper.shared.settingsChanged() }
    }

    /// 任务续跑 is on and available (BackgroundKeeper's continued task needs iOS 26).
    private var continuesTurns: Bool {
        guard #available(iOS 26.0, *) else { return false }
        return continuedProcessing
    }

    /// What happens to in-flight turns when nothing keeps the app running.
    private var turnsOffScreen: String {
        continuesTurns
            ? String(localized: "进行中的任务会继续跑完（系统显示进度，可随时停止）")
            : String(localized: "进行中的任务最多再跑约 30 秒")
    }

    private var footer: String {
        if !silentAudio {
            return String(localized: "离开 App 后，\(turnsOffScreen)，之后引擎可能被系统暂停。")
        }
        if onDemand {
            return continuesTurns
                ? String(localized: "「活动」里有进行中的会话、后台任务、开启的自动化或连着的聊天软件时，离开 App 后播放无声音频让它们继续运行，会多耗一些电；都没有时不做额外保活，App 照常被系统暂停，回来时自动恢复。音频被来电等打断时，进行中的任务仍会继续跑完。")
                : String(localized: "「活动」里有进行中的会话、后台任务、开启的自动化或连着的聊天软件时，离开 App 后播放无声音频让它们继续运行，会多耗一些电；都没有时不做额外保活，App 照常被系统暂停，回来时自动恢复。")
        }
        return continuesTurns
            ? String(localized: "离开 App 后一直播放无声音频，没有任务或计划时也保持运行，会多耗一些电。音频被来电等打断时，进行中的任务仍会继续跑完。")
            : String(localized: "离开 App 后一直播放无声音频，没有任务或计划时也保持运行，会多耗一些电。")
    }
}
