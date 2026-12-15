import SwiftUI

/// What the agent has going on beside the conversation, floating over its foot: the web page it
/// works in, as a small picture of it, and its background jobs. One tap opens either, without a trip
/// to the top bar. Each shows only while there is something to see; a running one carries the green dot.
struct ConversationActivity: View {
    let sessionId: String
    @ObservedObject var jobs: JobsModel
    /// The workbench already shows the browser beside the conversation (iPad).
    let browserShown: Bool
    /// A group chat: its members' browsers and its own, one picture for all of them (`GroupBrowsers`).
    var roomId: String?
    /// The background jobs chip: a group's session runs none of its own to show.
    var showsJobs = true
    let openBrowser: () -> Void
    let openJobs: () -> Void
    @EnvironmentObject private var app: AppModel

    /// What the picture shows: the browser in front, and in a group chat whose it is and how many
    /// more lie behind it.
    struct Picture {
        let model: BrowserModel
        var owner: GroupBrowser.Owner?
        var room: RoomInfo?
        var behind = 0
    }

    /// A subagent works in the browser of the conversation that started it, a Bot's chat in the Bot's;
    /// a group chat shows its browser used last, with the others behind it. Not once the user closed
    /// its picture (`BrowserPreviewSetting`, a group's `GroupPreviews`): the page is still there.
    @MainActor
    static func picture(of sessionId: String, roomId: String?, in app: AppModel) -> Picture? {
        if let roomId {
            guard GroupPreviews.shared.isShown(roomId) else { return nil }
            let browsers = GroupBrowsers.list(roomId: roomId, in: app)
            guard let front = GroupBrowsers.latest(browsers) else { return nil }
            return Picture(model: front.model, owner: front.owner, room: app.botTeam.room(roomId), behind: browsers.count - 1)
        }
        guard let model = BrowserOwnership.existing(of: sessionId, in: app), model.hasPages, model.previewShown else { return nil }
        return Picture(model: model)
    }

    /// How much room the timeline leaves under its last row, so what floats here never sits on it.
    @MainActor
    static func room(sessionId: String, roomId: String?, showsJobs: Bool, jobs: JobsModel, browserShown: Bool, in app: AppModel) -> CGFloat {
        if !browserShown, let picture = picture(of: sessionId, roomId: roomId, in: app) { return picture.model.thumbnailSize.height + 12 }
        return showsJobs && jobs.visibleCount > 0 ? 48 : 0
    }

    var body: some View {
        // Read here so the chips follow a browser made after this view.
        let picture = browserShown ? nil : Self.picture(of: sessionId, roomId: roomId, in: app)
        HStack(alignment: .bottom, spacing: 8) {
            if let picture {
                // A view of its own: a new picture redraws it alone, and it is the one that watches.
                BrowserThumbnail(browser: picture.model, owner: picture.owner, room: picture.room, behind: picture.behind, action: openBrowser) {
                    close(picture.model)
                }
                .id(ObjectIdentifier(picture.model))
            }
            if showsJobs, jobs.visibleCount > 0 {
                chip(
                    text: jobs.live.isEmpty ? Text("\(jobs.visibleCount) 个后台任务") : Text("\(jobs.live.count) 个后台任务运行中"),
                    running: !jobs.live.isEmpty,
                    action: openJobs
                )
            }
        }
        .animation(.spring(response: 0.18, dampingFraction: 0.85), value: picture.map { ObjectIdentifier($0.model) })
        .animation(.spring(response: 0.18, dampingFraction: 0.85), value: jobs.visibleCount)
    }

    /// The picture goes for this conversation (or Bot, or group), the page stays in the browser. The
    /// first time anywhere, a word on where to find it: a group chat has no workbench, its menu has
    /// the browser.
    private func close(_ browser: BrowserModel) {
        withAnimation(.spring(response: 0.18, dampingFraction: 0.85)) {
            if let roomId {
                GroupPreviews.shared.show(false, room: roomId)
            } else {
                browser.showPreview(false)
            }
        }
        if BrowserPreviewSetting().firstTurnedOff() {
            app.showToast(roomId == nil ? String(localized: "已关闭预览，可在工作台的浏览器里查看") : String(localized: "已关闭预览，可在右上角菜单的浏览器里查看"))
        }
    }

    /// No picture, only the state, as each job's row in the list shows it: a breathing green dot
    /// while one runs, a grey one when all have ended.
    private func chip(text: Text, running: Bool, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            HStack(spacing: 7) {
                JobsDot(running: running)
                text.font(.footnote.weight(.medium)).lineLimit(1)
            }
            .foregroundStyle(Palette.ink)
            .padding(.horizontal, 12)
            .frame(height: 36)
            .floatingGlass(in: Capsule())
            .hitTarget()
        }
        .buttonStyle(.plain)
        .transition(.opacity.combined(with: .scale(scale: 0.8)))
        .accessibilityLabel(text)
    }
}

/// The background jobs chip's mark. The halo breathes while a job runs, unless motion is reduced.
private struct JobsDot: View {
    let running: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var breathing = false

    var body: some View {
        let color = running ? Palette.running : Palette.faint
        ZStack {
            if running {
                Circle()
                    .fill(color.opacity(breathing ? 0.08 : 0.25))
                    .scaleEffect(breathing ? 1.7 : 1)
            }
            Circle().fill(color).frame(width: 7, height: 7)
        }
        .frame(width: 12, height: 12)
        .onAppear { breathe() }
        .dshOnChangeValue(of: running) { _ in breathe() }
        .accessibilityHidden(true)
    }

    private func breathe() {
        breathing = false
        guard running, !reduceMotion else { return }
        withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) { breathing = true }
    }
}
