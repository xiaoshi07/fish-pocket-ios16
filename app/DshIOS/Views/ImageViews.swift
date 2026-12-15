import ImageIO
import SwiftUI
import UniformTypeIdentifiers

extension EnvironmentValues {
    /// The open conversation, for rows that read its attachments (images) or act on it.
    @Entry var sessionModel: SessionModel?
}

/// Images of one message (C-26): a single image keeps its shape with the long side at
/// 240 (aspect clamped to 1:4…4:1), several show as 64 pt squares. Tap for the viewer.
struct ImageGroup: View {
    let attachments: [Attachment]
    var alignment: HorizontalAlignment = .leading

    var body: some View {
        let images = attachments.filter { $0.attachmentId != nil }
        if images.count == 1, let only = images.first {
            AttachmentThumb(attachment: only, size: Self.singleSize(only))
        } else if !images.isEmpty {
            ThumbRows(spacing: 6, alignment: alignment) {
                ForEach(Array(images.enumerated()), id: \.offset) { _, attachment in
                    AttachmentThumb(attachment: attachment, size: CGSize(width: 64, height: 64))
                }
            }
        }
    }

    static func singleSize(_ attachment: Attachment) -> CGSize {
        guard let width = attachment.width, let height = attachment.height else { return singleSize(nil) }
        return singleSize(CGSize(width: width, height: height))
    }

    /// The same box for an image whose pixel size is known some other way; nil while it is not.
    static func singleSize(_ pixels: CGSize?) -> CGSize {
        let long: CGFloat = 240
        guard let pixels, pixels.width > 0, pixels.height > 0 else { return CGSize(width: long, height: long * 0.75) }
        let ratio = min(4, max(0.25, pixels.width / pixels.height))
        return ratio >= 1 ? CGSize(width: long, height: long / ratio) : CGSize(width: long * ratio, height: long)
    }
}

/// Thumbnails in as many rows as the width needs. A message holds up to 20 images: in one
/// row they were wider than a phone, and the whole timeline widened with them (cut off on
/// both sides, from iPhone Duo's outer display at five images to any phone). A remote
/// session's messages lay their pictures out the same way.
struct ThumbRows: Layout {
    let spacing: CGFloat
    let alignment: HorizontalAlignment

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(subviews, width: proposal.width)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(0, rows.count - 1))
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(subviews, width: bounds.width) {
            var x = switch alignment {
            case .trailing: bounds.maxX - row.width
            case .center: bounds.midX - row.width / 2
            default: bounds.minX
            }
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    /// Fills each row up to `width`; with no width given (or room for less than one), one per row at least.
    private func rows(_ subviews: Subviews, width: CGFloat?) -> [Row] {
        let limit = width ?? .infinity
        var rows: [Row] = []
        var row = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let added = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            if !row.indices.isEmpty, added > limit {
                rows.append(row)
                row = Row()
            }
            row.width = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            row.height = max(row.height, size.height)
            row.indices.append(index)
        }
        if !row.indices.isEmpty { rows.append(row) }
        return rows
    }
}

/// An image a reply shows with `![alt](path)`. The path is a file in the engine's
/// filesystem, relative to the session's working directory or absolute, and that
/// filesystem is on this device, so the bytes come straight from disk. It looks and
/// opens like a single attachment. A path that is not a readable image shows its alt
/// text instead, which is what the reply showed before images were drawn at all.
struct ReplyImage: View {
    let alt: String
    let destination: String
    /// Fills whatever box it is given, cropped, instead of sizing itself to the picture.
    var fills = false
    /// Shown instead of the alt text when the file is not a readable image.
    var fallback: AnyView?
    @Environment(\.fileLinkScope) private var scope
    @State private var image: UIImage?
    @State private var failed = false
    @State private var viewing = false

    /// Decoded files by path and modification time: lazy rows are rebuilt whenever they
    /// scroll back, and a streaming reply re-renders every frame.
    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 96 << 20
        return cache
    }()

    private var name: String { alt.isEmpty ? URL(fileURLWithPath: destination).lastPathComponent : alt }

    var body: some View {
        Group {
            if let image {
                let size = ImageGroup.singleSize(image.size)
                Button { viewing = true } label: {
                    Picture(image: image)
                        .frame(width: fills ? nil : size.width, height: fills ? nil : size.height)
                        .frame(minWidth: fills ? 0 : nil, maxWidth: fills ? .infinity : nil, minHeight: fills ? 0 : nil, maxHeight: fills ? .infinity : nil)
                        .clipped()
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .accessibilityLabel(Text(name))
                .accessibilityHint("查看大图")
            } else if failed {
                if let fallback { fallback } else { Text(name).foregroundStyle(Palette.secondary) }
            } else {
                let size = ImageGroup.singleSize(nil)
                Palette.field.overlay(ProgressView())
                    .frame(width: fills ? nil : size.width, height: fills ? nil : size.height)
                    .frame(minWidth: fills ? 0 : nil, maxWidth: fills ? .infinity : nil, minHeight: fills ? 0 : nil, maxHeight: fills ? .infinity : nil)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        }
        .task(id: destination) {
            image = nil
            failed = false
            if let scope, let deviceId = scope.deviceId {
                await loadRemote(deviceId: deviceId, root: scope.root)
                return
            }
            guard let url = Self.file(destination, root: scope?.root) else { failed = true; return }
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate?.timeIntervalSince1970 ?? 0
            let key = "\(url.path)#\(modified)" as NSString
            if let hit = Self.cache.object(forKey: key) { image = hit; return }
            guard let decoded = await Task.detached(priority: .userInitiated, operation: { AnimatedPicture.decode(url) ?? ZoomableImage.decode(url) }).value else { failed = true; return }
            Self.cache.setObject(decoded, forKey: key, cost: max(AnimatedPicture.cost(decoded), (decoded.cgImage?.bytesPerRow ?? 0) * (decoded.cgImage?.height ?? 0)))
            image = decoded
        }
        .fullScreenCover(isPresented: $viewing) {
            if let image { ImageViewer(image: image, name: name, original: original) }
        }
    }

    /// The picture's file as it is on disk, for the viewer to share; a remote session's stays there.
    private var original: (() async -> Data?)? {
        guard scope?.deviceId == nil else { return nil }
        let destination = destination, root = scope?.root
        return { await Task.detached { Self.file(destination, root: root).flatMap { try? Data(contentsOf: $0) } }.value }
    }

    /// A remote session's picture is on its computer: read from there once, then kept like the rest.
    private func loadRemote(deviceId: String, root: String?) async {
        guard let reference = RemoteFileLinks.reference(destination: destination) else { failed = true; return }
        let key = "remote:\(deviceId):\(root ?? ""):\(reference.path)" as NSString
        if let hit = Self.cache.object(forKey: key) { image = hit; return }
        guard let data = try? await RemoteFile.device(deviceId: deviceId, root: root, path: reference.path).data(),
              let decoded = await Task.detached(priority: .userInitiated, operation: { AnimatedPicture.picture(data) }).value else {
            failed = true
            return
        }
        Self.cache.setObject(decoded, forKey: key, cost: max(AnimatedPicture.cost(decoded), (decoded.cgImage?.bytesPerRow ?? 0) * (decoded.cgImage?.height ?? 0)))
        image = decoded
    }

    /// Where `destination` is on disk, if it is there. The model writes paths as they are
    /// or percent-encoded, so both readings are tried.
    static func file(_ destination: String, root: String?) -> URL? {
        var path = destination
        if path.lowercased().hasPrefix("file://") { path = String(path.dropFirst(7)) }
        for candidate in [path, path.removingPercentEncoding ?? path] {
            let engine: String
            if candidate.hasPrefix("/") { engine = candidate }
            else if candidate == "~" || candidate.hasPrefix("~/") { engine = EnginePaths.home + candidate.dropFirst() }
            else if let root { engine = (root as NSString).appendingPathComponent(candidate) }
            else { continue }
            let url = EnginePaths.real(engine).standardizedFileURL
            if FileManager.default.fileExists(atPath: url.path) { return url }
        }
        return nil
    }
}

/// One attachment image, filled into `size`; 「图片加载失败，轻点重试」 on failure.
struct AttachmentThumb: View {
    let attachment: Attachment
    let size: CGSize
    /// The viewer shares it with 「AI生成」 drawn on (`ImageViewer.stamps`).
    var stamps = false
    @Environment(\.sessionModel) private var model
    @State private var image: UIImage?
    @State private var failed = false
    @State private var attempt = 0
    @State private var viewing = false

    var body: some View {
        Group {
            if let image {
                Button { viewing = true } label: {
                    Picture(image: image)
                        .frame(width: size.width, height: size.height)
                        .clipped()
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(attachment.name ?? String(localized: "图片")))
                .accessibilityHint("查看大图")
            } else if failed {
                Button { failed = false; attempt += 1 } label: {
                    VStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle")
                        if size.width > 100 { Text("图片加载失败，轻点重试").font(.caption) }
                    }
                    .foregroundStyle(Palette.secondary)
                    .frame(width: size.width, height: size.height)
                    .background(Palette.field)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("图片加载失败，轻点重试")
            } else if let preview = attachment.attachmentId.flatMap({ model?.preview($0) }) {
                // Just sent: the picture as it was picked, until the stored copy is read.
                Image(uiImage: preview).resizable().scaledToFill()
                    .frame(width: size.width, height: size.height)
                    .clipped()
            } else {
                Palette.field.overlay(ProgressView()).frame(width: size.width, height: size.height)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: size.width > 100 ? 16 : 10, style: .continuous))
        .task(id: attempt) {
            guard image == nil, let id = attachment.attachmentId, let model else { return }
            if let cached = model.cachedImage(id) { image = cached; return }
            if let loaded = await model.image(attachment) { image = loaded } else { failed = true }
        }
        .fullScreenCover(isPresented: $viewing) {
            if let image { ImageViewer(image: image, name: attachment.name, original: model.map { model in { await model.original(attachment) } }, stamps: stamps) }
        }
    }
}

/// Full-screen image: pinch or double-tap to zoom, drag to pan, share or close. Opened from a
/// conversation, 标注 draws on it and puts the marked copy into that conversation's draft;
/// opened from the draft itself, the marked copy takes the picture's place there (`mark`).
struct ImageViewer: View {
    let image: UIImage
    var name: String?
    /// Reads the picture's original bytes, so 分享 hands over the file as it is: decoding and
    /// encoding again would drop what is written in it, a generated picture's AI label among it.
    var original: (() async -> Data?)?
    /// The original already in a file of its own (a picture in the draft): 分享 hands it over as it is.
    var file: URL?
    /// Where the marked copy goes instead of being added to the draft; returns the refusal to show.
    var mark: ((UIImage) -> String?)?
    /// A generated picture that goes out with 「AI生成」 drawn on it (`AIMark.stamped`) instead of as it is.
    var stamps = false
    @State private var originalFile: URL?
    @Environment(\.dismiss) private var dismiss
    /// The conversation the picture is in; nil where there is no draft to add to.
    @Environment(\.sessionModel) private var model
    @Environment(\.dshAppModel) private var app: AppModel?
    @State private var marking = false
    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            Picture(image: image, contentMode: .fit)
                .scaleEffect(scale)
                .offset(offset)
                .gesture(
                    MagnificationGesture()
                        .onChanged { value in scale = max(1, min(6, lastScale * value)) }
                        .onEnded { _ in
                            lastScale = scale
                            if scale == 1 { withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { offset = .zero }; lastOffset = .zero }
                        }
                        .simultaneously(with: DragGesture()
                            .onChanged { value in
                                // At 1x a downward drag closes, as the system photo viewer does.
                                if scale > 1 {
                                    offset = CGSize(width: lastOffset.width + value.translation.width, height: lastOffset.height + value.translation.height)
                                } else {
                                    offset = CGSize(width: 0, height: max(0, value.translation.height))
                                }
                            }
                            .onEnded { value in
                                if scale <= 1 {
                                    if value.translation.height > 120 { dismiss() } else { withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { offset = .zero } }
                                } else {
                                    lastOffset = offset
                                }
                            })
                )
                .onTapGesture(count: 2) {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                        if scale > 1 { scale = 1; offset = .zero } else { scale = 2.5 }
                    }
                    lastScale = scale
                    lastOffset = offset
                }
                .accessibilityLabel(Text(name ?? String(localized: "图片")))
        }
        .overlay(alignment: .top) {
            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.body.weight(.semibold)).frame(width: 44, height: 44)
                }
                .accessibilityLabel("关闭")
                Spacer()
                ShareButton({ [shared()] }) {
                    Image(systemName: "square.and.arrow.up").font(.body.weight(.semibold)).frame(width: 44, height: 44)
                }
                .accessibilityLabel("分享")
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
        }
        .overlay(alignment: .bottom) {
            if model != nil || mark != nil {
                Button { marking = true } label: {
                    Label("标注", systemImage: "pencil.tip.crop.circle")
                        .font(.body.weight(.semibold))
                        .padding(.horizontal, 20)
                        .frame(minHeight: 44)
                        .background(.ultraThinMaterial, in: Capsule())
                }
                .foregroundStyle(.white)
                .environment(\.colorScheme, .dark)
                .padding(.bottom, 12)
            }
        }
        .statusBarHidden()
        .task {
            if let file { originalFile = file; return }
            if !stamps, let original, let data = await original() { originalFile = OriginalPicture.file(data, named: name) }
        }
        .fullScreenCover(isPresented: $marking) {
            MarkupCanvas(picture: image.still) { marked in
                let refusal: String? = if let mark { mark(marked) } else { model?.composer.addImage(marked, name: String(localized: "标注") + ".jpg") }
                if let refusal { app?.showToast(refusal) }
                // Back to the conversation, where the marked copy now waits in the draft.
                DispatchQueue.main.async { dismiss() }
            }
        }
    }
}

extension ImageViewer {
    /// What 分享 hands over (saving and copying are in the same sheet): the original file, or a
    /// stamped copy with the AI label in its metadata too.
    fileprivate func shared() -> SharedImage {
        let title = name ?? String(localized: "图片")
        guard stamps else { return SharedImage(image.still, title: title, file: originalFile) }
        let stamped = AIMark.stamped(image.still)
        return SharedImage(stamped, title: title, file: AIMark.png(stamped).flatMap { OriginalPicture.file($0, named: name) })
    }
}

/// A picture's original bytes in a file of their own for the share sheet, named as the viewer
/// shows it, with the extension its format calls for. Nil when ImageIO does not know the bytes.
enum OriginalPicture {
    static func file(_ data: Data, named name: String?) -> URL? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let type = CGImageSourceGetType(source).flatMap({ UTType($0 as String) }),
              let ext = type.preferredFilenameExtension else { return nil }
        var base = ((name ?? "") as NSString).deletingPathExtension
            .replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        if base.isEmpty { base = String(localized: "图片") }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("shared-pictures/\(UUID().uuidString)", isDirectory: true)
        let url = folder.appendingPathComponent(base).appendingPathExtension(ext)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: url)
            return url
        } catch {
            return nil
        }
    }
}
