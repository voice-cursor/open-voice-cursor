import Foundation
import OpenVoiceCursorCore

/// One message of a conversation, the same for every service.
public struct ModelTurn: Sendable, Equatable {
    public enum Role: String, Sendable { case user, assistant }
    public enum Part: Sendable, Equatable {
        case text(String)
        /// A JPEG. One that is not `isFine` may be read at a low resolution.
        case picture(Data, isFine: Bool)
    }

    public var role: Role
    public var parts: [Part]

    public init(role: Role = .user, parts: [Part]) { (self.role, self.parts) = (role, parts) }
}

/// Sends a whole conversation to a service and streams the words that come back, whichever protocol it speaks.
public struct ServiceClient: ModelClient {
    private static let maxOutputBytes = 256 * 1024
    /// Waits long enough for a model that is still being loaded.
    private static let patient = URLSessionTransport(timeout: 300)
    private let config: ProviderConfig
    private let transport: any HTTPTransport

    public init(config: ProviderConfig, transport: (any HTTPTransport)? = nil) throws {
        try config.validate()
        self.config = config
        self.transport = transport ?? (config.service.isLocal ? Self.patient : URLSessionTransport.shared)
    }

    /// The check with the test picture.
    public func stream(_ request: TurnRequest) -> ModelStream {
        do {
            let picture = try ImageEncoder.jpeg(request.observation.frame)
            return stream(instructions: Prompt.system, turns: [ModelTurn(parts: [.text(Prompt.userText(request)), .picture(picture, isFine: true)])])
        } catch { return makeModelStream { _ in throw error } }
    }

    public func stream(instructions: String, turns: [ModelTurn]) -> ModelStream {
        let (config, transport) = (config, transport)
        return makeModelStream { box in
            let request = try ServiceWire.request(config, instructions: instructions, turns: turns)
            let body = try await openChecked(transport, request)
            var parser = SSEParser(), wire = ServiceWire(config.service.wire), total = 0
            for try await chunk in body {
                for event in try parser.feed(chunk) {
                    guard let output = try wire.read(event.data) else { continue }
                    if case .delta(let text) = output {
                        total += text.utf8.count
                        guard total <= Self.maxOutputBytes else { throw ProviderError.invalidResponse("The reply was too long.") }
                        box.yield(output)
                    } else {
                        // A server on the user's own machine sets how much a model can hold, so the user can do something about it.
                        if case .truncated = output, config.service.isLocal { throw ProviderError.outOfRoom }
                        return box.yield(output)
                    }
                }
            }
            try Task.checkCancellation()
            // Not every server says goodbye after it has named the reason it stopped.
            guard let end = wire.end else { throw ProviderError.streamEnded }
            box.yield(end)
        }
    }
}

/// What differs between the protocols: the shape of a request, and the events of a reply.
struct ServiceWire {
    private let wire: ModelProtocol
    /// Why the reply stopped, once the server has said so.
    private(set) var end: ModelEvent?

    init(_ wire: ModelProtocol) { self.wire = wire }

    // MARK: Request

    static func sign(_ request: inout URLRequest, _ wire: ModelProtocol, key: String?) {
        if wire == .messages {
            request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
            if let key, !key.isEmpty { request.setValue(key, forHTTPHeaderField: "x-api-key") }
        } else if let key, !key.isEmpty {
            request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        }
    }

    static func request(_ config: ProviderConfig, instructions: String, turns: [ModelTurn]) throws -> URLRequest {
        let path: String, body: [String: Any]
        switch config.service.wire {
        case .responses: (path, body) = ("responses", responses(config, instructions, turns))
        case .chat: (path, body) = ("chat/completions", chat(config, instructions, turns))
        case .messages: (path, body) = ("messages", messages(config, instructions, turns))
        }
        var request = try jsonRequest(config.service.baseURL.appendingPathComponent(path), body: body, timeout: config.service.patience)
        sign(&request, config.service.wire, key: config.apiKey)
        return request
    }

    private static func url(_ jpeg: Data) -> String { "data:image/jpeg;base64," + jpeg.base64EncodedString() }

    private static func responses(_ config: ProviderConfig, _ instructions: String, _ turns: [ModelTurn]) -> [String: Any] {
        var body: [String: Any] = ["model": config.model, "stream": true, "store": false, "instructions": instructions]
        if config.effort != .automatic { body["reasoning"] = ["effort": config.effort.rawValue] }
        body["input"] = turns.map { turn -> [String: Any] in
            ["role": turn.role.rawValue, "content": turn.parts.map { part -> [String: Any] in
                switch part {
                case .text(let text): return ["type": turn.role == .user ? "input_text" : "output_text", "text": text]
                case .picture(let jpeg, let isFine): return ["type": "input_image", "detail": isFine ? "high" : "low", "image_url": url(jpeg)]
                }
            }]
        }
        return body
    }

    private static func chat(_ config: ProviderConfig, _ instructions: String, _ turns: [ModelTurn]) -> [String: Any] {
        var body: [String: Any] = ["model": config.model, "stream": true]
        if config.effort != .automatic { body["reasoning_effort"] = config.effort.rawValue }
        body["messages"] = [["role": "system", "content": instructions]] + turns.map { turn -> [String: Any] in
            // Some servers take a model's own words only as plain text.
            if turn.role == .assistant { return ["role": "assistant", "content": turn.words] }
            return ["role": "user", "content": turn.parts.map { part -> [String: Any] in
                switch part {
                case .text(let text): return ["type": "text", "text": text]
                case .picture(let jpeg, let isFine):
                    return ["type": "image_url", "image_url": ["url": url(jpeg), "detail": isFine ? "high" : "low"]]
                }
            }]
        }
        return body
    }

    /// The instructions and the session so far stay the same from one request to the next, so both are marked to be kept by the server.
    private static func messages(_ config: ProviderConfig, _ instructions: String, _ turns: [ModelTurn]) -> [String: Any] {
        let kept = ["type": "ephemeral"]
        var body: [String: Any] = ["model": config.model, "stream": true, "max_tokens": 16_000]
        body["system"] = [["type": "text", "text": instructions, "cache_control": kept] as [String: Any]]
        if config.effort != .automatic, config.effort != .noReasoning { body["output_config"] = ["effort": config.effort.rawValue] }
        body["messages"] = turns.enumerated().map { index, turn -> [String: Any] in
            var parts = turn.parts.map { part -> [String: Any] in
                switch part {
                case .text(let text): return ["type": "text", "text": text]
                case .picture(let jpeg, _):
                    return ["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": jpeg.base64EncodedString()]]
                }
            }
            if index == turns.count - 2, !parts.isEmpty { parts[parts.count - 1]["cache_control"] = kept }
            return ["role": turn.role.rawValue, "content": parts]
        }
        return body
    }

    // MARK: Reply

    private struct Issue: Decodable {
        let code: String?
        let type: String?

        private enum Key: String, CodingKey { case code, type }
        init(from decoder: Decoder) throws {
            // Some servers send a sentence instead of an object, and some a number for the code.
            let values = try? decoder.container(keyedBy: Key.self)
            code = (try? values?.decode(String.self, forKey: .code)) ?? (try? values?.decode(Int.self, forKey: .code)).map { String($0) }
            type = try? values?.decode(String.self, forKey: .type)
        }

        /// Only the reason code is looked at, never the message.
        var failure: ProviderError {
            let names = [code, type].compactMap { $0 }
            if names.contains(where: { ["429", "rate_limit_error"].contains($0) }) { return .rateLimited(retryAfter: nil) }
            if names.contains(where: { $0.hasPrefix("5") && $0.count == 3 || $0 == "api_error" }) { return .server(status: 500) }
            return OpenAIResponsesClient.failure(code: code.flatMap { Int($0) == nil ? $0 : nil } ?? type)
        }
    }

    private struct Chunk: Decodable {
        struct Choice: Decodable {
            struct Delta: Decodable { let content: String? }
            let delta: Delta?
            let finish_reason: String?
            let error: Issue?
        }
        let choices: [Choice]?
        let error: Issue?
    }

    private struct MessageEvent: Decodable {
        struct Delta: Decodable {
            let type: String?
            let text: String?
            let stop_reason: String?
        }
        let type: String
        let delta: Delta?
        let error: Issue?
    }

    /// One event of the stream. Nil for those that carry nothing for the session, as the model's thinking.
    mutating func read(_ data: String) throws -> ModelEvent? {
        switch wire {
        case .responses: return try OpenAIResponsesClient.interpret(data)
        case .chat: return try readChat(data)
        case .messages: return try readMessage(data)
        }
    }

    private mutating func readChat(_ data: String) throws -> ModelEvent? {
        if data == "[DONE]" { return end ?? .completed }
        let chunk: Chunk = try decode(data)
        if let issue = chunk.error ?? chunk.choices?.first?.error { throw issue.failure }
        guard let choice = chunk.choices?.first else { return nil }
        try stop(choice.finish_reason)
        return choice.delta?.content.flatMap { $0.isEmpty ? nil : .delta($0) }
    }

    private mutating func readMessage(_ data: String) throws -> ModelEvent? {
        let event: MessageEvent = try decode(data)
        switch event.type {
        case "content_block_delta" where event.delta?.type == "text_delta": return event.delta?.text.flatMap { $0.isEmpty ? nil : .delta($0) }
        case "message_delta": try stop(event.delta?.stop_reason)
        case "message_stop": return end ?? .completed
        case "error": throw event.error?.failure ?? .invalidResponse("The provider reported a failure while answering.")
        default: break
        }
        return nil
    }

    private mutating func stop(_ reason: String?) throws {
        switch reason {
        case nil: break
        case "length", "max_tokens", "model_context_window_exceeded": end = .truncated(reason ?? "")
        case "content_filter", "refusal": throw ProviderError.refused("the model declined the request")
        case "error": throw ProviderError.server(status: 500)
        default: end = .completed
        }
    }

    private func decode<Value: Decodable>(_ data: String) throws -> Value {
        guard let value = try? JSONDecoder().decode(Value.self, from: Data(data.utf8)) else {
            throw ProviderError.invalidResponse("The stream contained an unreadable event.")
        }
        return value
    }
}

extension ModelTurn {
    var words: String {
        parts.compactMap { if case .text(let text) = $0 { return text } else { return nil } }.joined(separator: "\n")
    }
}
