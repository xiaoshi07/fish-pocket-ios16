import SwiftUI

/// iOS 16 兼容：SwiftUI `Path.union/subtracting` 是 iOS 17 API；iOS 16 可用 CoreGraphics
/// `CGPath` 的布尔运算（iOS 16.0+）做同样的事。
extension Path {
    func dshUnion(_ other: Path) -> Path {
        var result = self
        result.cgPath = cgPath.union(other.cgPath, using: .winding)
        return result
    }

    func dshSubtracting(_ other: Path) -> Path {
        var result = self
        result.cgPath = cgPath.subtracting(other.cgPath, using: .winding)
        return result
    }
}

extension GeometryProxy {
    /// iOS 17 `bounds(of: .scrollView)` 的兼容封装：iOS 16 返回 nil。
    var dshScrollViewBounds: CGRect? {
        if #available(iOS 17.0, *) { return bounds(of: .scrollView) }
        return nil
    }
}
