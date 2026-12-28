import Foundation

/// How a server wants to be asked. The address and the key alone do not say it.
public enum ModelProtocol: String, Codable, CaseIterable, Sendable {
    /// OpenAI Responses, `POST /responses`.
    case responses
    /// OpenAI Chat Completions, `POST /chat/completions`. Most other vendors and every local server speak it.
    case chat
    /// Anthropic Messages, `POST /messages`.
    case messages
}

/// Somewhere a model runs: a vendor's API, or a server on this Mac.
public struct ModelService: Sendable, Equatable, Identifiable {
    public let id: String
    public let name: String
    public let wire: ModelProtocol
    /// Up to and including the version, as vendors document it: `https://api.openai.com/v1`.
    public let baseURL: URL
    /// The environment variable the vendor's own tools read.
    public let keyName: String?
    public let needsKey: Bool
    /// Models offered by name. Any other one can be typed.
    public let models: [ModelChoice]

    public init(id: String, name: String, wire: ModelProtocol, baseURL: URL, keyName: String? = nil, needsKey: Bool = true,
                models: [ModelChoice] = []) {
        (self.id, self.name, self.wire, self.baseURL) = (id, name, wire, baseURL)
        (self.keyName, self.needsKey, self.models) = (keyName, needsKey, models)
    }

    public static let openAI = ModelService(id: "openai", name: "OpenAI", wire: .responses, baseURL: URL(string: "https://api.openai.com/v1")!,
                                            keyName: "OPENAI_API_KEY", models: ModelChoice.offered)
    public static let anthropic = ModelService(id: "anthropic", name: "Anthropic", wire: .messages,
                                               baseURL: URL(string: "https://api.anthropic.com/v1")!, keyName: "ANTHROPIC_API_KEY",
                                               models: ModelChoice.claude)
    public static let gemini = ModelService(id: "gemini", name: "Google Gemini", wire: .chat,
                                            baseURL: URL(string: "https://generativelanguage.googleapis.com/v1beta/openai")!,
                                            keyName: "GEMINI_API_KEY")
    public static let openRouter = ModelService(id: "openrouter", name: "OpenRouter", wire: .chat,
                                                baseURL: URL(string: "https://openrouter.ai/api/v1")!, keyName: "OPENROUTER_API_KEY")
    public static let ollama = ModelService(id: "ollama", name: "Ollama", wire: .chat, baseURL: URL(string: "http://localhost:11434/v1")!,
                                            needsKey: false)
    public static let lmStudio = ModelService(id: "lmstudio", name: "LM Studio", wire: .chat,
                                              baseURL: URL(string: "http://localhost:1234/v1")!, needsKey: false)
    public static let known = [openAI, anthropic, gemini, openRouter, ollama, lmStudio]

    public var host: String { baseURL.host ?? "" }

    /// The host as a person would write it, with the port of a server that has one.
    public var place: String { host + (baseURL.port.map { ":\($0)" } ?? "") }

    /// Where the vendor hands out keys.
    public var keyPage: URL? {
        switch id {
        case Self.openAI.id: return URL(string: "https://platform.openai.com/api-keys")
        case Self.anthropic.id: return URL(string: "https://platform.claude.com/settings/keys")
        case Self.gemini.id: return URL(string: "https://aistudio.google.com/apikey")
        case Self.openRouter.id: return URL(string: "https://openrouter.ai/settings/keys")
        default: return nil
        }
    }

    /// OpenAI itself is asked over one open connection, which also holds the session. Every other server is sent the session again.
    public var keepsSession: Bool { self == .openAI }

    /// The vendor's own address, not one the user put in its place.
    public var isVendor: Bool { Self.known.contains { $0.id == id && $0.baseURL == baseURL } && !isLocal }

    /// Anthropic keeps a session for a few minutes as a message thread, so a request carries only what is new.
    public var keepsThreads: Bool { id == Self.anthropic.id && wire == .messages && isVendor }

    /// A server on this Mac or in the same network.
    public var isLocal: Bool { Self.isLocal(host) }

    public var isOnThisMac: Bool { ["localhost", "::1", "[::1]"].contains(host.lowercased()) || host.hasPrefix("127.") }

    /// A local model reads slowly and has little room, so it is shown only the last pictures of the session.
    public var earlierPictures: Int? { isLocal ? 2 : nil }

    /// A model on this Mac may first have to be loaded.
    public var patience: TimeInterval { isLocal ? 300 : 60 }

    /// Why this address cannot be used, or nil. Pictures of the screen and the key never cross the internet unencrypted.
    public var problem: String? {
        guard let scheme = baseURL.scheme?.lowercased(), ["http", "https"].contains(scheme), !host.isEmpty, baseURL.user == nil,
              baseURL.query == nil, baseURL.fragment == nil else {
            return "The address of \(name) is not valid. Use a form such as https://example.com/v1."
        }
        guard scheme == "https" || isLocal else { return "The address of \(name) must start with https://, unless it is in your own network." }
        return nil
    }

    static func isLocal(_ host: String) -> Bool {
        let host = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if ["localhost", "::1"].contains(host) || host.hasSuffix(".local") { return true }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false).compactMap { UInt8($0) }
        guard parts.count == 4, host.filter({ $0 == "." }).count == 3 else { return false }
        return parts[0] == 127 || parts[0] == 10 || (parts[0] == 192 && parts[1] == 168) || (parts[0] == 172 && (16...31).contains(parts[1]))
    }
}

/// The user's own words about a service, as they stand in the settings file. The key is not one of them.
public struct ServiceSettings: Codable, Equatable, Sendable {
    public var name: String?
    /// The word for `ModelProtocol`. `chat` when left out.
    public var `protocol`: ModelProtocol?
    public var baseURL: String?
    /// Whether the server asks for a key. Left out, one in the user's own network does not.
    public var needsKey: Bool?

    public init(name: String? = nil, protocol wire: ModelProtocol? = nil, baseURL: String? = nil, needsKey: Bool? = nil) {
        (self.name, self.protocol, self.baseURL, self.needsKey) = (name, wire, baseURL, needsKey)
    }
}

extension ModelService {
    /// Every service there is to choose from: the known ones as the user set them, then the user's own by name.
    public static func all(in own: [String: ServiceSettings]) -> [ModelService] {
        known.compactMap { find($0.id, in: own) } + own.keys.filter { id in !known.contains { $0.id == id } }.compactMap { find($0, in: own) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    public var isKnown: Bool { Self.known.contains { $0.id == id } }

    /// The service of that id: a known one with what the user changed about it, or one the user added. Nil when neither is there.
    public static func find(_ id: String, in own: [String: ServiceSettings]) -> ModelService? {
        let known = known.first { $0.id == id }
        guard let settings = own[id] else { return known }
        // What leaves the Mac must go where the app says it goes, so the address of OpenAI itself stays as it is.
        if id == openAI.id { return known }
        guard let url = settings.baseURL.map({ URL(string: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }) ?? known?.baseURL else { return nil }
        let clean = url.absoluteString.hasSuffix("/") ? URL(string: String(url.absoluteString.dropLast())) ?? url : url
        return ModelService(id: id, name: settings.name ?? known?.name ?? id, wire: settings.protocol ?? known?.wire ?? .chat, baseURL: clean,
                            keyName: known?.keyName, needsKey: settings.needsKey ?? known?.needsKey ?? !isLocal(clean.host ?? ""),
                            models: known?.models ?? [])
    }
}
