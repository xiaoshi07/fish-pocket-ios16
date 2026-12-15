import Foundation

/// One 3.0 WebSocket per reply. The contextual session id stays the same throughout the call.
/// Cutting off a reply closes its socket, so its remaining audio can never enter the next reply.
final class TTS3Synthesizer: CallSpeechSynthesizer, @unchecked Sendable {
    typealias Event = CallSynthesizer.Event
    var onEvent: (@Sendable (Event) -> Void)?

    private enum Input: Sendable {
        case text(String)
        case end
    }

    private struct Reply: Sendable {
        let id: Int
        let socket: URLSessionWebSocketTask
        let input: AsyncStream<Input>.Continuation

        func stop() {
            input.finish()
            socket.cancel(with: .normalClosure, reason: nil)
        }
    }

    private struct Response: Decodable {
        struct Failure: Decodable, LocalizedError {
            let code: String?
            let message: String?

            var errorDescription: String? { message ?? code }
        }

        let event: String
        let audio: String?
        let reason: String?
        let error: Failure?
    }

    private let credential: VolcCredential
    private let voice: String
    private let context = UUID().uuidString.lowercased()
    private let session = URLSession(configuration: .ephemeral)
    private let lock = NSLock()
    private var nextReply = 0
    private var current: Reply?

    init(credential: VolcCredential, voice: String) {
        self.credential = credential
        self.voice = voice
    }

    deinit { close() }

    // 3.0 binds the WebSocket to a reply; open it when the reply starts.
    func warmUp() {}

    func begin() -> Int {
        let socket = session.webSocketTask(with: credential.synthesis3Request(voice: voice))
        socket.maximumMessageSize = 8 << 20
        let (stream, input) = AsyncStream<Input>.makeStream()
        let reply = lock.withLock {
            current?.stop()
            nextReply += 1
            let reply = Reply(id: nextReply, socket: socket, input: input)
            current = reply
            return reply
        }
        Task.detached(priority: .userInitiated) { [weak self] in
            await self?.run(reply, stream: stream)
        }
        return reply.id
    }

    func say(_ text: String, reply: Int) {
        if !text.isEmpty { send(.text(text), to: reply) }
    }

    func end(reply: Int) { send(.end, to: reply) }

    func cancel(reply: Int) { take(reply)?.stop() }

    func close() {
        let reply = lock.withLock {
            let reply = current
            current = nil
            return reply
        }
        reply?.stop()
        session.invalidateAndCancel()
    }

    private func send(_ input: Input, to reply: Int) {
        lock.withLock {
            if current?.id == reply { current?.input.yield(input) }
        }
    }

    private func take(_ id: Int) -> Reply? {
        lock.withLock {
            guard current?.id == id else { return nil }
            let reply = current
            current = nil
            return reply
        }
    }

    private func emit(_ event: Event, for id: Int) {
        guard lock.withLock({ current?.id == id }) else { return }
        onEvent?(event)
    }

    private func run(_ reply: Reply, stream: AsyncStream<Input>) async {
        let socket = reply.socket
        socket.resume()
        defer { reply.stop() }
        do {
            try await prepare(socket)
            try await withThrowingTaskGroup(of: Void.self) { group in
                group.addTask { try await self.write(stream, to: socket) }
                group.addTask { try await self.read(reply) }
                // The writer stays alive until the reader finishes or either side fails.
                defer { group.cancelAll(); socket.cancel(with: .normalClosure, reason: nil) }
                try await group.next()
            }
            if take(reply.id) != nil { onEvent?(.finished(reply: reply.id)) }
        } catch {
            guard take(reply.id) != nil else { return }
            let refusal = credential.refusal(socket.response, .synthesis, synthesis3: true) ?? VolcCredential.closure(socket.closeCode)
            onEvent?(.failed(reply: reply.id, refusal ?? error))
        }
    }

    private func prepare(_ socket: URLSessionWebSocketTask) async throws {
        let timeout = Task {
            try await Task.sleep(for: .seconds(8))
            socket.cancel(with: .goingAway, reason: nil)
        }
        defer { timeout.cancel() }
        try await sendJSON([
            "event": "init",
            "session_id": context,
            "model_id": "doubao-seed-tts-3.0",
            "output_format": ["format": "ogg_opus", "sample_rate": 48_000, "bit_rate": 64_000],
            "enable_markdown_filter": true,
        ], on: socket)
        guard try await response(from: socket).event == "ready" else { throw CallError.noAnswer }
    }

    private func write(_ stream: AsyncStream<Input>, to socket: URLSessionWebSocketTask) async throws {
        for await input in stream {
            switch input {
            case .text(let text):
                try await sendJSON(["event": "text", "content": text], on: socket)
            case .end:
                try await sendJSON(["event": "close"], on: socket)
                // Let the reader report completion after the last audio and final event.
                try await Task.sleep(for: .seconds(45))
                throw CallError.noAnswer
            }
        }
        throw CancellationError()
    }

    private func read(_ reply: Reply) async throws {
        let decoder = OggOpusDecoder(outputRate: 24_000)
        var heard = false
        while !Task.isCancelled {
            let message = try await response(from: reply.socket)
            switch message.event {
            case "audio":
                guard let encoded = message.audio, let audio = Data(base64Encoded: encoded) else { continue }
                let pcm = decoder.decode(audio)
                guard !pcm.isEmpty else { continue }
                if !heard { emit(.sentenceStart(reply: reply.id), for: reply.id) }
                heard = true
                emit(.audio(reply: reply.id, pcm), for: reply.id)
            case "final" where message.reason == "TTS_STREAM_FINAL_REASON_CLOSED":
                if !heard { throw CallError.noAnswer }
                return
            default:
                continue
            }
        }
        throw CancellationError()
    }

    private func response(from socket: URLSessionWebSocketTask) async throws -> Response {
        guard case .string(let text) = try await socket.receive() else { throw CallError.noAnswer }
        let message = try JSONDecoder().decode(Response.self, from: Data(text.utf8))
        if message.event == "error" {
            if let error = message.error, error.errorDescription != nil { throw error }
            throw CallError.noAnswer
        }
        return message
    }

    private func sendJSON(_ json: [String: Any], on socket: URLSessionWebSocketTask) async throws {
        let bytes = try JSONSerialization.data(withJSONObject: json)
        try await socket.send(.string(String(decoding: bytes, as: UTF8.self)))
    }
}
