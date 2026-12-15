import Foundation

/// Requests a Mini App sends through Fish Pocket instead of its web view: `fishpocket.net.fetch` on
/// a page, `fetch` in a background script. A web view holds a page to the browser's cross-origin
/// rules, and many APIs do not allow a page at `fishapp://<id>` to read them; sent from here, a
/// request reaches any address on the internet, as `curl` would. What goes out is the app's own:
/// the method, headers and body are sent as given. Only these hold: an http or https address that
/// is not this phone (the engine and its servers listen here), no cookies or sign-ins of the user's,
/// a timeout, and a limit on what comes back.
enum MiniAppNetwork {
    struct Reply {
        let status: Int
        let statusText: String
        let url: String
        let redirected: Bool
        /// Lowercased names.
        let headers: [String: String]
        let body: Data
    }

    /// A response larger than this fails: all of it is held in memory and crosses to the page.
    static let maxResponseBytes = 10 << 20

    /// For pages: one session for every app, with nothing kept between requests.
    static let shared = session()

    /// A session of its own, for a background script to cancel when it stops.
    static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 60
        configuration.timeoutIntervalForResource = 120
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        return URLSession(configuration: configuration, delegate: RedirectGuard(), delegateQueue: nil)
    }

    /// Not this phone itself, where the engine and its servers listen: as the app's web view.
    static func reachable(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host(percentEncoded: false)?.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]")), !host.isEmpty else { return false }
        return !(host == "localhost" || host.hasSuffix(".localhost") || host.hasPrefix("127.") || host == "::1" || host == "0.0.0.0")
    }

    /// Sends one request. Fails with `invalid-argument` for an address it does not send to, and
    /// `network` when there is no answer or the answer is too large.
    static func send(_ address: String, method: String, headers: [String: String], body: Data?, in session: URLSession = shared) async throws -> Reply {
        guard let url = URL(string: address), reachable(url) else {
            throw MiniAppSDKError("invalid-argument", "fetch takes an http or https address on the internet, not \(address)")
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        request.httpBody = body
        let data: Data, response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw MiniAppSDKError("network", error.localizedDescription)
        }
        guard let response = response as? HTTPURLResponse else { throw MiniAppSDKError("network", "no response") }
        guard data.count <= maxResponseBytes else {
            throw MiniAppSDKError("network", "the response is larger than \(maxResponseBytes >> 20) MB")
        }
        var fields: [String: String] = [:]
        for (name, value) in response.allHeaderFields { fields[String(describing: name).lowercased()] = String(describing: value) }
        return Reply(status: response.statusCode, statusText: HTTPURLResponse.localizedString(forStatusCode: response.statusCode),
                     url: response.url?.absoluteString ?? address, redirected: response.url != url, headers: fields, body: data)
    }

    /// `fishpocket.net.fetch`: `{url, method, headers, body}` with the body in base64, answered as
    /// `{status, statusText, url, redirected, headers, body}`, the body in base64 too, so any bytes cross.
    static func fetch(_ args: JSON) async throws -> JSON {
        guard let address = args["url"].string else { throw MiniAppSDKError("invalid-argument", "fetch needs a URL.") }
        var headers: [String: String] = [:]
        for (name, value) in args["headers"].object { if let value = value.string { headers[name] = value } }
        var body: Data?
        if let text = args["body"].string {
            guard let data = Data(base64Encoded: text) else { throw MiniAppSDKError("invalid-argument", "The body could not be read.") }
            body = data
        }
        let method = args["method"].string.map { $0.uppercased() } ?? "GET"
        let reply = try await send(address, method: method, headers: headers, body: body)
        let encoded = await Task.detached(priority: .userInitiated) { reply.body.base64EncodedString() }.value
        return [
            "status": .number(Double(reply.status)), "statusText": .string(reply.statusText),
            "url": .string(reply.url), "redirected": .bool(reply.redirected),
            "headers": .object(reply.headers.mapValues(JSON.string)), "body": .string(encoded),
        ]
    }

    /// A redirect is followed only to where a request could go itself.
    private final class RedirectGuard: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest) async -> URLRequest? {
            request.url.map(MiniAppNetwork.reachable) == true ? request : nil
        }
    }
}
