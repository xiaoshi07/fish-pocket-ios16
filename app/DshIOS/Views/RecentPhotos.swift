import PhotosUI
import SwiftUI

/// The library's latest photos and videos in a row at the top of the ＋ tray (#366): the system's
/// own picker, embedded. It runs outside the app, so it asks for no permission and the app sees
/// only what is tapped; the agent's photo capability stays as the user set it. A tap puts the
/// photo in the draft at once, with a tick of the phone, a second tap takes it out again; the
/// tray stays up for more, and says what is ticked on its way back (`AddPickedButton`).
/// Photos already in the draft (picked here or in the full picker) open ticked.
struct RecentPhotos: View {
    let draft: LibraryDraft
    /// What is ticked, for the tray's button.
    @Binding var pick: LibraryPick
    @EnvironmentObject private var app: AppModel
    @Environment(\.colorScheme) private var colorScheme
    @State private var picked: [PhotosPickerItem]
    /// Which of them are videos: what the picker says of a photo tapped here, what the draft
    /// says of one already in it (an item made from an identifier knows nothing of its type).
    @State private var movies: Set<String>
    /// Let go by the row itself (refused by the draft): no tick of the phone for it.
    @State private var dropping: Set<String> = []
    /// Tapped since the tray opened: what was in the draft already needs no button to add it.
    @State private var touched = false

    static let height: CGFloat = 96

    /// The picker numbers what is ticked in white on the tint, and our tint is the ink: near
    /// white in dark mode, where the numbers vanished into it. So it gets the ink of light mode.
    private static let numbers = Color(uiColor: UIColor(named: "Ink")?.resolvedColor(with: UITraitCollection(userInterfaceStyle: .light)) ?? .black)

    /// From iOS 26 the picker is drawn by its own process, which takes none of our tint (checked
    /// on 27): it numbers on the ink as the look it opens with resolves it. Opened light, that is
    /// the dark ink in both looks. The thumbnails fill the row, so little else of it shows; while
    /// it loads, its placeholder is grey in dark mode.
    private var pickerLook: ColorScheme {
        if #available(iOS 26, *) { return .light }
        return colorScheme
    }

    /// iOS 26 leaves an empty strip above the embedded picker's grid; 18 and 27 start the grid at
    /// the top. It is drawn by the picker's own process (its content margins are already off on
    /// every edge), 10 or 16 pt on 26.5, iPhone and iPad, changing from one opening to the next.
    /// The picker is made 16 pt taller and its top is cut off, so the photos fill the row; when
    /// the strip is 10 pt, the thumbnails lose 6 pt at the top. In an overlay, so the row keeps
    /// its height: a taller child, even clipped, makes the list row that much taller.
    private static var topGap: CGFloat {
        if #available(iOS 27, *) { return 0 }
        if #available(iOS 26, *) { return 16 }
        return 0
    }

    init(draft: LibraryDraft, pick: Binding<LibraryPick>) {
        self.draft = draft
        _pick = pick
        _picked = State(initialValue: draft.assets().map { PhotosPickerItem(itemIdentifier: $0) })
        _movies = State(initialValue: draft.movies())
    }

    var body: some View {
        Color.clear
            .frame(height: Self.height)
            .overlay(alignment: .bottom) {
                PhotosPicker(selection: $picked, selectionBehavior: .continuousAndOrdered,
                             matching: .any(of: [.images, .videos]), preferredItemEncoding: .current,
                             photoLibrary: .shared()) {
                    EmptyView()
                }
                .photosPickerStyle(.compact)
                .photosPickerAccessoryVisibility(.hidden, edges: .all)
                .photosPickerDisabledCapabilities([.search, .collectionNavigation, .stagingArea, .selectionActions])
                .frame(height: Self.height + Self.topGap)
                // White numbers on the dark ink in both looks: by the tint on iOS 18, by the look
                // from 26. iOS 17 numbers on its own blue, whatever the tint.
                .tint(Self.numbers)
                .environment(\.colorScheme, pickerLook)
                // On iOS 26 the picker keeps the light or dark look it opened with; a new one
                // takes the current look. The selection is ours, so the ticks stay.
                .id(colorScheme)
            }
            .clipped()
            .onAppear { count() }
            .dshOnChange(of: picked) { old, new in
                let now = Set(new.compactMap(\.itemIdentifier))
                let inDraft = Set(draft.assets())
                for asset in inDraft.subtracting(now) { draft.remove(asset) }
                let before = Set(old.compactMap(\.itemIdentifier))
                for item in new {
                    guard let asset = item.itemIdentifier, !before.contains(asset) else { continue }
                    if item.isMovie { movies.insert(asset) }
                    guard !inDraft.contains(asset) else { continue }
                    Task { await add(item, asset: asset) }
                }
                let changed = now.symmetricDifference(before)
                if !changed.isEmpty, !changed.isSubset(of: dropping) {
                    Haptics.select()
                    touched = true
                }
                dropping.subtract(changed)
                count()
            }
    }

    private func count() {
        let assets = picked.compactMap(\.itemIdentifier)
        let videos = assets.filter(movies.contains).count
        let now = LibraryPick(photos: assets.count - videos, videos: videos, touched: touched)
        if pick != now { pick = now }
    }

    private func add(_ item: PhotosPickerItem, asset: String) async {
        if let refusal = await draft.add(item, asset) {
            // Not in the draft, so not ticked either.
            dropping.insert(asset)
            picked.removeAll { $0.itemIdentifier == asset }
            app.showToast(refusal)
        } else if !picked.contains(where: { $0.itemIdentifier == asset }) {
            // Let go while it was read.
            draft.remove(asset)
        }
    }
}

/// What is ticked in the photo row.
struct LibraryPick: Equatable {
    var photos = 0
    var videos = 0
    /// Changed since the tray opened.
    var touched = false

    /// What the tray's button is for: something ticked here this time.
    var shown: Bool { touched && photos + videos > 0 }
}

/// The tray's way back to the message once photos are ticked in its photo row: they are in the
/// draft already, so it only closes the tray, saying what went in. Laid over the bottom of the
/// tray's rows, which scroll out from under it (`safeAreaInset`).
struct AddPickedButton: View {
    let pick: LibraryPick
    let action: () -> Void
    /// How much of the tray it covers, its margins included. The tray keeps the height it had
    /// without it (`FittedTrayHeight`'s `less`): growing to fit it would move the photos up from
    /// under the finger between one tick and the next.
    static let height: CGFloat = margins.top + 50 + margins.bottom
    // The rows' own margin at the sides, so its edges line up with theirs.
    private static let margins = EdgeInsets(top: 8, leading: 16, bottom: 12, trailing: 16)

    var body: some View {
        Button(action: action) {
            if pick.videos == 0 {
                Text("添加 \(pick.photos) 张照片")
            } else if pick.photos == 0 {
                Text("添加 \(pick.videos) 个视频")
            } else {
                Text("添加 \(pick.photos + pick.videos) 项")
            }
        }
        .buttonStyle(.capsule(.primary, height: 50))
        .padding(Self.margins)
        .background(Palette.background.ignoresSafeArea(edges: .bottom))
    }
}

extension View {
    /// `AddPickedButton` over the bottom of the rows once photos are ticked there; the rows it
    /// covers scroll out from under it.
    func addPickedButton(_ pick: LibraryPick, action: @escaping () -> Void) -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) {
            if pick.shown {
                AddPickedButton(pick: pick, action: action)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.25, dampingFraction: 0.85), value: pick.shown)
    }
}

/// Where the photo row puts what is tapped: a conversation's draft, or a remote one's.
struct LibraryDraft {
    /// The library photos and videos in the draft, by the library's identifier and in the
    /// draft's order: shown ticked, numbered in that order where the picker numbers them.
    var assets: @MainActor () -> [String]
    /// Which of them are videos.
    var movies: @MainActor () -> Set<String>
    /// Puts one in the draft; what to tell the user instead when it cannot go in.
    var add: @MainActor (_ item: PhotosPickerItem, _ asset: String) async -> String?
    /// Takes one out of the draft again; nothing when it is not there.
    var remove: @MainActor (_ asset: String) -> Void
}

extension ComposerModel {
    var libraryDraft: LibraryDraft {
        LibraryDraft(
            assets: { [weak self] in
                guard let self else { return [] }
                return attachments.compactMap { self.libraryAssets[$0.id] }
            },
            // What comes from the library is a photo or a video (a file, or still being read).
            movies: { [weak self] in
                guard let self else { return [] }
                return Set(attachments.filter { !$0.isImage }.compactMap { self.libraryAssets[$0.id] })
            },
            add: { [weak self] item, asset in await self?.addLibraryItem(item, asset: asset) },
            remove: { [weak self] asset in
                guard let self else { return }
                for (id, from) in libraryAssets where from == asset { removeAttachment(id) }
            })
    }

    private func addLibraryItem(_ item: PhotosPickerItem, asset: String) async -> String? {
        if item.isMovie {
            readMovie(origin: .library) { started in try await item.loadMovie(started: started) }
            noteLibraryAsset(asset)
            return nil
        }
        guard let data = try? await item.loadTransferable(type: Data.self) else { return nil }
        if let refusal = addImage(data: data, origin: .library) { return refusal }
        noteLibraryAsset(asset)
        return nil
    }

    /// The attachment just added came from this library photo (`libraryAssets`).
    func noteLibraryAsset(_ asset: String?) {
        guard let asset, let id = attachments.last?.id else { return }
        libraryAssets[id] = asset
    }
}
