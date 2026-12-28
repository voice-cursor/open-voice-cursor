import Foundation

/// A text WebSocket to a realtime transcription service. Replaceable in tests.
public protocol TranscriptionSocket: Sendable {
    func send(_ text: String) async throws
    func receive() async throws -> String
    /// Calls `pong` when the other side answers, or with the error that ended the connection. Perhaps never, if it is gone
    /// without a sign.
    func ping(_ pong: @escaping @Sendable (Error?) -> Void)
    func close()
}

public extension TranscriptionSocket {
    /// Without pings a connection that stays silent counts as gone.
    func ping(_ pong: @escaping @Sendable (Error?) -> Void) {}
}

/// OpenAI realtime transcription socket. The key travels only in the
/// `Authorization` header of the handshake; redirects are refused.
public final class OpenAITranscriptionSocket: TranscriptionSocket, @unchecked Sendable {
    public static let endpoint = URL(string: "wss://api.openai.com/v1/realtime?intent=transcription")!
    private let session: URLSession
    private let task: URLSessionWebSocketTask

    public init(apiKey: String, endpoint: URL = OpenAITranscriptionSocket.endpoint) throws {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw ProviderError.missingKey }
        try Self.validate(endpoint)
        var request = URLRequest(url: endpoint)
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        session = URLSession(configuration: configuration, delegate: RedirectBlocker(), delegateQueue: nil)
        task = session.webSocketTask(with: request)
        task.maximumMessageSize = 1 << 20
        task.resume()
    }

    static func validate(_ url: URL) throws {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = components.scheme?.lowercased(), let host = components.host,
              components.user == nil, components.password == nil else {
            throw ProviderError.invalidConfig("The transcription URL is not valid.")
        }
        guard scheme == "wss" || (scheme == "ws" && isLoopback(host)) else {
            throw ProviderError.invalidConfig("The transcription URL must use wss.")
        }
    }

    private static func isLoopback(_ host: String) -> Bool {
        let h = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if h == "localhost" || h == "::1" { return true }
        let parts = h.split(separator: ".")
        return parts.count == 4 && parts.first == "127" && parts.allSatisfy { UInt8($0) != nil }
    }

    public func send(_ text: String) async throws {
        do { try await task.send(.string(text)) } catch { throw mapped(error) }
    }

    public func receive() async throws -> String {
        do {
            switch try await task.receive() {
            case .string(let s): return s
            case .data(let d): return String(decoding: d, as: UTF8.self)
            @unknown default: return ""
            }
        } catch {
            throw mapped(error)
        }
    }

    public func ping(_ pong: @escaping @Sendable (Error?) -> Void) { task.sendPing(pongReceiveHandler: pong) }

    public func close() {
        task.cancel(with: .normalClosure, reason: nil)
        session.invalidateAndCancel()
    }

    private func mapped(_ error: Error) -> ProviderError {
        if let status = (task.response as? HTTPURLResponse)?.statusCode, status >= 300 {
            return ProviderError.from(status: status, headers: [:], body: Data())
        }
        let mapped = ProviderError.from(error)
        return mapped == .network && task.closeCode != .invalid ? .streamEnded : mapped
    }
}

/// Builds the client events of the transcription protocol.
package enum TranscriptionProtocol {
    static let eventPrefix = "conversation.item.input_audio_transcription."

    /// The service detects the language, helped by the languages to expect. `serverTurns: false` is push to talk: no turn
    /// detection, the client commits each sentence. `serverTurns: true` is hands-free: the service hears where a sentence
    /// starts and ends from what is said, and commits it by itself. `simplified` drops the optional hints after the server
    /// rejected them once.
    package static func sessionUpdate(model: String, serverTurns: Bool, prompt: String?, languages: [String], keywords: [String],
                              simplified: Bool) -> String {
        var transcription: [String: Any] = ["model": model]
        if !simplified {
            // Only the live model, which has no turn detection, knows `delay`; the other refuses it.
            if !serverTurns { transcription["delay"] = "low" }
            if let prompt, !prompt.isEmpty { transcription["prompt"] = prompt }
            if !languages.isEmpty { transcription["languages"] = languages }
            // One keyword that breaks the rules of the service would cost all the hints.
            let allowed = keywords.filter { !$0.isEmpty && $0.rangeOfCharacter(from: notInKeywords) == nil }
            if !allowed.isEmpty { transcription["keywords"] = allowed }
        }
        var input: [String: Any] = [
            "format": ["type": "audio/pcm", "rate": 24_000] as [String: Any],
            "transcription": transcription,
            "turn_detection": NSNull(),
        ]
        if serverTurns {
            input["turn_detection"] = ["type": "semantic_vad", "eagerness": "high"]
            input["noise_reduction"] = ["type": "near_field"]
        }
        return json(["type": "session.update", "session": ["type": "transcription", "audio": ["input": input]] as [String: Any]])
    }

    private static let notInKeywords = CharacterSet(charactersIn: "<>").union(.newlines)

    package static func append(_ pcm: Data) -> String {
        json(["type": "input_audio_buffer.append", "audio": pcm.base64EncodedString()])
    }

    package static let commit = json(["type": "input_audio_buffer.commit"])
    static let clear = json(["type": "input_audio_buffer.clear"])

    static func json(_ object: [String: Any]) -> String {
        String(decoding: (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data(), as: UTF8.self)
    }

    struct ServerEvent: Decodable {
        struct Failure: Decodable {
            let code: String?
            let type: String?
        }
        struct Session: Decodable { let expires_at: TimeInterval? }
        let type: String
        let item_id: String?
        let delta: String?
        let transcript: String?
        let error: Failure?
        let session: Session?
    }
}
