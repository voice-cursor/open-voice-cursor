import Foundation
import Providers

/// The model provider chosen in Connect a Model.
enum ProviderChoice: String, CaseIterable, Identifiable, Sendable {
    case openAI = "openai"
    case anthropic = "anthropic"
    case local = "local"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .openAI: return "OpenAI"
        case .anthropic: return "Claude"
        case .local: return "Local model"
        }
    }
}

/// Whose API key it is. A key only ever goes to its own provider.
enum KeyOwner: String, CaseIterable, Sendable {
    case openAI, anthropic

    var environmentName: String {
        switch self {
        case .openAI: return "OPENAI_API_KEY"
        case .anthropic: return "ANTHROPIC_API_KEY"
        }
    }
}

/// Settings from Connect a Model. A key that passed Check Model is kept in the Keychain;
/// provider, model, effort, and local server settings are kept between launches in UserDefaults.
struct ProviderDraft: Equatable {
    static let host = "api.openai.com"
    static let environmentName = KeyOwner.openAI.environmentName
    static let defaultModel = OpenAIModel.terra.id

    /// Claude starts at `low` and leaves OpenAI at `low`: they do not take the same efforts.
    var provider: ProviderChoice = .openAI {
        didSet { if provider != oldValue, provider == .anthropic || oldValue == .anthropic { effort = .standard } }
    }
    /// Another OpenAI model starts at `low` again, so it never keeps an effort it does not take, and a higher one is a new choice.
    var model = ProviderDraft.defaultModel { didSet { if model != oldValue { effort = .standard } } }
    /// The OpenAI key. Claude uses it for voice only.
    var key = ""
    var claudeKey = ""
    /// One of `ClaudeModel.offered`. The models do not take the same efforts, so another one starts at `low` too.
    var claudeModel = ClaudeModel.sonnet { didSet { if claudeModel != oldValue { effort = .standard } } }
    var effort = ReasoningEffort.standard
    /// Port for `http://127.0.0.1:<port>/v1/chat/completions`.
    var localPort = String(ModelProvider.defaultLocalPort)
    var localModel = ""

    /// Fill both editable fields in one draft change so an earlier vision check is invalidated once.
    mutating func useBionicInkling() {
        localModel = ProviderConfig.inklingMiniModel
        localPort = "1235"
    }

    /// What the effort picker offers.
    var efforts: [ReasoningEffort] { provider == .anthropic ? claudeModel.efforts : OpenAIModel.efforts(for: model) }

    /// The key field of the chosen provider.
    var chosenKey: String {
        get { provider == .anthropic ? claudeKey : key }
        set { if provider == .anthropic { claudeKey = newValue } else { key = newValue } }
    }

    /// Whose key tasks are sent with. Nil for a local model.
    var keyOwner: KeyOwner? {
        switch provider {
        case .openAI: return .openAI
        case .anthropic: return .anthropic
        case .local: return nil
        }
    }

    /// Validated port number for the local server, or `nil` when empty or out of range.
    var parsedLocalPort: Int? {
        let trimmed = localPort.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.allSatisfy(\.isNumber),
              let port = Int(trimmed), ModelProvider.validPortRange.contains(port) else { return nil }
        return port
    }

    /// The key speech is sent to OpenAI with, whichever model does the task. Nil turns voice off.
    func voiceKey(environment: [String: String]) -> String? {
        provider == .local ? nil : Self.resolve(key, .openAI, environment)
    }

    /// Whether voice can be used. With Claude it takes an OpenAI key as well.
    func supportsVoice(environment: [String: String]) -> Bool {
        switch provider {
        case .openAI: return true
        case .anthropic: return voiceKey(environment: environment) != nil
        case .local: return false
        }
    }

    /// Destination host/address shown in the footer disclosure.
    var destinationAddress: String {
        switch provider {
        case .openAI:
            return Self.host
        case .anthropic:
            return ModelProvider.anthropic.destinationAddress
        case .local:
            let port = parsedLocalPort ?? ModelProvider.defaultLocalPort
            return "\(ModelProvider.localHost):\(port)"
        }
    }

    /// A pasted key wins over the one in the environment. Never reads or returns a key when Local is selected.
    func resolvedKey(environment: [String: String]) -> String? {
        keyOwner.flatMap { Self.resolve(chosenKey, $0, environment) }
    }

    private static func resolve(_ pasted: String, _ owner: KeyOwner, _ environment: [String: String]) -> String? {
        let typed = pasted.trimmingCharacters(in: .whitespacesAndNewlines)
        if !typed.isEmpty { return typed }
        let stored = environment[owner.environmentName]?.trimmingCharacters(in: .whitespacesAndNewlines)
        return stored?.isEmpty == false ? stored : nil
    }

    func config(environment: [String: String], localCoordinates: CoordinateSpace = .standard) -> Result<ProviderConfig, SetupProblem> {
        switch provider {
        case .openAI:
            let name = model.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return .failure(.missingModel) }
            guard let apiKey = resolvedKey(environment: environment) else { return .failure(.missingKey) }
            let config = ProviderConfig(provider: .openAI, model: name, apiKey: apiKey, effort: effort)
            guard config.supportsEffort else { return .failure(.unsupportedEffort) }
            return .success(config)
        case .anthropic:
            guard let apiKey = resolvedKey(environment: environment) else { return .failure(.missingClaudeKey) }
            let config = ProviderConfig(provider: .anthropic, model: claudeModel.id, apiKey: apiKey, effort: effort)
            guard config.supportsEffort else { return .failure(.unsupportedEffort) }
            return .success(config)
        case .local:
            guard let port = parsedLocalPort else { return .failure(.invalidLocalPort) }
            let name = localModel.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return .failure(.missingLocalModel) }
            let config = ProviderConfig(provider: .local(port: port), model: name, apiKey: nil,
                                        effort: .standard, coordinates: localCoordinates)
            do {
                try config.validate()
                return .success(config)
            } catch let error as ProviderError {
                return .failure(.invalidConfig(error.errorDescription ?? "The local model settings are not valid."))
            } catch {
                return .failure(.invalidConfig(error.localizedDescription))
            }
        }
    }
}

extension ProviderDraft {
    /// Settings kept from an earlier launch. Nothing kept, or nothing the model takes, starts as a new setup.
    init(provider: String? = nil, model: String?, claudeModel: String? = nil, effort: String?,
         localPort: String? = nil, localModel: String? = nil) {
        self.init()
        if let chosen = provider.flatMap(ProviderChoice.init(rawValue:)) { self.provider = chosen }
        if let model, !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { self.model = model }
        if let kept = claudeModel.flatMap(ClaudeModel.named) { self.claudeModel = kept }
        if let kept = effort.flatMap(ReasoningEffort.init(rawValue:)), efforts.contains(kept) { self.effort = kept }
        if let port = localPort?.trimmingCharacters(in: .whitespacesAndNewlines), !port.isEmpty { self.localPort = port }
        if let localModel { self.localModel = localModel }
    }
}

enum SetupProblem: Error, Equatable {
    case missingModel
    case missingKey
    case missingClaudeKey
    case unsupportedEffort
    case invalidLocalPort
    case missingLocalModel
    case invalidConfig(String)

    var message: String {
        switch self {
        case .missingModel: return "Enter an OpenAI model that can read images."
        case .missingKey: return "Paste an OpenAI key, or launch Open Voice Cursor with \(ProviderDraft.environmentName) set."
        case .missingClaudeKey: return "Paste an Anthropic key, or launch Open Voice Cursor with \(KeyOwner.anthropic.environmentName) set."
        case .unsupportedEffort: return "This model does not take that reasoning effort. Choose another one."
        case .invalidLocalPort: return "Enter a port between 1 and 65535 for the local server on 127.0.0.1."
        case .missingLocalModel: return "Enter the model name served by your local server."
        case .invalidConfig(let reason): return reason
        }
    }
}
