import SwiftUI

/// What dsh-image-gen's tools made, under their row in the conversation: the pictures at full
/// size (tap for the viewer, which saves, shares and marks them up; no line on who made them,
/// a report still carries it), a placeholder while they are being made, and, when it failed,
/// why, with
/// the way to the settings that fix it. The row above still opens the call's details.
struct ImageGenCard: View {
    let call: ToolCall
    let live: Bool
    @EnvironmentObject private var app: AppModel
    @Environment(\.sessionModel) private var session

    static let tools: Set<String> = ["generate_image", "generate_images", "edit_image"]
    static func handles(_ call: ToolCall) -> Bool { tools.contains(call.displayName) }

    /// Two to a row, small enough for the narrowest conversation column.
    private static let tile = CGSize(width: 140, height: 140)

    private var batch: Bool { call.displayName == "generate_images" }
    private var expected: Int { batch ? max(1, call.arguments["prompts"].array.count) : 1 }

    var body: some View {
        if !call.finished {
            // A call a finished turn never answered shows nothing here: its row says it stopped.
            if live { placeholder }
        } else if call.isError {
            if call.errorCode != "interrupted" { failure(call.result ?? "") }
        } else {
            results
        }
    }

    // MARK: Making

    private var placeholder: some View {
        VStack(alignment: .leading, spacing: 6) {
            if expected == 1 {
                Palette.field
                    .frame(width: placeholderSize.width, height: placeholderSize.height)
                    .overlay { making }
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            } else {
                tiles(count: expected) { _ in Palette.field.overlay { ProgressView() } }
                Text("正在生成 \(expected) 张图片…").font(.footnote).foregroundStyle(Palette.secondary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(call.displayName == "edit_image" ? "正在编辑图片" : "正在生成图片"))
    }

    private var making: some View {
        VStack(spacing: 8) {
            ProgressView()
            Text(call.displayName == "edit_image" ? "正在编辑图片…" : "正在生成图片…")
                .font(.footnote)
                .foregroundStyle(Palette.secondary)
        }
    }

    /// The asked-for shape, so the picture lands where its placeholder was.
    private var placeholderSize: CGSize {
        if let ratio = call.arguments["aspect_ratio"].string ?? call.arguments["size"].string {
            let parts = ratio.split(whereSeparator: { $0 == ":" || $0 == "x" }).compactMap { Double($0) }
            if parts.count == 2, parts[0] > 0, parts[1] > 0 { return ImageGroup.singleSize(CGSize(width: parts[0], height: parts[1])) }
        }
        return ImageGroup.singleSize(CGSize(width: 1, height: 1))
    }

    // MARK: Made

    @ViewBuilder
    private var results: some View {
        let images = call.resultImages.filter { $0.attachmentId != nil }
        VStack(alignment: .leading, spacing: 6) {
            if images.count == 1, let only = images.first {
                AttachmentThumb(attachment: only, size: ImageGroup.singleSize(only), stamps: stamps(0))
                    .modifier(ReportMenu(subject: { await subject(only, index: 0) }))
            } else if !images.isEmpty {
                tiles(count: images.count) { index in
                    AttachmentThumb(attachment: images[index], size: Self.tile, stamps: stamps(index))
                        .modifier(ReportMenu(subject: { await subject(images[index], index: index) }))
                }
            } else if call.meta["kind"].string == "dsh-image-gen-svg" {
                Label(call.meta["savedTo"].string.map { String(localized: "SVG 矢量图已保存到 \($0)") } ?? String(localized: "SVG 矢量图在调用详情里"), systemImage: "square.on.circle")
                    .font(.footnote)
                    .foregroundStyle(Palette.secondary)
            }
            ForEach(Array(failures.enumerated()), id: \.offset) { _, line in
                Label(line, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(Palette.secondary)
                    .lineLimit(3)
            }
        }
    }

    /// 「Google Gemini」: the first image's maker, as the plugin records it, for a report.
    /// An OpenAI-compatible channel goes by its own name (「Fish Pocket 账号（Seedream）」).
    private var maker: String? {
        let meta = batch ? call.meta["images"][0] : call.meta
        guard let raw = meta["provider"].string else { return nil }
        return raw == ImageGenProvider.openaiCompat.rawValue && meta["channel"].string != nil
            ? ImageGenChannel.title(of: meta["channel"].string ?? "", in: app.settings.namespace(ImageGenModel.namespace)?["value"] ?? .null)
            : ImageGenProvider(rawValue: raw)?.title ?? raw
    }

    /// 「Google Gemini · gemini-3.1-flash-image」: the maker and its model, for a report only.
    private var madeBy: String? {
        guard let maker else { return nil }
        let model = (batch ? call.meta["images"][0] : call.meta)["model"].string ?? ""
        return model.isEmpty ? maker : "\(maker) · \(model)"
    }

    /// Whether the `index`th picture leaves the mainland edition with 「AI生成」 drawn on it: all do
    /// but those whose maker puts a visible mark on them itself. Seedream on the user's own key is
    /// asked for its mark (`Edition.settleImageWatermark`) unless the setting was turned off since
    /// elsewhere, the Fish Pocket channel always has it, and Zhipu marks its pictures unless asked
    /// not to, which the plugin never does. A picture whose maker is not recorded is stamped too.
    private func stamps(_ index: Int) -> Bool {
        guard Edition.isMainland else { return false }
        let meta = batch ? call.meta["images"][index] : call.meta
        switch meta["provider"].string {
        case ImageGenProvider.seedream.rawValue:
            return app.settings.namespace(ImageGenModel.namespace)?["value"]["seedreamWatermark"].bool == false
        case ImageGenProvider.zhipu.rawValue: return false
        case ImageGenProvider.openaiCompat.rawValue: return meta["channel"].string != FishPocketImageGen.channelID
        default: return true
        }
    }

    /// A picture to report: the picture, the prompt it was made from and what made it.
    private func subject(_ attachment: Attachment, index: Int) async -> ContentReports.Subject? {
        guard let id = attachment.attachmentId, let session else { return nil }
        var image = session.cachedImage(id)
        if image == nil { image = await session.image(attachment) }
        guard let image else { return nil }
        let prompts = call.arguments["prompts"].array.compactMap { $0.string ?? $0["prompt"].string }
        let prompt = batch
            ? (prompts.count == call.resultImages.count && index < prompts.count ? prompts[index] : prompts.joined(separator: "\n"))
            : call.arguments["prompt"].string ?? call.arguments["instruction"].string ?? ""
        return ContentReports.Subject(kind: .image, text: prompt, image: image, model: madeBy)
    }

    /// A batch reports the prompts that failed, one line each after its first.
    private var failures: [String] {
        guard batch, let text = call.result else { return [] }
        return text.split(separator: "\n").map(String.init).compactMap { line in
            guard let range = line.range(of: " — failed: ") else { return nil }
            return String(localized: "「\(String(line[..<range.lowerBound]))」没有生成：\(String(line[range.upperBound...]))")
        }
    }

    private func tiles<Tile: View>(count: Int, @ViewBuilder tile: @escaping (Int) -> Tile) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(stride(from: 0, to: count, by: 2)), id: \.self) { start in
                HStack(spacing: 6) {
                    ForEach(start..<min(start + 2, count), id: \.self) { index in
                        tile(index)
                            .frame(width: Self.tile.width, height: Self.tile.height)
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                }
            }
        }
    }

    // MARK: Failed

    private func failure(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(call.displayName == "edit_image" ? "图片没有编辑成功" : "图片没有生成成功", systemImage: "exclamationmark.triangle")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Palette.ink)
            if !message.isEmpty {
                Text(message.trimmingCharacters(in: .whitespacesAndNewlines))
                    .font(.footnote)
                    .foregroundStyle(Palette.secondary)
                    .lineLimit(4)
            }
            Button("生图设置") { app.requestCredentials(.imageGen) }
                .buttonStyle(.capsule(.outline, height: 36, fill: false))
        }
        .padding(14)
        .frame(maxWidth: 320, alignment: .leading)
        .background(Palette.field, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

/// 举报 on a long press of a made picture, where reporting is offered (no menu at all elsewhere).
private struct ReportMenu: ViewModifier {
    let subject: () async -> ContentReports.Subject?

    func body(content: Content) -> some View {
        if ContentReports.shared.available {
            content.contextMenu { ContentReportButton(subject: subject) }
        } else {
            content
        }
    }
}
