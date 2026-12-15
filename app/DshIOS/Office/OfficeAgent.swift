import CoreGraphics
import Foundation

/// `office.pdf`：引擎的 Office 服务（`engine/plugins/office-kit-ios`）把 Word、Excel、PowerPoint
/// 文件交给系统自带的文档预览画成 PDF（`OfficeRenderer`）。`caps_office.m` 只是转发壳，路径已经
/// 换成真实路径；参数的含义见引擎那边的 `convertWithSystem`。出错时回 `代码: 说明`，代码是 DSH
/// Office 服务的错误码，引擎照它分类。
@objc final class OfficeAgent: NSObject, DshOfficeProviding {
    @objc static let shared = OfficeAgent()

    private override init() { super.init() }

    /// 启动时登记，在引擎起来之前。
    @objc static func install() {
        DshOfficeSetProvider(shared)
    }

    func performOfficeOperation(_ op: String, arguments args: [String: Any],
                                completion done: @escaping ([String: Any]?, String?) -> Void) {
        Task { @MainActor in
            do {
                guard let input = args["input"] as? String, let output = args["output"] as? String,
                      let kind = (args["kind"] as? String).flatMap(OfficeRenderer.Kind.init(rawValue:)) else {
                    throw OfficeRenderer.Failure(code: "invalid-request", message: "office.pdf needs input, output and kind")
                }
                done(try await OfficeRenderer.render(input: URL(fileURLWithPath: input), output: URL(fileURLWithPath: output),
                                                     options: Self.options(kind, args)), nil)
            } catch let failure as OfficeRenderer.Failure {
                done(nil, "\(failure.code): \(failure.message)")
            } catch {
                done(nil, "failed: \(error.localizedDescription)")
            }
        }
    }

    private static func options(_ kind: OfficeRenderer.Kind, _ args: [String: Any]) -> OfficeRenderer.Options {
        func number(_ value: Any?, _ key: String) -> Double? { ((value as? [String: Any])?[key] as? NSNumber)?.doubleValue }
        var options = OfficeRenderer.Options(kind: kind)
        if let width = number(args["pageSize"], "width"), let height = number(args["pageSize"], "height"), width > 0, height > 0 {
            options.pageSize = CGSize(width: width, height: height)
        }
        if let size = (args["fontSize"] as? NSNumber)?.doubleValue, size > 0 { options.fontSize = size }
        options.sheet = args["sheet"] as? String
        if let top = number(args["cells"], "top"), let left = number(args["cells"], "left"),
           let bottom = number(args["cells"], "bottom"), let right = number(args["cells"], "right") {
            options.cells = .init(top: Int(top), left: Int(left), bottom: Int(bottom), right: Int(right))
        }
        if let dpi = number(args["tile"], "dpi"), let side = number(args["tile"], "maxDimension"),
           let pixels = number(args["tile"], "maxPixels") {
            options.tile = .init(dpi: dpi, maxDimension: Int(side), maxPixels: Int(pixels))
        }
        return options
    }
}
