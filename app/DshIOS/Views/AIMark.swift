import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// The words that say content was written by AI, as under a conversation's title
/// (`AIContentLabel`), where something AI made leaves the app as a picture or a file: drawn on the
/// picture (`AIPictureMark`, the foot of 「分享为图片」, `stamped`) and in its metadata (`png`), a
/// ZIP's small file of its own (`label(zip:)`), an exported Bot's `notice`. Text copied, shared or
/// saved as Markdown goes as it was written, with nothing added.
enum AIMark {
    /// The labels follow the mainland's rules on labelling AI content; the global edition carries none
    /// of them, on screen or on what leaves the app.
    static var applies: Bool { Edition.isMainland }

    static var words: String { String(localized: "内容由 AI 生成") }

    /// The longer line under the name at the foot of 「分享为图片」, as chat apps word it.
    static var footnote: String { String(localized: "内容由 AI 生成，不能完全保障真实") }

    /// The words' point size on a generated picture whose shorter side is `side` (`stamped`):
    /// Chinese glyphs stand about 0.87 of the size, so this keeps them at least 5% of that side.
    static func pictureSize(shorterSide side: CGFloat) -> CGFloat {
        (side * 0.06).rounded(.up)
    }

    /// A ZIP going out: a small file beside what is in it, named with the words and holding them.
    /// False, leaving it as it was, when it is not a ZIP `ZipAppend` can add to, or in the global edition.
    @discardableResult
    static func label(zip url: URL) -> Bool {
        guard applies else { return false }
        return ZipAppend.add(words + ".txt", contents: Data((words + "\n").utf8), to: url)
    }

    /// A picture the app drew (a conversation's long picture, a chart) as a PNG whose metadata
    /// says it was made by AI and by whom: an XMP property `TC260:AIGC` holding
    /// `{"AIGC":{"Label":"1","ContentProducer":…}}`, the field tools that read such labels look for.
    /// A plain PNG in the global edition. Nil when it cannot be encoded.
    static func png(_ image: UIImage) -> Data? {
        guard applies, let picture = image.cgImage else { return image.pngData() }
        let metadata = CGImageMetadataCreateMutable()
        guard CGImageMetadataRegisterNamespaceForPrefix(metadata, "http://www.tc260.org.cn/ns/AIGC/1.0/" as CFString, "TC260" as CFString, nil),
              CGImageMetadataSetValueWithPath(metadata, nil, "TC260:AIGC" as CFString, field(id: UUID().uuidString) as CFString)
        else { return image.pngData() }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImageAndMetadata(destination, picture, metadata, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    /// A generated picture leaving the mainland edition, with 「AI生成」 drawn in its bottom-right
    /// corner, for the services that put no visible mark on their pictures (`ImageGenCard.stamps`).
    /// The words stand at least 5% of the shorter side. They are Chinese in every language the app
    /// is in, as the mark is read there.
    static func stamped(_ image: UIImage) -> UIImage {
        let pixels = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        let side = min(pixels.width, pixels.height)
        let font = UIFont.systemFont(ofSize: pictureSize(shorterSide: side), weight: .semibold)
        let words = "AI生成" as NSString
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.white]
        let text = words.size(withAttributes: attributes)
        let padding = CGSize(width: font.pointSize * 0.45, height: font.pointSize * 0.15)
        let margin = (side * 0.03).rounded()
        let band = CGRect(x: pixels.width - margin - text.width - padding.width * 2,
                          y: pixels.height - margin - text.height - padding.height * 2,
                          width: text.width + padding.width * 2, height: text.height + padding.height * 2)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: pixels, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: pixels))
            UIColor.black.withAlphaComponent(0.45).setFill()
            UIBezierPath(roundedRect: band, cornerRadius: band.height / 2).fill()
            words.draw(at: CGPoint(x: band.minX + padding.width, y: band.minY + padding.height), withAttributes: attributes)
        }
    }

    /// The field's value for one picture. The app both makes and hands on the picture: written
    /// here for the first time, the propagator and its id are the producer and its id, as the
    /// labelling standard asks of a first write.
    static func field(id: String) -> String {
        let who = quoted(producer), id = quoted(id)
        return #"{"AIGC":{"Label":"1","ContentProducer":"\#(who)","ProduceID":"\#(id)","ReservedCode1":"","ContentPropagator":"\#(who)","PropagateID":"\#(id)","ReservedCode2":""}}"#
    }

    /// Who made it: the service's code, which release builds carry (`FishPocketContentProducer`
    /// in Info.plist, from `FISH_POCKET_CONTENT_PRODUCER`); builds without one name the app.
    static var producer: String {
        let code = (Bundle.main.object(forInfoDictionaryKey: "FishPocketContentProducer") as? String)?
            .trimmingCharacters(in: .whitespaces) ?? ""
        return code.isEmpty || code.hasPrefix("$(") ? "Fish Pocket" : code
    }

    private static func quoted(_ value: String) -> String {
        value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }
}

/// The AI label in a corner of a picture the app drew (a chart): small grey words, as the
/// picture's other notes. A language whose words run long wraps them rather than shrinking them.
/// Nothing in the global edition.
struct AIPictureMark: View {
    var body: some View {
        if AIMark.applies {
            Text(AIMark.words)
                .font(.caption)
                .foregroundStyle(Palette.faint)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
