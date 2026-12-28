import Foundation

/// What a service counted for one request.
public struct TokenUsage: Sendable, Equatable {
    /// The whole prompt, with what was read from the cache and written to it.
    public var input: Int
    public var cached: Int
    public var written: Int
    public var output: Int
    /// The service tier the server says it used.
    public var tier: String?

    public init(input: Int, cached: Int = 0, written: Int = 0, output: Int, tier: String? = nil) {
        (self.input, self.cached, self.written, self.output, self.tier) = (input, cached, written, output, tier)
    }

    /// The count in the last event of an OpenAI Responses stream.
    public init?(responsesEvent data: String) {
        struct Event: Decodable {
            struct Response: Decodable {
                let usage: TokenCount?
                let service_tier: String?
            }
            let response: Response?
        }
        guard let response = (try? JSONDecoder().decode(Event.self, from: Data(data.utf8)))?.response,
              var usage = response.usage?.usage(of: .responses) else { return nil }
        usage.tier = response.service_tier
        self = usage
    }
}

/// The count as a server writes it. The three protocols use different names, and a server may leave out or bend any of them,
/// so nothing here ever fails a reply.
struct TokenCount: Decodable {
    private enum Key: String, CodingKey {
        case input_tokens, output_tokens, prompt_tokens, completion_tokens, cache_read_input_tokens, cache_creation_input_tokens
        case input_tokens_details, prompt_tokens_details, cached_tokens, cache_write_tokens
    }

    private var counts: [Key: Int] = [:]

    init() {}

    init(from decoder: Decoder) throws {
        guard let values = try? decoder.container(keyedBy: Key.self) else { return }
        let details = [Key.input_tokens_details, .prompt_tokens_details].compactMap { try? values.nestedContainer(keyedBy: Key.self, forKey: $0) }
        for container in [values] + details {
            for key in container.allKeys { if let count = try? container.decode(Int.self, forKey: key), count >= 0 { counts[key] = count } }
        }
    }

    /// Anthropic counts the prompt when a reply begins and the reply when it ends.
    mutating func add(_ later: TokenCount?) { counts.merge(later?.counts ?? [:]) { $1 } }

    /// Nil when the server counted nothing.
    func usage(of wire: ModelProtocol) -> TokenUsage? {
        guard let input = counts[.input_tokens] ?? counts[.prompt_tokens], let output = counts[.output_tokens] ?? counts[.completion_tokens]
        else { return nil }
        guard wire == .messages else {
            return TokenUsage(input: input, cached: counts[.cached_tokens] ?? 0, written: counts[.cache_write_tokens] ?? 0, output: output)
        }
        // Anthropic leaves out of the prompt what the cache took part in.
        let read = counts[.cache_read_input_tokens] ?? 0, written = counts[.cache_creation_input_tokens] ?? 0
        return TokenUsage(input: input + read + written, cached: read, written: written, output: output)
    }
}
