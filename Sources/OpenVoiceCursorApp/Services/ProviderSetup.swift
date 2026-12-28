import Foundation
import Providers

/// Which service runs the model, and how. A key that passed its check is also kept in the Keychain; the rest is kept
/// between launches in the settings file.
struct ProviderDraft: Equatable {
    /// What the microphone and the spoken answers use, whichever service runs the model.
    static let environmentName = "OPENAI_API_KEY"
    static let defaultModel = ModelChoice.terra.id

    var service = ModelService.openAI
    /// Another model starts at its standard effort again, so it never keeps an effort it does not take, and a higher one is a new choice.
    var model = ProviderDraft.defaultModel { didSet { if model != oldValue { effort = ModelChoice.standardEffort(for: model, of: service) } } }
    var key = ""
    var effort = ReasoningEffort.standard

    /// What the effort picker offers for this model.
    var efforts: [ReasoningEffort] { ModelChoice.efforts(for: model, of: service) }

    /// A pasted key wins over the one in the environment.
    func resolvedKey(environment: [String: String]) -> String? {
        let typed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if !typed.isEmpty { return typed }
        let stored = service.keyName.flatMap { environment[$0] }?.trimmingCharacters(in: .whitespacesAndNewlines)
        return stored?.isEmpty == false ? stored : nil
    }

    func config(environment: [String: String]) -> Result<ProviderConfig, SetupProblem> {
        let name = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return .failure(.missingModel) }
        if let problem = service.problem { return .failure(.address(problem)) }
        let apiKey = resolvedKey(environment: environment)
        guard apiKey != nil || !service.needsKey else { return .failure(.missingKey(service)) }
        let config = ProviderConfig(model: name, apiKey: apiKey, effort: effort, service: service)
        guard config.supportsEffort else { return .failure(.unsupportedEffort) }
        return .success(config)
    }
}

extension ProviderDraft {
    /// The model and effort kept from an earlier launch. Nothing kept, or nothing this model takes, starts as a new setup.
    init(service: ModelService = .openAI, model: String?, effort: String?) {
        self.init()
        self.service = service
        // Property observers do not run here.
        self.effort = ModelChoice.standardEffort(for: model ?? "", of: service)
        if let model, !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { self.model = model }
        if let kept = effort.flatMap(ReasoningEffort.init(rawValue:)), efforts.contains(kept) { self.effort = kept }
    }
}

extension ProviderDraft {
    /// By which a passed check is remembered.
    var checkName: String { service == .openAI ? model : [service.id, service.baseURL.absoluteString, model].joined(separator: " ") }

    /// The service has the key it asks for, or asks for none.
    func isConnected(environment: [String: String]) -> Bool { !service.needsKey || resolvedKey(environment: environment) != nil }
}

enum SetupProblem: Error, Equatable {
    case missingModel
    case missingKey(ModelService)
    case address(String)
    case unsupportedEffort

    var message: String {
        switch self {
        case .missingModel: return "Enter a model that can read images."
        case .missingKey(let service):
            let other = service.keyName.map { ", or launch Open Voice Cursor with \($0) set" } ?? ""
            return "Paste a key for \(service.name)\(other)."
        case .address(let problem): return problem
        case .unsupportedEffort: return "This model does not take that reasoning effort. Choose another one."
        }
    }
}
