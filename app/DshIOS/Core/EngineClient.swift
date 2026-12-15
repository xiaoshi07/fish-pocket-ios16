import Foundation

/// Failure reported by the engine for one RPC, or by the transport.
struct EngineError: LocalizedError, Sendable {
    let code: String?
    let message: String
    let detail: JSON

    var errorDescription: String? { message }
}

/// The engine's HTTP API, spoken the way its web frontend speaks it: the
/// launch URL's token is exchanged for a session cookie, then every call is
/// `POST /api/<method>` with a `client-request` envelope.
final class EngineClient: NSObject, @unchecked Sendable, URLSessionTaskDelegate {
    let origin: URL
    private(set) var session: URLSession!
    let launchURL: URL
    /// The session cookie, sent explicitly (it is named after host:port and set on a 303).
    private(set) var cookieHeader: String?

    init(launchURL: URL) {
        self.launchURL = launchURL
        var components = URLComponents(url: launchURL, resolvingAgainstBaseURL: false)!
        components.path = ""
        components.query = nil
        origin = components.url!
        super.init()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.timeoutIntervalForRequest = 600
        session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }

    /// Exchange the launch token for the session cookie: `GET /?token=` answers
    /// 303 with Set-Cookie, which is read here instead of following the redirect.
    func authenticate() async throws {
        let (_, response) = try await session.data(for: URLRequest(url: launchURL))
        guard let http = response as? HTTPURLResponse,
              let setCookie = http.value(forHTTPHeaderField: "Set-Cookie"),
              let pair = setCookie.split(separator: ";").first else {
            throw EngineError(code: "AUTH", message: String(localized: "引擎拒绝了登录令牌"), detail: .null)
        }
        cookieHeader = String(pair).trimmingCharacters(in: .whitespaces)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    /// A request to the engine carrying the session cookie.
    func request(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        if let cookieHeader { request.setValue(cookieHeader, forHTTPHeaderField: "Cookie") }
        return request
    }

    /// How long a write the user waits on (a message, a Bot's model and level) may go unanswered.
    /// The engine takes these at once; one that has not answered by now is stuck or restarting,
    /// and the page says so rather than waiting out the session's ten minutes, by which time the
    /// app has often been closed and the message with it.
    static var writeTimeout: TimeInterval {
        #if DEBUG
        // `-dshEngineTimeout 0.01`: every such write times out, to see what the user is told.
        let override = UserDefaults.standard.double(forKey: "dshEngineTimeout")
        if override > 0 { return override }
        #endif
        return 30
    }

    /// The engine did not answer: it timed out, or was not there to connect to (restarting).
    static func unanswered(_ error: Error) -> Bool {
        guard let error = error as? URLError else { return false }
        return [.timedOut, .cannotConnectToHost, .networkConnectionLost, .cannotFindHost].contains(error.code)
    }

    /// A line in `engine.log` from the app's side, for what only the app sees (a call the engine
    /// never answered). The engine writes the file too; a line is one small append.
    static func note(_ text: String) {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        let line = "\(formatter.string(from: Date())) [app] \(text)\n"
        guard let handle = try? FileHandle(forWritingTo: EnginePaths.real(EnginePaths.shared + "/engine.log")) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: Data(line.utf8))
    }

    /// `note` for a write with a `timeout` that the engine did not answer.
    static func noteUnanswered(_ what: String, _ error: Error, timeout: TimeInterval?) {
        guard let timeout, unanswered(error) else { return }
        note("\(what): no answer (\((error as? URLError)?.code == .timedOut ? "timed out after \(timeout) s" : "engine not reachable"))")
    }

    /// One RPC call; returns `result.value`, throws `result.error`. `timeout`, for a write the user
    /// waits on (`writeTimeout`), replaces the session's ten minutes.
    @discardableResult
    func call(_ method: String, _ args: JSON = [:], timeout: TimeInterval? = nil) async throws -> JSON {
        var request = self.request(origin.appendingPathComponent("api/\(method)"))
        if let timeout { request.timeoutInterval = timeout }
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        let envelope: JSON = [
            "type": "client-request",
            "rpcId": .string(UUID().uuidString.lowercased()),
            "method": .string(method),
            "payload": ["args": args],
        ]
        request.httpBody = try JSONEncoder().encode(envelope)
        let data: Data, response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            Self.noteUnanswered(method, error, timeout: timeout)
            throw error
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard let reply = try? JSON.parse(data) else {
            throw EngineError(code: "HTTP_\(status)", message: String(localized: "\(method) 返回了无法解析的响应（HTTP \(status)）"), detail: .null)
        }
        let result = reply["result"]
        if result["ok"].bool == true { return result["value"] }
        let error = result["error"].isNull ? reply["error"] : result["error"]
        throw EngineError(
            code: error["code"].string,
            message: error["message"].string ?? String(localized: "\(method) 调用失败"),
            detail: error
        )
    }
}
