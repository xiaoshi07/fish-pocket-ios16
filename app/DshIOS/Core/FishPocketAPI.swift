import Foundation
import Security

/// The Fish Pocket service: an account with credits that pays for DeepSeek models,
/// next to signing in to DeepSeek and adding an API key.
///
/// The service is a separate, closed-source backend. This app only talks to its
/// public HTTP API: account calls carry the user's session, and the engine's
/// `fish-pocket` model route carries a per-device runtime key that can only spend
/// credits. Without `FishPocketAPIURL` in Info.plist (forks, local builds) the
/// whole feature stays hidden.
enum FishPocketAPI {
    static let baseURL: URL? = {
        guard let raw = Bundle.main.object(forInfoDictionaryKey: "FishPocketAPIURL") as? String,
              !raw.trimmingCharacters(in: .whitespaces).isEmpty,
              let url = URL(string: raw.trimmingCharacters(in: .whitespaces)),
              url.scheme == "https" else { return nil }
        return url
    }()

    static var available: Bool { baseURL != nil }

    /// The engine credential the `fish-pocket` route reads (engine/plugins/fish-pocket).
    static let runtimeKeyRef = "FISH_POCKET_RUNTIME_KEY"
    /// The engine's model route id.
    static let provider = "fish-pocket"

    /// Which app is asking, named on every call to the service: the two editions of this app have
    /// their own bundle IDs and share the service. It files each call under the app that made it
    /// (a runtime key under the app that asked for it) and answers the product list with that app's
    /// own App Store product IDs. The signed bundle, which is what StoreKit sells for.
    static let clientBundleHeader = "x-client-bundle"
    static let clientBundle = Bundle.main.bundleIdentifier ?? ""

    /// Which version of the app is asking, beside the bundle: a runtime key keeps the version it was
    /// issued to, and the service may treat keys of newer versions differently (asking for a phone
    /// number first). Debug builds take `-dshVersion` like 新功能 does.
    static let clientVersionHeader = "x-client-version"
    static var clientVersion: String {
        #if DEBUG
        if let version = UserDefaults.standard.string(forKey: "dshVersion") { return version }
        #endif
        return Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
    }
}

/// A failed Fish Pocket call: the server's `{error: {code, message}}`, or a transport failure.
struct FishPocketError: LocalizedError {
    let status: Int
    let code: String
    let message: String
    var resendAt: Date?

    var errorDescription: String? { message }

    /// The code of an account the service has stopped serving: signing in and every account call
    /// answer it, and the app signs out.
    static let suspended = "account_suspended"

    static func transport(_ error: Error) -> FishPocketError {
        FishPocketError(status: 0, code: "network", message: String(localized: "网络连接失败，请稍后再试。"))
    }
}

/// Plain JSON calls to the Fish Pocket API.
struct FishPocketHTTP: Sendable {
    let base: URL

    func send(
        _ method: String,
        _ path: String,
        query: [URLQueryItem] = [],
        body: JSON? = nil,
        bearer: String? = nil,
        headers: [String: String] = [:],
        timeout: TimeInterval = 30
    ) async throws -> JSON {
        var url = base.appending(path: path)
        if !query.isEmpty { url.append(queryItems: query) }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = timeout
        // Every answer is current state (a balance, a takedown list): never one kept from before.
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/json", forHTTPHeaderField: "accept")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "content-type")
            request.httpBody = try JSONEncoder().encode(body)
        }
        if let bearer { request.setValue("Bearer \(bearer)", forHTTPHeaderField: "authorization") }
        request.setValue(FishPocketAPI.clientBundle, forHTTPHeaderField: FishPocketAPI.clientBundleHeader)
        request.setValue(FishPocketAPI.clientVersion, forHTTPHeaderField: FishPocketAPI.clientVersionHeader)
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        let data: Data, response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            Self.countFailure(path, "offline")
            throw FishPocketError.transport(error)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let reply = (try? JSONDecoder().decode(JSON.self, from: data)) ?? .null
        guard (200..<300).contains(status) else {
            Self.countFailure(path, String(status))
            let error = reply["error"]
            let code = error["code"].string ?? "HTTP_\(status)"
            throw FishPocketError(
                status: status,
                code: code,
                // The service words it in Chinese only.
                message: code == FishPocketError.suspended
                    ? String(localized: "该账号已停用，如有疑问请联系 Fish Pocket。")
                    : error["message"].string ?? String(localized: "请求失败（HTTP \(status)）"),
                resendAt: error["resendAt"].double.map { Date(timeIntervalSince1970: $0 / 1000) }
            )
        }
        return reply
    }

    /// A request the service did not answer, or answered with an error: counted in usage statistics
    /// by the part of the service (`v1/me/phone` → `me`) and the status (`fp.fail.me.401`).
    private static func countFailure(_ path: String, _ status: String) {
        let parts = path.split(separator: "/").map(String.init)
        let area = (parts.first == "v1" ? parts.dropFirst().first : parts.first) ?? "root"
        let name = area.lowercased().filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        Telemetry.count("fp.fail.\(name.isEmpty ? "other" : String(name.prefix(24))).\(status)")
    }
}

/// The Fish Pocket session and runtime key, kept in the Keychain on this device only.
enum FishPocketKeychain {
    private static let service = "com.wsw.dsh-ios.fish-pocket"

    static func read(_ account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Store a value; nil removes it.
    static func write(_ account: String, _ value: String?) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
        guard let value else { return }
        var attributes = query
        attributes[kSecValueData as String] = Data(value.utf8)
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(attributes as CFDictionary, nil)
    }
}
