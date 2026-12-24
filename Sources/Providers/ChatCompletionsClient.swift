import Foundation
import SkySteerCore

/// Token counts reported by a Chat Completions stream when the server includes `usage`.
public struct ChatTokenUsage: Sendable, Equatable {
    public let inputTokens: Int?
    public let outputTokens: Int?
}

/// Incremental SSE parser for OpenAI-compatible Chat Completions streams (`POST /v1/chat/completions`).
/// Handles chunks split at any byte boundary (including inside UTF-8 sequences or CRLF), SSE comment lines
/// starting with `:`, `delta.reasoning_content` (ignored), `finish_reason`, and `data: [DONE]`.
public struct ChatCompletionsParser: Sendable {
    public enum Event: Sendable, Equatable {
        case delta(String)
        case toolDelta(name: String, arguments: String)
        case finished(reason: String)
        case usage(ChatTokenUsage)
        case done
    }

    /// Token cap for local Chat Completions turns: room for a short thought and one command line, while bounding runaway replies.
    public static let maxTokens = 1000

    public let maxLineBytes: Int
    private var pending = Data()
    private var sawCR = false

    private let expectsToolCall: Bool
    private var toolID: String?

    public init(maxLineBytes: Int = 1 << 20, expectsToolCall: Bool = false) {
        self.maxLineBytes = maxLineBytes
        self.expectsToolCall = expectsToolCall
    }

    public mutating func feed(_ chunk: Data) throws -> [Event] {
        var events: [Event] = []
        for byte in chunk {
            if sawCR {
                sawCR = false
                if byte == 0x0A { continue }
            }
            if byte == 0x0A || byte == 0x0D {
                sawCR = byte == 0x0D
                events += try parseLine(pending)
                pending.removeAll(keepingCapacity: true)
                continue
            }
            pending.append(byte)
            if pending.count > maxLineBytes {
                throw ProviderError.invalidResponse("A stream line was too long.")
            }
        }
        return events
    }

    /// Parses any trailing non-empty line left in the buffer when the stream reaches EOF without a final newline.
    public mutating func finish() throws -> [Event] {
        guard !pending.isEmpty else { return [] }
        let tail = pending
        pending.removeAll(keepingCapacity: true)
        return try parseLine(tail)
    }

    private mutating func parseLine(_ raw: Data) throws -> [Event] {
        guard !raw.isEmpty else { return [] }
        let text = String(decoding: raw, as: UTF8.self)
        // SSE comment lines (e.g. ": keep-alive") are ignored.
        if text.hasPrefix(":") { return [] }
        guard text.hasPrefix("data:") else { return [] }
        var payload = text.dropFirst(5)
        if payload.hasPrefix(" ") { payload = payload.dropFirst() }
        let trimmed = payload.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return [] }
        if trimmed == "[DONE]" { return [.done] }

        let data = Data(trimmed.utf8)
        let decoder = JSONDecoder()
        guard let chunk = try? decoder.decode(StreamChunk.self, from: data) else {
            throw ProviderError.invalidResponse("The stream contained an unreadable event.")
        }
        if let error = chunk.error {
            throw OpenAIResponsesClient.failure(code: error.code ?? error.type)
        }
        var out: [Event] = []
        if let choice = chunk.choices?.first {
            // Reasoning is never a command. A tool stream must describe one choice and one indexed function.
            if expectsToolCall {
                guard chunk.choices?.count == 1,
                      let tools = try? decoder.decode(ToolChunk.self, from: data).choices.first,
                      tools.index ?? 0 == 0 else {
                    throw ProviderError.invalidResponse("Ambiguous tool response.")
                }
                if let calls = tools.delta?.tool_calls, !calls.isEmpty {
                    guard calls.count == 1, let call = calls.first, call.index == 0,
                          call.type == nil || call.type == "function" else {
                        throw ProviderError.invalidResponse("Expected a single function call.")
                    }
                    if let id = call.id, !id.isEmpty {
                        guard toolID == nil || toolID == id else { throw ProviderError.invalidResponse("Multiple tool calls.") }
                        toolID = id
                    }
                    out.append(.toolDelta(name: call.function?.name ?? "", arguments: call.function?.arguments ?? ""))
                }
            }
            if let content = choice.delta?.content, !content.isEmpty {
                out.append(.delta(content))
            }
            if let reason = choice.finish_reason, !reason.isEmpty {
                out.append(.finished(reason: reason))
            }
        }
        if let usage = chunk.usage, usage.prompt_tokens != nil || usage.completion_tokens != nil {
            out.append(.usage(ChatTokenUsage(inputTokens: usage.prompt_tokens, outputTokens: usage.completion_tokens)))
        }
        return out
    }

    // Decode these fields only on request. Plain text servers can supply unrelated tool metadata.
    private struct ToolChunk: Decodable {
        struct Choice: Decodable {
            struct Tool: Decodable {
                struct Function: Decodable {
                    let name: String?
                    let arguments: String?
                }
                let index: Int
                let id: String?
                let type: String?
                let function: Function?
            }
            struct Delta: Decodable {
                let tool_calls: [Tool]?
            }
            let index: Int?
            let delta: Delta?
        }
        let choices: [Choice]
    }

    private struct StreamChunk: Decodable {
        struct Choice: Decodable {
            struct Delta: Decodable {
                let content: String?
            }
            let delta: Delta?
            let finish_reason: String?
        }
        struct Failure: Decodable {
            let code: String?
            let type: String?
        }
        struct Usage: Decodable {
            let prompt_tokens: Int?
            let completion_tokens: Int?
        }
        let choices: [Choice]?
        let error: Failure?
        let usage: Usage?
    }
}
