import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit

/// The share poster's QR code: this edition's App Store page (`AppLinks.appStore`), black modules on
/// transparent, no quiet zone (the poster leaves its own margin), level M, 16 px a module.
enum ShareQRCode {
    static let image = make(AppLinks.appStore.absoluteString)

    static func make(_ link: String) -> UIImage {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(link.utf8)
        filter.correctionLevel = "M"
        guard let code = filter.outputImage else { return UIImage() }
        // The generator pads one module on each side; cut it, then scale without smoothing.
        let modules = code.extent.insetBy(dx: 1, dy: 1)
        let mask = code.cropped(to: modules)
            .transformed(by: CGAffineTransform(translationX: -modules.minX, y: -modules.minY))
            .samplingNearest()
            .transformed(by: CGAffineTransform(scaleX: 16, y: 16))
        // Dark modules opaque, light ones clear.
        let black = CIImage(color: .black).cropped(to: mask.extent)
        let clear = CIImage(color: .clear).cropped(to: mask.extent)
        let alpha = mask.applyingFilter("CIColorInvert").applyingFilter("CIMaskToAlpha")
        let image = black.applyingFilter("CIBlendWithAlphaMask", parameters: [kCIInputBackgroundImageKey: clear, kCIInputMaskImageKey: alpha])
        guard let cgImage = CIContext().createCGImage(image, from: image.extent, format: .RGBA8,
                                                      colorSpace: CGColorSpace(name: CGColorSpace.sRGB)) else { return UIImage() }
        return UIImage(cgImage: cgImage)
    }
}
