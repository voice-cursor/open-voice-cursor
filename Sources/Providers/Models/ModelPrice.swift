import Foundation

/// List prices of the offered models in US dollars per million tokens, for the estimates on the Tasks page.
/// Prices change: this is the only place that holds them, and `asOf` says when they were read.
public struct ModelPrice: Sendable, Equatable {
    /// Shown next to an estimate. From developers.openai.com/api/docs/pricing and
    /// platform.claude.com/docs/en/about-claude/pricing.
    public static let asOf = "December 2026"

    /// A prompt over `tokens`, cached ones included, raises the prices of its whole request.
    struct Long: Sendable, Equatable { let tokens: Int, input, output: Double }

    let input, cached, output: Double
    var long: Long?

    /// Writing to the cache costs this much more than plain input, for the shortest lifetime. The app asks for no other.
    private static let cacheWrite = 1.25
    /// By the tier the server says it used. Anthropic is asked for none.
    private static let tiers = ["default": 1.0, "fast": 2, "priority": 2]
    private static let openAILong = Long(tokens: 272_000, input: 2, output: 1.5)

    private static let known: [String: ModelPrice] = [
        ModelChoice.terra.id: ModelPrice(input: 1, cached: 0.05, output: 5, long: openAILong),
        ModelChoice.sol.id: ModelPrice(input: 2, cached: 0.10, output: 10, long: openAILong),
        ModelChoice.astra.id: ModelPrice(input: 8, cached: 0.40, output: 40, long: openAILong),
        "claude-opus-5-6": ModelPrice(input: 4, cached: 0.20, output: 20),
        "claude-sonnet-5-6": ModelPrice(input: 2, cached: 0.10, output: 10),
        "claude-haiku-5-5": ModelPrice(input: 0.10, cached: 0.01, output: 0.50, long: Long(tokens: 100_000, input: 5, output: 5))
    ]

    /// What one request costs. Nil when the price is not known: another service or model, or an OpenAI reply without a
    /// tier listed here. Another server can charge anything for a model of the same name.
    public static func dollars(_ usage: TokenUsage, model: String, service: ModelService) -> Double? {
        guard let price = known[model], service.isVendor, service.models.contains(where: { $0.id == model }) else { return nil }
        guard let factor = service.id == ModelService.anthropic.id ? 1 : usage.tier.flatMap({ tiers[$0] }) else { return nil }
        let long = price.long.flatMap { usage.input > $0.tokens ? $0 : nil }
        let plain = Double(max(0, usage.input - usage.cached - usage.written))
        let prompt = (plain + Double(usage.written) * cacheWrite) * price.input + Double(usage.cached) * price.cached
        return factor * (prompt * (long?.input ?? 1) + Double(usage.output) * price.output * (long?.output ?? 1)) / 1_000_000
    }
}
