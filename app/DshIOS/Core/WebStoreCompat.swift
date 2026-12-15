import WebKit

extension WKWebsiteDataStore {
    /// iOS 17 的按标识数据仓；iOS 16 退回 nonPersistent（与默认仓隔离，但重启后登录态不保留）。
    static func dshStore(forIdentifier id: UUID) -> WKWebsiteDataStore {
        if #available(iOS 17.0, *) { return WKWebsiteDataStore(forIdentifier: id) }
        return .nonPersistent()
    }

    static func dshRemove(forIdentifier id: UUID) async {
        if #available(iOS 17.0, *) { try? await WKWebsiteDataStore.remove(forIdentifier: id) }
    }
}
