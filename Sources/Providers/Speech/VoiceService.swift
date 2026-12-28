import Foundation

/// A service that turns speech into words while it is spoken.
public struct VoiceService: Sendable, Equatable, Identifiable {
    public let id: String
    public let name: String
    /// What is asked for by default.
    public let model: String
    /// Where its key belongs. Nil needs none. One that also runs models shares its key with them.
    public let account: ModelService?
    /// Where the sound goes.
    public let place: String
    /// Where the vendor hands out keys.
    public let keyPage: URL?

    private init(_ account: ModelService, model: String, place: String, keyPage: URL?) {
        (id, name, self.model, self.account, self.place, self.keyPage) = (account.id, account.name, model, account, place, keyPage)
    }
    private init(id: String, name: String, model: String) {
        (self.id, self.name, self.model, account, place, keyPage) = (id, name, model, nil, "this Mac", nil)
    }

    public static let openAI = VoiceService(.openAI, model: "gpt-live-transcribe", place: "api.openai.com", keyPage: ModelService.openAI.keyPage)
    public static let gemini = VoiceService(.gemini, model: "gemini-transcribe-live-1", place: "generativelanguage.googleapis.com",
                                            keyPage: ModelService.gemini.keyPage)
    public static let deepgram = VoiceService(.init(id: "deepgram", name: "Deepgram", wire: .chat, baseURL: URL(string: "https://api.deepgram.com/v1")!,
                                                    keyName: "DEEPGRAM_API_KEY"),
                                              model: "nova-3", place: "api.deepgram.com", keyPage: URL(string: "https://console.deepgram.com"))
    public static let elevenLabs = VoiceService(.init(id: "elevenlabs", name: "ElevenLabs", wire: .chat, baseURL: URL(string: "https://api.elevenlabs.io/v1")!,
                                                      keyName: "ELEVENLABS_API_KEY"),
                                                model: "scribe_v3_live", place: "api.elevenlabs.io",
                                                keyPage: URL(string: "https://elevenlabs.io/app/settings/api-keys"))
    /// The recognizer that comes with macOS.
    public static let mac = VoiceService(id: "mac", name: "This Mac", model: "macOS speech recognition")

    /// Those that need a key.
    public static let vendors = [openAI, gemini, deepgram, elevenLabs]
    public static func find(_ id: String) -> VoiceService? { (vendors + [mac]).first { $0.id == id } }
}

/// The user's choice of a voice model, as it stands in the settings file. The key is not part of it.
public struct VoiceSettings: Codable, Equatable, Sendable {
    /// The id of a `VoiceService`, or `off` when the user only types.
    public var provider: String
    /// Another model of the same service.
    public var model: String?
    /// The language this Mac listens for, such as `zh-CN`. The services hear every language.
    public var language: String?

    public static let off = "off"

    public init(provider: String, model: String? = nil, language: String? = nil) {
        (self.provider, self.model, self.language) = (provider, model, language)
    }

    public var service: VoiceService? { VoiceService.find(provider) }
}

/// All it takes to open a recognizer.
public struct Hearing: Sendable, Equatable {
    public let service: VoiceService
    public let model: String
    /// Empty for this Mac. Never logged.
    public let key: String
    /// Of this Mac's recognizer.
    public let language: String

    public init(service: VoiceService, model: String? = nil, key: String = "", language: String? = nil) {
        (self.service, self.model, self.key, self.language) = (service, model ?? service.model, key, language ?? "en-US")
    }

    /// Opens nothing yet: the connection is made with the first question for news.
    public func recognizer(_ hints: RecognizerHints = .init()) throws -> any Recognizer {
        switch service {
        case .openAI: return OpenAIRecognizer(socket: try OpenAITranscriptionSocket(apiKey: key), model: model, hints: hints)
        case .gemini: return RemoteRecognizer(GeminiDialect(key: key, model: model, hints: hints))
        case .deepgram: return RemoteRecognizer(DeepgramDialect(key: key, model: model, hints: hints))
        case .elevenLabs: return RemoteRecognizer(ElevenLabsDialect(key: key, model: model, hints: hints))
        default:
            guard #available(macOS 26, *), MacSpeech.isAvailable else { throw ProviderError.invalidConfig("This Mac has no speech recognition of its own.") }
            return MacRecognizer(language: language, names: hints.names)
        }
    }

    /// Opens the way to the service with this key and model, and closes it again. No sound is sent, so it costs nothing.
    public func check() async throws {
        guard service != .mac else { return }
        let recognizer = try recognizer()
        defer { recognizer.close() }
        let limit = Task {
            try await Task.sleep(for: .seconds(15))
            recognizer.close()
        }
        defer { limit.cancel() }
        do { try await recognizer.open() } catch { throw limit.isCancelled ? error : ProviderError.from(error) }
    }
}

/// What helps a recognizer before the first sound. Never logged.
public struct RecognizerHints: Sendable {
    /// Two-letter codes of the languages the user speaks.
    public var languages: [String]
    /// Names that may be said.
    public var names: [String]
    /// The same in a sentence.
    public var prompt: String?

    public init(languages: [String] = [], names: [String] = [], prompt: String? = nil) {
        (self.languages, self.names, self.prompt) = (languages, names, prompt)
    }
}
