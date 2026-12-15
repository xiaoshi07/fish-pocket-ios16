import Foundation
import UIKit

/// `miniapp.*`：Agent 用 `mini-app` 命令（`engine/runtime/mini-app.mjs`）看哪个 Mini App 固定在
/// Tab 栏、固定一个、取消固定，和用户在应用菜单里点「固定到 Tab 栏」是同一件事（`MiniAppPin`）。
/// 已经固定了别的时不替换，除非命令带 `--replace`：什么时候换由用户说，skill 里写明了。
/// `caps_miniapp.m` 只是转发壳。
@objc final class MiniAppPinAgent: NSObject, DshMiniAppProviding {
    @objc static let shared = MiniAppPinAgent()

    private override init() { super.init() }

    /// 启动时登记，和桌宠挨着，在引擎起来之前。
    @objc static func install() {
        DshMiniAppSetProvider(shared)
    }

    func performMiniAppOperation(_ op: String, arguments args: [String: Any],
                                 completion done: @escaping ([String: Any]?, String?) -> Void) {
        Task { @MainActor in
            do {
                done(try Self.perform(op, args), nil)
            } catch let error as Failure {
                done(nil, error.message)
            } catch {
                done(nil, error.localizedDescription)
            }
        }
    }

    private struct Failure: Error {
        let message: String
        init(_ message: String) { self.message = message }
    }

    /// 固定的应用在哪：每台设备都是 Tab 栏。
    private static let place = "tabBar"

    private static func entry(_ app: MiniApp) -> [String: Any] { ["id": app.id, "name": app.name] }

    /// Tab 栏上显示的是什么，告诉 Agent：`icon.svg` 画的 Tab 图标（`own`）；默认图标（`default`，
    /// 没画 `.tab` 的样子）；图标等内容审核时的默认图标（`review`，要先登录账号时是 `sign-in`）；
    /// 审核没通过（`refused`）。
    private static func tabMark(_ app: MiniApp) -> String {
        switch app.iconReview {
        case .refused: return "refused"
        case .waiting: return FishPocketAccount.storedRuntimeKey == nil ? "sign-in" : "review"
        case .clear: return app.tabArt == nil ? "default" : "own"
        }
    }

    @MainActor
    private static func perform(_ op: String, _ args: [String: Any]) throws -> [String: Any] {
        let pin = MiniAppPin.shared
        pin.reload()
        switch op {
        case "pinned":
            var result: [String: Any] = ["place": place]
            if let app = pin.app { result["pinned"] = entry(app) }
            return result
        case "pin":
            let id = (args["id"] as? String ?? "").trimmingCharacters(in: .whitespaces)
            guard let app = MiniAppStore.shared.app(id) else {
                throw Failure("~/apps/\(id) is not a Mini App: there is no such folder, or it has no App.jsx or index.html")
            }
            if pin.isPinned(app.id) { return ["already": true, "app": entry(app), "place": place] }
            let other = pin.app
            if let other, args["replace"] as? Bool != true {
                throw Failure("\(other.id) (\"\(other.name)\") is pinned already, and only one can be. Nothing was changed. Ask the user whether to put \(app.id) in its place; if they say so, run mini-app pin \(app.id) --replace.")
            }
            // As when the person pins it: an icon that waits for the review asks for the account.
            pin.pin(app, asking: UIApplication.shared.applicationState == .active ? MiniAppPresenter.model : nil)
            MiniAppStore.shared.refresh()
            var result: [String: Any] = ["app": entry(app), "place": place, "tab": tabMark(app)]
            if let other { result["replaced"] = entry(other) }
            return result
        case "unpin":
            var result: [String: Any] = ["place": place]
            if let app = pin.app {
                result["unpinned"] = entry(app)
                pin.unpin()
            }
            return result
        default:
            throw Failure("unknown operation \(op)")
        }
    }
}
