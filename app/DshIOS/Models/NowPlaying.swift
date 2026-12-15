import MediaPlayer
import MusicKit
import SwiftUI
import Combine

/// 正在播放: the Music app's player, while it plays what Fish Pocket put on.
///
/// An agent's `music play` and a Mini App's `fishpocket.music.play` both hand the queue to the Music
/// app (`caps_music.m`, `MusicCatalogProvider`), which then plays on its own: the lock screen and
/// Control Center already show it. In the app it is a section of 活动, which opens the full page
/// (`NowPlayingSheet`); while it plays, 活动's tab icon shows level bars (`MainView.activitySymbol`).
///
/// Only what Fish Pocket started: those two post `started` when the Music app took the queue, and
/// from then on whatever the Music app plays is shown, until its queue runs out or the person closes
/// it here. Music they put on in the Music app themselves is not this app's to show. It needs no
/// running app (the Music app plays it), so it is not counted to `BackgroundWork`.
@MainActor
final class NowPlaying: ObservableObject  {
    static let shared = NowPlaying()
    /// Posted (from any thread) when Fish Pocket started the Music app playing.
    nonisolated static let started = Notification.Name("DshMusicStarted")
    private static let oursKey = "dsh.nowPlaying.ours"

    struct Song: Equatable {
        let id: UInt64
        let title: String
        let artist: String
        let album: String
        let duration: TimeInterval
    }

    @Published private(set) var song: Song?
    @Published private(set) var playing = false
    @Published private(set) var cover: UIImage?
    /// Where the song was when last read, and when: the clock runs on from there while it plays.
    @Published private(set) var position: TimeInterval = 0
    @Published private(set) var readAt = Date()

    /// There is something to show.
    var shown: Bool { song != nil }

    /// Fish Pocket put on what the Music app plays, and it has not been closed here. Kept across
    /// launches: the music goes on when the app is gone.
    @Published private var ours = UserDefaults.standard.bool(forKey: oursKey) {
        didSet { UserDefaults.standard.set(ours, forKey: Self.oursKey) }
    }
    private var observers: [NSObjectProtocol] = []
    private var playerObservers: [NSObjectProtocol] = []
    private var coverOf: UInt64?
    private var demo = false

    private var player: MPMusicPlayerController { .systemMusicPlayer }

    /// From launch on.
    func start() {
        guard observers.isEmpty else { return }
        #if DEBUG
        // `-dshNowPlayingDemo YES`: a song as if an agent had put it on, for the simulator, which
        // has no Music app. The buttons play and pause it here.
        if UserDefaults.standard.bool(forKey: "dshNowPlayingDemo") {
            demo = true
            song = Song(id: 1, title: "晴天", artist: "周杰伦", album: "叶惠美", duration: 269)
            playing = true
            position = 42
            readAt = .now
            return
        }
        #endif
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: Self.started, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { NowPlaying.shared.began() }
        })
        // The person may have skipped or paused from the lock screen while the app was away.
        observers.append(center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { NowPlaying.shared.refresh() }
        })
        if ours { watch() }
        refresh()
    }

    /// Hidden here; the music plays on in the Music app.
    func close() {
        if demo { song = nil; return }
        ours = false
        unwatch()
        refresh()
    }

    func toggle() {
        if demo {
            position = elapsed()
            readAt = .now
            playing.toggle()
            return
        }
        if playing { player.pause() } else { player.play() }
        Haptics.tap()
    }

    func next() {
        player.skipToNextItem()
        Haptics.tap()
    }

    /// As the Music app's own button: back to the song's start once a few seconds in, or when it is
    /// the first in the queue (there is no song before it, and a press that does nothing reads as broken).
    func previous() {
        let time = player.currentPlaybackTime
        if (time.isFinite && time > 3) || player.indexOfNowPlayingItem == 0 {
            player.skipToBeginning()
        } else {
            player.skipToPreviousItem()
        }
        Haptics.tap()
    }

    /// Where the song is now.
    func elapsed(at now: Date = .now) -> TimeInterval {
        let moved = playing ? now.timeIntervalSince(readAt) : 0
        return min(position + moved, song?.duration ?? .infinity)
    }

    private func began() {
        ours = true
        watch()
        refresh()
    }

    private func watch() {
        guard playerObservers.isEmpty, MPMediaLibrary.authorizationStatus() == .authorized else { return }
        player.beginGeneratingPlaybackNotifications()
        for name in [Notification.Name.MPMusicPlayerControllerNowPlayingItemDidChange, .MPMusicPlayerControllerPlaybackStateDidChange] {
            playerObservers.append(NotificationCenter.default.addObserver(forName: name, object: player, queue: .main) { _ in
                MainActor.assumeIsolated { NowPlaying.shared.refresh() }
            })
        }
    }

    private func unwatch() {
        guard !playerObservers.isEmpty else { return }
        playerObservers.forEach(NotificationCenter.default.removeObserver)
        playerObservers = []
        player.endGeneratingPlaybackNotifications()
    }

    func refresh() {
        if demo { return }
        guard ours, MPMediaLibrary.authorizationStatus() == .authorized else {
            song = nil
            return
        }
        watch()
        guard let item = player.nowPlayingItem else {
            // The queue ran out (or the Music app was quit): what Fish Pocket put on is over.
            song = nil
            ours = false
            unwatch()
            return
        }
        let read = Song(id: item.persistentID, title: item.title ?? "", artist: item.artist ?? "",
                        album: item.albumTitle ?? "", duration: item.playbackDuration)
        if read != song { song = read }
        playing = player.playbackState == .playing
        let time = player.currentPlaybackTime
        position = time.isFinite ? time : 0
        readAt = .now
        if coverOf != read.id {
            coverOf = read.id
            cover = item.artwork?.image(at: CGSize(width: 600, height: 600))
            // A song from the Apple Music catalogue has no artwork of the library's: the catalogue's own.
            if cover == nil { Task { await loadCatalogCover(for: read.id) } }
        }
    }

    private func loadCatalogCover(for id: UInt64) async {
        guard let url = SystemMusicPlayer.shared.queue.currentEntry?.artwork?.url(width: 600, height: 600),
              let (data, _) = try? await URLSession.shared.data(from: url),
              let image = UIImage(data: data), coverOf == id else { return }
        cover = image
    }
}

// MARK: - Views

/// The song's cover, or a note where there is none.
struct NowPlayingCover: View {
    let size: CGFloat
    @StateObject private var model = NowPlaying.shared

    var body: some View {
        Group {
            if let cover = model.cover {
                Image(uiImage: cover).resizable().scaledToFill()
            } else {
                ZStack {
                    Palette.control
                    Image(systemName: "music.note").font(.system(size: size * 0.4)).foregroundStyle(Palette.faint)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.18, style: .continuous))
        .accessibilityHidden(true)
    }
}

/// One line: cover, song, play or pause, next. The row of 活动. Tapping the song opens
/// `NowPlayingSheet`.
struct NowPlayingRow: View {
    let open: () -> Void
    @StateObject private var model = NowPlaying.shared

    var body: some View {
        if let song = model.song {
            HStack(spacing: 12) {
                Button(action: open) {
                    HStack(spacing: 12) {
                        NowPlayingCover(size: 44)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(song.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                            if !song.artist.isEmpty {
                                Text(song.artist).font(.footnote).foregroundStyle(Palette.secondary).lineLimit(1)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("正在播放：\(song.title)"))
                .accessibilityHint(Text("打开播放详情"))
                Button(action: model.toggle) {
                    Image(systemName: model.playing ? "pause.fill" : "play.fill").font(.title3).hitTarget()
                }
                .buttonStyle(.plain)
                .accessibilityLabel(model.playing ? Text("暂停") : Text("播放"))
                Button(action: model.next) {
                    Image(systemName: "forward.fill").font(.title3).hitTarget()
                }
                .buttonStyle(.plain)
                .accessibilityLabel("下一首")
            }
            .foregroundStyle(Palette.ink)
        }
    }
}

/// The song, large, with the Music app's three buttons and a way to it.
struct NowPlayingSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @StateObject private var model = NowPlaying.shared
    /// Half height (the sheet opens so, and can be pulled up): the cover goes small beside the
    /// title, so the progress and the three buttons still show without scrolling.
    @State private var half = true

    var body: some View {
        NavigationStack {
            ScrollView {
                if let song = model.song {
                    VStack(spacing: 22) {
                        heading(song)
                        progress(song)
                        controls
                        Button {
                            if let url = URL(string: "music://") { openURL(url) }
                        } label: {
                            Label("在「音乐」中打开", systemImage: "arrow.up.forward.app")
                                .font(.subheadline.weight(.medium))
                        }
                        .buttonStyle(CapsuleButtonStyle(kind: .secondary, height: 44, fill: false))
                        Button("不在 App 里显示") {
                            model.close()
                            dismiss()
                        }
                        .font(.footnote)
                        .foregroundStyle(Palette.secondary)
                        .buttonStyle(.plain)
                        .hitTarget()
                        Text("音乐由「音乐」App 播放，关掉 Fish Pocket 也会接着放。")
                            .font(.footnote)
                            .foregroundStyle(Palette.faint)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: 420)
                    .padding(.horizontal, 28)
                    .padding(.bottom, 24)
                    .frame(maxWidth: .infinity)
                }
            }
            .navigationTitle("正在播放")
            .navigationBarTitleDisplayMode(.inline)
            .closeButton(dismiss)
            .steadyBar()
            // Nothing left to show (the queue ran out, or closed): the page goes too.
            .dshOnChangeValue(of: model.song == nil) { gone in if gone { dismiss() } }
            .onAppear { model.refresh() }
            .onGeometryChange(for: Bool.self) { $0.size.height < 560 } action: { small in
                withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { half = small }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    @ViewBuilder
    private func heading(_ song: NowPlaying.Song) -> some View {
        let byline = [song.artist, song.album].filter { !$0.isEmpty }.joined(separator: " · ")
        if half {
            HStack(spacing: 16) {
                NowPlayingCover(size: 96)
                    .shadow(color: .black.opacity(0.14), radius: 12, y: 6)
                VStack(alignment: .leading, spacing: 4) {
                    Text(song.title).font(.title3.weight(.bold)).lineLimit(2)
                    if !byline.isEmpty {
                        Text(byline).font(.subheadline).foregroundStyle(Palette.secondary).lineLimit(2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.top, 4)
        } else {
            NowPlayingCover(size: 280)
                .shadow(color: .black.opacity(0.18), radius: 24, y: 12)
                .padding(.top, 8)
            VStack(spacing: 6) {
                Text(song.title).font(.title2.weight(.bold)).multilineTextAlignment(.center)
                if !byline.isEmpty {
                    Text(byline).font(.body).foregroundStyle(Palette.secondary).multilineTextAlignment(.center)
                }
            }
        }
    }

    private func progress(_ song: NowPlaying.Song) -> some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { context in
            let elapsed = model.elapsed(at: context.date)
            let length = max(song.duration, 1)
            VStack(spacing: 6) {
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Palette.control)
                        Capsule().fill(Palette.ink).frame(width: geometry.size.width * min(elapsed / length, 1))
                    }
                }
                .frame(height: 5)
                HStack {
                    Text(Self.clock(elapsed))
                    Spacer()
                    Text(verbatim: "-" + Self.clock(max(song.duration - elapsed, 0)))
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(Palette.secondary)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("已播放 \(Self.clock(elapsed))，共 \(Self.clock(song.duration))"))
        }
    }

    private var controls: some View {
        HStack(spacing: 40) {
            Button(action: model.previous) { Image(systemName: "backward.fill").font(.title).hitTarget() }
                .accessibilityLabel("上一首")
            Button(action: model.toggle) {
                Image(systemName: model.playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(Palette.onInk)
                    .frame(width: 72, height: 72)
                    .background(Palette.ink, in: Circle())
            }
            .accessibilityLabel(model.playing ? Text("暂停") : Text("播放"))
            Button(action: model.next) { Image(systemName: "forward.fill").font(.title).hitTarget() }
                .accessibilityLabel("下一首")
        }
        .buttonStyle(.plain)
        .foregroundStyle(Palette.ink)
    }

    static func clock(_ seconds: TimeInterval) -> String {
        let whole = Int(max(seconds, 0).rounded(.down))
        return String(format: "%d:%02d", whole / 60, whole % 60)
    }
}
