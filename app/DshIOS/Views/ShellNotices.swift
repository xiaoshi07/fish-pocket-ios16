import SwiftUI

/// Shell notices, filling the screen they sit on (the gap between them takes no
/// touches). On top, what describes the app's state: the connection banner (S-10)
/// and the account notices. At the bottom, in the thumb's reach just above the
/// composer, the shell toast (S-128, one at a time, a newer one replaces it).
struct ShellNotices: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.noticesHosted) private var hosted
    /// The window's bottom docks: where the page in front has its composer.
    @Environment(\.dshBottomDocks) private var docks: BottomDocks?
    /// The banner waits a moment so a quick reconnect never flashes it.
    @State private var showOffline = false
    /// The engine is away for plugin changes (`RecoveryState.pluginRestart`), not lost: kept for
    /// as long as the banner is up, so it does not turn into 「已断开」 while the page reconnects.
    @State private var offlineForPlugins = false
    @ObservedObject private var engine = NodeEngine.shared

    /// Over a sheet there is no composer, but there may be a bottom bar. Elsewhere, from the top
    /// of the dock on screen: with the tab bar under the composer, its height alone fell short of
    /// it. A dock top outside the area is not on this screen (a page off to the side): the notices
    /// then keep to the bottom edge, as on a page without a dock.
    private func bottomInset(in area: CGRect) -> CGFloat {
        if hosted { return 56 }
        guard let top = docks?.top, area.minY < top, top < area.maxY else { return 8 }
        return area.maxY - top + 8
    }

    var body: some View {
        // Placed from what is known from outside, in one direction: the area the shell hands
        // down, read while laying out, and the dock's top its page reports. Nothing here is
        // measured and kept: kept, an inset moved the edge it was taken from, and the next one
        // again, without end (a sheet closing over a conversation hung the app).
        GeometryReader { proxy in
            let _ = LayoutLoopGuard.tick("ShellNotices.layout")
            notices(inset: bottomInset(in: proxy.frame(in: .global)))
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .top)
        }
    }

    /// The plugin install sheet is up showing the engine restart it waits for: no banner, over
    /// it or behind it, saying the same.
    private var restartShownBySheet: Bool { app.pluginInstall.open && app.pluginInstall.restartWait != nil }

    private func notices(inset: CGFloat) -> some View {
        VStack(spacing: 8) {
            if showOffline && !restartShownBySheet {
                Group {
                    if offlineForPlugins {
                        Label("正在应用插件更改，重启引擎…", systemImage: "puzzlepiece.extension")
                    } else {
                        Label("引擎已断开，正在重连…", systemImage: "wifi.exclamationmark")
                    }
                }
                .font(.footnote.weight(.medium))
                .foregroundStyle(Palette.ink)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Palette.grouped, in: Capsule())
                .overlay(Capsule().strokeBorder(Palette.stroke))
                .transition(.move(edge: .top).combined(with: .opacity))
            }
            AccountNotices()
            FishPocketNotices()
            Spacer(minLength: 0)
            if ReadAloud.shared.speaking {
                ReadAloudBar()
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            if let toast = app.toast {
                ToastView(toast: toast) { withAnimation { app.dismissToast(toast.id) } }
                    .id(toast.id)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, inset)
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: app.toast)
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: ReadAloud.shared.speaking)
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: showOffline)
        .task(id: app.connected) {
            guard !app.connected, app.generation > 0 else { showOffline = false; offlineForPlugins = false; return }
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled {
                LaunchTrace.log("banner: \(offlineForPlugins ? "applying plugin changes" : "engine disconnected")")
                showOffline = true
            }
        }
        .dshOnChangeInitial(of: engine.recovery?.pluginRestart == true) { restarting in
            if restarting, !app.connected { offlineForPlugins = true }
        }
    }
}

/// The toast bar: an icon for its tone, the short text, and its button on the
/// right edge. A tap elsewhere dismisses it.
private struct ToastView: View {
    let toast: Toast
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            switch toast.tone {
            case .success: Image(systemName: "checkmark.circle.fill")
            case .warning: Image(systemName: "exclamationmark.triangle.fill")
            case .plain: EmptyView()
            }
            Text(toast.text)
                .fixedSize(horizontal: false, vertical: true)
            if !toast.actions.isEmpty {
                Spacer(minLength: 8)
                ForEach(Array(toast.actions.enumerated()), id: \.offset) { _, action in
                    Button {
                        Haptics.tap()
                        action.perform()
                        dismiss()
                    } label: {
                        Text(action.label).font(.subheadline.weight(.semibold)).padding(.horizontal, 8).hitTarget()
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .font(.subheadline.weight(.medium))
        .foregroundStyle(Palette.onInk)
        .padding(.leading, 16)
        .padding(.trailing, toast.actions.isEmpty ? 16 : 8)
        .frame(minHeight: 44)
        .padding(.vertical, toast.actions.isEmpty ? 2 : 0)
        .frame(maxWidth: toast.actions.isEmpty ? nil : 480)
        .background(Palette.ink, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .onTapGesture(perform: dismiss)
        .accessibilityElement(children: .contain)
        .task {
            try? await Task.sleep(for: .seconds(toast.duration))
            // Cancelled means this host went away, and the sleep returns at once: the toast
            // itself is still due, on whichever host remains. Installing an enable failure
            // raises it just as the install sheet closes.
            if !Task.isCancelled { dismiss() }
        }
    }
}

/// While a reply is read aloud: what is happening, pause or go on, and stop.
private struct ReadAloudBar: View {
    private var reading: ReadAloud { .shared }

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "speaker.wave.2.fill")
                
                .foregroundStyle(Palette.secondary)
                .padding(.leading, 14)
            (reading.paused ? Text("朗读已暂停") : Text("正在朗读"))
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Palette.ink)
                .padding(.trailing, 6)
            Button {
                Haptics.tap()
                if reading.paused { reading.resume() } else { reading.pause() }
            } label: {
                Image(systemName: reading.paused ? "play.fill" : "pause.fill").frame(width: 40, height: 40)
            }
            .accessibilityLabel(reading.paused ? Text("继续朗读") : Text("暂停朗读"))
            Button {
                Haptics.tap()
                reading.stop()
            } label: {
                Image(systemName: "xmark").font(.footnote.weight(.semibold)).frame(width: 40, height: 40)
            }
            .accessibilityLabel(Text("停止朗读"))
            .padding(.trailing, 2)
        }
        .buttonStyle(.plain)
        .foregroundStyle(Palette.ink)
        .frame(height: 44)
        .background(Palette.grouped, in: Capsule())
        .overlay(Capsule().strokeBorder(Palette.stroke))
        .accessibilityElement(children: .contain)
    }
}
