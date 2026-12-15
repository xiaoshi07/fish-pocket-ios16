import Foundation

extension NameCheck {
    /// The app's own: asks the Fish Pocket service with this device's runtime key, in the mainland
    /// edition only. Kept in Application Support, not UserDefaults (writing it redraws every view).
    static let shared = NameCheck(file: URL.applicationSupportDirectory.appending(path: "name-checks.json")) { items, scene in
        guard Edition.isMainland, let base = FishPocketAPI.baseURL, let key = runtimeKey else { return .unavailable }
        do {
            let body: JSON = ["scene": .string(scene.rawValue), "items": .array(items.map { ["kind": .string($0.kind.rawValue), "text": .string($0.text)] })]
            let reply = try await FishPocketHTTP(base: base).send("POST", "v1/texts/check", body: body, bearer: key, timeout: 3)
            return answer(reply, asked: items)
        } catch {
            return .failed
        }
    }

    /// `{ok, refused}`: the kinds turned down. An answer without `refused` names them all when not ok.
    static func answer(_ reply: JSON, asked items: [Item]) -> Answer {
        guard let ok = reply["ok"].bool else { return .failed }
        if case .array(let refused) = reply["refused"] {
            return .refused(Set(refused.compactMap { $0.string.flatMap(Kind.init(rawValue:)) }))
        }
        return .refused(ok ? [] : Set(items.map(\.kind)))
    }

    /// Debug builds take `-dshNameCheckKey <key>` in place of a signed-in account's, to try the check
    /// against a stand-in service on this Mac.
    private static var runtimeKey: String? {
        #if DEBUG
        if let key = UserDefaults.standard.string(forKey: "dshNameCheckKey") { return key }
        #endif
        return FishPocketAccount.storedRuntimeKey
    }
}
