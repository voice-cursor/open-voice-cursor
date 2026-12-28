import Foundation

/// The `reasoning.effort` an Execute task sends: how much the model reasons before each step. Nothing else about the
/// request changes: not the picture, not the service tier, and not the model check or warm-up, which always send `low`.
public enum ReasoningEffort: String, CaseIterable, Sendable {
    case noReasoning = "none", low, medium, high, xhigh, max
    /// Nothing about it is sent. For models that take no such setting, as many local ones do.
    case automatic = "default"

    /// Every model offered here supports it, and it was the only setting before there was a choice.
    public static let standard = ReasoningEffort.low
}

/// A model setup offers by name, with the fixed efforts its vendor's model page lists.
public struct ModelChoice: Sendable, Equatable, Identifiable {
    public let id: String
    public let name: String
    public let efforts: [ReasoningEffort]

    /// From developers.openai.com/api/docs/models, December 2026. Sol and Astra reject `none`.
    public static let terra = ModelChoice(id: "gpt-6.1-terra", name: "GPT-6.1 Terra", efforts: [.noReasoning, .low, .medium, .high, .xhigh, .max])
    public static let sol = ModelChoice(id: "gpt-6.2-sol", name: "GPT-6.2 Sol", efforts: [.low, .medium, .high, .xhigh, .max])
    public static let astra = ModelChoice(id: "gpt-6.3-astra", name: "GPT-6.3 Astra", efforts: [.low, .medium, .high, .xhigh, .max])
    public static let offered = [terra, sol, astra]
    /// From platform.claude.com/docs/en/about-claude/models, December 2026.
    public static let claude = [("claude-opus-5-6", "Claude Opus 5.6"), ("claude-sonnet-5-6", "Claude Sonnet 5.6"),
                                ("claude-haiku-5-5", "Claude Haiku 5.5")].map {
        ModelChoice(id: $0.0, name: $0.1, efforts: [.low, .medium, .high, .xhigh, .max])
    }

    /// The efforts a model may be sent. For an OpenAI model typed by hand: `low`, and `none` for someone who knows the model takes it.
    /// Elsewhere the vendor decides per model, so all of them can be chosen, and none is sent unless the user does.
    public static func efforts(for model: String, of service: ModelService = .openAI) -> [ReasoningEffort] {
        let name = model.trimmingCharacters(in: .whitespacesAndNewlines)
        if let known = service.models.first(where: { $0.id == name }) { return known.efforts }
        return service == .openAI ? [.noReasoning, .low] : [.automatic, .noReasoning, .low, .medium, .high, .xhigh, .max]
    }

    public static func standardEffort(for model: String, of service: ModelService) -> ReasoningEffort {
        efforts(for: model, of: service).contains(.automatic) ? .automatic : .standard
    }
}

/// How a model names a place in a picture. The check with the test picture finds it out; no list of models does.
public enum PictureGrid: String, Sendable, Equatable {
    /// In pixels, as it is asked to.
    case pixels
    /// In thousandths of the width and the height, whatever it is asked. Many open models were trained so.
    case thousandths
}

/// One model and the service that runs it. Lives in memory only; the key is never part of `description`,
/// `debugDescription`, mirrors, or any request other than one to the service.
public struct ProviderConfig: Sendable {
    public let service: ModelService
    public let model: String
    public let apiKey: String?
    public let effort: ReasoningEffort
    public var grid = PictureGrid.pixels

    public init(model: String, apiKey: String? = nil, effort: ReasoningEffort = .standard, service: ModelService = .openAI) {
        self.service = service
        self.model = model
        self.apiKey = apiKey
        self.effort = effort
    }

    /// Whether the model accepts the effort, so a task is never sent one its model page leaves out.
    public var supportsEffort: Bool { ModelChoice.efforts(for: model, of: service).contains(effort) }

    /// Host that receives pictures and instructions.
    public var destinationHost: String { service.host }

    /// Checks everything that can be checked without the network.
    public func validate() throws {
        let name = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 200, !name.contains(where: { $0.isNewline }) else {
            throw ProviderError.invalidConfig("The model name is empty or not valid.")
        }
        guard supportsEffort else {
            throw ProviderError.invalidConfig("\(model) does not take the reasoning effort \(effort.rawValue).")
        }
        if let problem = service.problem { throw ProviderError.invalidConfig(problem) }
        if service.needsKey, (apiKey ?? "").isEmpty { throw ProviderError.missingKey }
    }
}

extension ProviderConfig: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public var description: String {
        "ProviderConfig(model: \(model), host: \(destinationHost), key: \(apiKey == nil ? "none" : "set"))"
    }

    public var debugDescription: String { description }

    public var customMirror: Mirror {
        Mirror(self, children: ["model": model, "host": destinationHost, "key": apiKey == nil ? "none" : "redacted"])
    }
}
