import Foundation

/// OpenAI's realtime transcription.
public final class OpenAIRecognizer: Recognizer, @unchecked Sendable {
    private let socket: any TranscriptionSocket
    private let setup: String
    private let lock = NSLock()
    private var isSetUp = false

    public init(socket: any TranscriptionSocket, model: String = VoiceService.openAI.model, hints: RecognizerHints = .init()) {
        self.socket = socket
        setup = TranscriptionProtocol.sessionUpdate(model: model, serverTurns: false, prompt: hints.prompt, languages: hints.prompt == nil ? hints.languages : [],
                                                    keywords: [], simplified: false)
    }

    private struct Event: Decodable {
        struct Failure: Decodable { let code: String? }
        let type: String
        let item_id: String?
        let delta: String?
        let transcript: String?
        let error: Failure?
    }

    /// Before anything else, whoever comes first.
    private func setUp() async throws {
        guard lock.withLock({ let first = !isSetUp; isSetUp = true; return first }) else { return }
        try await socket.send(setup)
    }

    public func open() async throws {
        try await setUp()
        while true {
            let event = try? JSONDecoder().decode(Event.self, from: Data(try await socket.receive().utf8))
            if event?.type == "session.updated" { return }
            guard event?.type == "error" else { continue }
            switch event?.error?.code {
            case "model_not_found": throw ProviderError.modelNotFound
            case "insufficient_quota": throw ProviderError.quotaExceeded
            case "invalid_api_key": throw ProviderError.unauthorized
            default: throw ProviderError.invalidResponse("The service did not accept the model.")
            }
        }
    }

    public func hear(_ sound: Data) async throws {
        try await setUp()
        try await socket.send(TranscriptionProtocol.append(sound))
    }

    public func endUtterance() async throws { try await socket.send(TranscriptionProtocol.commit) }
    public func news() async throws -> [RecognizerEvent] {
        try await setUp()
        return Self.read(try await socket.receive())
    }
    public func close() { socket.close() }

    static func read(_ message: String) -> [RecognizerEvent] {
        guard let event = try? JSONDecoder().decode(Event.self, from: Data(message.utf8)), let item = event.item_id,
              event.type.hasPrefix(TranscriptionProtocol.eventPrefix) else { return [] }
        switch event.type.dropFirst(TranscriptionProtocol.eventPrefix.count) {
        case "delta": return event.delta.map { [.more($0, of: item)] } ?? []
        case "completed": return event.transcript.map { [.final($0, of: item)] } ?? []
        case "failed": return [.cutOff(of: item)]
        default: return []
        }
    }
}
