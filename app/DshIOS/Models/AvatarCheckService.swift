import Foundation
import UIKit

extension AvatarCheck {
    /// The app's own: asks the Fish Pocket service with this device's runtime key, in the mainland
    /// edition only. Kept in Application Support, not UserDefaults (writing it redraws every view).
    static let shared = AvatarCheck(file: URL.applicationSupportDirectory.appending(path: "avatar-checks.json")) { kind, picture, scene in
        guard Edition.isMainland, let base = FishPocketAPI.baseURL, let key = FishPocketAccount.storedRuntimeKey,
              let image = await upload(picture) else { return .unavailable }
        do {
            let body: JSON = ["kind": .string(kind.rawValue), "image": .string(image), "scene": .string(scene.rawValue)]
            let reply = try await FishPocketHTTP(base: base).send("POST", "v1/avatars/check", body: body, bearer: key, timeout: 3)
            guard let ok = reply["ok"].bool else { return .failed }
            return !ok && reply["limited"].bool == true ? .limited : .usable(ok)
        } catch {
            return .failed
        }
    }

    /// The picture as sent: a JPEG at most 512 pixels on its long side, base64 without the `data:` prefix.
    nonisolated static func upload(_ picture: String) async -> String? {
        guard let comma = picture.firstIndex(of: ","),
              let data = Data(base64Encoded: String(picture[picture.index(after: comma)...])),
              let image = UIImage(data: data), image.size.width > 0, image.size.height > 0 else { return nil }
        let side: CGFloat = 512
        let size = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        let scale = min(1, side / max(size.width, size.height))
        let target = CGSize(width: max(1, (size.width * scale).rounded()), height: max(1, (size.height * scale).rounded()))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let jpeg = UIGraphicsImageRenderer(size: target, format: format).jpegData(withCompressionQuality: 0.85) { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: target))
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        return jpeg.base64EncodedString()
    }

    /// Before a photo becomes a Bot's or a group's picture: signed in first (mainland edition), then
    /// checked. A photo the service turns down, or asks to wait with, is said so and not used.
    @MainActor static func approve(_ picture: String, kind: Kind, scene: ReviewScene, app: AppModel) async -> Bool {
        guard await FishPocketGate.signedIn(app, for: .avatar) else { return false }
        let refusal: String
        switch await shared.decide(picture, kind: kind, scene: scene) {
        case .usable(true), .unknown: return true
        case .usable(false): refusal = String(localized: "这张图片不能用，换一张吧")
        case .tooMany: refusal = String(localized: "操作太频繁，请稍后再试。")
        }
        Haptics.warning()
        app.showToast(refusal, tone: .warning)
        return false
    }
}
