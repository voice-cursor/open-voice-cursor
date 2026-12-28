import Foundation

private func query(_ base: String, _ items: [(String, String)]) throws -> URL {
    guard var parts = URLComponents(string: base) else { throw ProviderError.invalidConfig("The transcription URL is not valid.") }
    parts.queryItems = items.map { URLQueryItem(name: $0.0, value: $0.1) }
    // A plus sign would be read as a space.
    parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
    guard let url = parts.url else { throw ProviderError.invalidConfig("The transcription URL is not valid.") }
    return url
}

private func clean(_ key: String) throws -> String {
    let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !key.isEmpty else { throw ProviderError.missingKey }
    return key
}

/// Google's Live API with its model that only transcribes.
/// https://ai.google.dev/gemini-api/docs/live-api/live-transcribe
struct GeminiDialect: VoiceDialect {
    let key: String, model: String, hints: RecognizerHints
    /// It takes 16 kHz.
    private let converter = SoundConverter(rate: 16_000)

    init(key: String, model: String, hints: RecognizerHints) { (self.key, self.model, self.hints) = (key, model, hints) }

    func request() throws -> URLRequest {
        URLRequest(url: try query("wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent",
                                  [("key", try clean(key))]), timeoutInterval: 20)
    }

    var opening: [VoiceFrame] {
        var transcription: [String: Any] = ["languageCodes": [String]()]
        if !hints.names.isEmpty { transcription["customVocabulary"] = Array(hints.names.prefix(50)) }
        return [.text(TranscriptionProtocol.json(["setup": [
            "model": "models/" + model, "generationConfig": ["responseModalities": ["TEXT"]],
            "realtimeInputConfig": ["automaticActivityDetection": ["disabled": true]], "inputAudioTranscription": transcription,
        ] as [String: Any]]))]
    }
    var saysReady: Bool { true }

    private func input(_ value: [String: Any]) -> [VoiceFrame] { [.text(TranscriptionProtocol.json(["realtimeInput": value]))] }
    func begin() -> [VoiceFrame] { input(["activityStart": [String: Any]()]) }
    func sound(_ samples: Data) -> [VoiceFrame] {
        guard let converted = converter.convert(samples), !converted.isEmpty else { return [] }
        return input(["audio": ["data": converted.base64EncodedString(), "mimeType": "audio/pcm;rate=16000"]])
    }
    func end() -> [VoiceFrame] { input(["activityEnd": [String: Any]()]) }
    /// A session lasts ten minutes at most.
    var lifetime: Duration { .seconds(540) }

    private struct Message: Decodable {
        struct Words: Decodable { let text: String? }
        struct Content: Decodable {
            let interimInputTranscription: Words?
            let inputTranscription: Words?
            let turnComplete: Bool?
            let generationComplete: Bool?
        }
        struct Nothing: Decodable {}
        let setupComplete: Nothing?
        let serverContent: Content?
        let goAway: Nothing?
    }

    func read(_ message: String) throws -> [VoiceNews] {
        guard let message = try? JSONDecoder().decode(Message.self, from: Data(message.utf8)) else { return [] }
        var news: [VoiceNews] = []
        if message.setupComplete != nil { news.append(.ready) }
        if message.goAway != nil { news.append(.leaving) }
        if let text = message.serverContent?.interimInputTranscription?.text { news.append(.maybe(text, at: nil)) }
        if let text = message.serverContent?.inputTranscription?.text { news.append(.sure(text, at: nil)) }
        if message.serverContent?.turnComplete == true || message.serverContent?.generationComplete == true { news.append(.done(at: nil)) }
        return news
    }
}

/// https://developers.deepgram.com/reference/speech-to-text/listen-streaming
struct DeepgramDialect: VoiceDialect {
    let key: String, model: String, hints: RecognizerHints

    func request() throws -> URLRequest {
        let names = hints.names.prefix(20).map { ("keyterm", $0) }
        var request = URLRequest(url: try query("wss://api.deepgram.com/v1/listen", [
            ("model", model), ("language", "multi"), ("encoding", "linear16"), ("sample_rate", "24000"), ("channels", "1"),
            ("interim_results", "true"), ("smart_format", "true"), ("endpointing", "false"),
        ] + names), timeoutInterval: 20)
        request.setValue("Token " + (try clean(key)), forHTTPHeaderField: "Authorization")
        return request
    }

    var opening: [VoiceFrame] { [] }
    var saysReady: Bool { false }
    func begin() -> [VoiceFrame] { [] }
    func sound(_ samples: Data) -> [VoiceFrame] { [.sound(samples)] }
    func end() -> [VoiceFrame] { [.text(#"{"type":"Finalize"}"#)] }
    var idle: (frame: VoiceFrame, every: Duration)? { (.text(#"{"type":"KeepAlive"}"#), .seconds(4)) }
    /// Its final words can come in parts, and only the last says that it is the last.
    var linger: Duration { .milliseconds(800) }

    private struct Message: Decodable {
        struct Channel: Decodable {
            struct Alternative: Decodable { let transcript: String }
            let alternatives: [Alternative]
        }
        let type: String
        let start: Double?
        let duration: Double?
        let is_final: Bool?
        let from_finalize: Bool?
        let channel: Channel?
    }

    func read(_ message: String) throws -> [VoiceNews] {
        // Other kinds of message have fields of the same names with other meanings.
        guard let message = try? JSONDecoder().decode(Message.self, from: Data(message.utf8)), message.type == "Results" else { return [] }
        let start = message.start ?? 0, length = message.duration ?? 0, text = message.channel?.alternatives.first?.transcript ?? ""
        var news: [VoiceNews] = message.is_final == true ? (text.isEmpty ? [] : [.sure(text, at: start + length / 2)]) : [.maybe(text, at: start + length / 2)]
        if message.from_finalize == true { news.append(.done(at: start + length / 2)) }
        return news
    }
}

/// https://elevenlabs.io/docs/api-reference/speech-to-text/v-1-speech-to-text-realtime
struct ElevenLabsDialect: VoiceDialect {
    let key: String, model: String, hints: RecognizerHints

    func request() throws -> URLRequest {
        var items = [("model_id", model), ("audio_format", "pcm_24000"), ("commit_strategy", "manual")]
        // Follows a change of language inside a sentence, at some cost for short phrases, so only where more than one is spoken.
        if hints.languages.count > 1 { items.append(("multilang_mode", "true")) }
        var request = URLRequest(url: try query("wss://api.elevenlabs.io/v1/speech-to-text/realtime", items), timeoutInterval: 20)
        request.setValue(try clean(key), forHTTPHeaderField: "xi-api-key")
        return request
    }

    var opening: [VoiceFrame] { [] }
    var saysReady: Bool { true }
    func begin() -> [VoiceFrame] { [] }
    private func chunk(_ samples: Data, commit: Bool) -> [VoiceFrame] {
        [.text(TranscriptionProtocol.json(["message_type": "input_audio_chunk", "audio_base_64": samples.base64EncodedString(), "commit": commit,
                                           "sample_rate": 24_000]))]
    }
    func sound(_ samples: Data) -> [VoiceFrame] { chunk(samples, commit: false) }
    func end() -> [VoiceFrame] { chunk(Data(), commit: true) }
    var patience: Duration { .seconds(5) }
    var alwaysAnswers: Bool { true }

    private struct Message: Decodable {
        let message_type: String
        let text: String?
        let error: String?
    }

    func read(_ message: String) throws -> [VoiceNews] {
        guard let message = try? JSONDecoder().decode(Message.self, from: Data(message.utf8)) else { return [] }
        switch message.message_type {
        case "session_started": return [.ready]
        // An empty one only keeps the connection open.
        case "partial_transcript": return message.text.flatMap { $0.isEmpty ? nil : [.maybe($0, at: nil)] } ?? []
        case "committed_transcript": return [.sure(message.text ?? "", at: nil), .done(at: nil)]
        case "auth_error": throw ProviderError.unauthorized
        case "quota_exceeded": throw ProviderError.quotaExceeded
        case "rate_limited", "commit_throttled": throw ProviderError.rateLimited(retryAfter: nil)
        default:
            if message.error != nil { throw ProviderError.streamEnded }
            return []
        }
    }
}
