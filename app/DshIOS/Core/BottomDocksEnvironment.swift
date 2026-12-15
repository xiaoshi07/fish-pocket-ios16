import SwiftUI

/// iOS 16 兼容：可选的 BottomDocks 环境值（原 @Environment(BottomDocks.self) 的可选形式是 iOS 17 API）。
private struct DshBottomDocksKey: EnvironmentKey {
    static let defaultValue: BottomDocks? = nil
}

extension EnvironmentValues {
    var dshBottomDocks: BottomDocks? {
        get { self[DshBottomDocksKey.self] }
        set { self[DshBottomDocksKey.self] = newValue }
    }
}

extension View {
    /// 同时注入 EnvironmentObject 与可选环境键。
    @ViewBuilder
    func dshBottomDocksEnvironment(_ docks: BottomDocks?) -> some View {
        if let docks {
            self.environmentObject(docks).environment(\.dshBottomDocks, docks)
        } else {
            self
        }
    }
}
