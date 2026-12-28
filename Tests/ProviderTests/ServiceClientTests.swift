import OpenVoiceCursorCore
import XCTest
@testable import Providers

/// The same conversation in each protocol, and the same words out of each stream.
final class ServiceClientTests: XCTestCase {
    private let turns = [ModelTurn(parts: [.text("first"), .picture(Data([1]), isFine: true)]), ModelTurn(role: .assistant, parts: [.text(#"["observe"]"#)]),
                         ModelTurn(parts: [.text("now"), .picture(Data([2]), isFine: true)])]

    private func config(_ service: ModelService, effort: ReasoningEffort? = nil, key: String? = fakeKey) -> ProviderConfig {
        ProviderConfig(model: "some-model", apiKey: key, effort: effort ?? ModelChoice.standardEffort(for: "some-model", of: service), service: service)
    }

    private func body(_ config: ProviderConfig) throws -> (URLRequest, [String: Any]) {
        let request = try ServiceWire.request(config, instructions: "rules", turns: turns)
        return (request, try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(request.httpBody)) as? [String: Any]))
    }

    private func reply(_ service: ModelService, _ lines: [String], key: String? = fakeKey) async throws -> ([ModelEvent], ProviderError?) {
        let transport = FakeTransport(json: lines.map { "data: \($0)\n\n" }.joined())
        return await collect(try ServiceClient(config: config(service, key: key), transport: transport).stream(instructions: "rules", turns: turns))
    }

    func testChatCompletions() throws {
        let (request, body) = try body(config(.ollama, key: nil))
        XCTAssertEqual(request.url?.absoluteString, "http://localhost:11434/v1/chat/completions")
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
        XCTAssertNil(body["reasoning_effort"], "a model without such a setting would refuse it")
        let messages = try XCTUnwrap(body["messages"] as? [[String: Any]])
        XCTAssertEqual(messages.map { $0["role"] as? String }, ["system", "user", "assistant", "user"])
        XCTAssertEqual(messages[2]["content"] as? String, #"["observe"]"#)
        let picture = try XCTUnwrap((messages[3]["content"] as? [[String: Any]])?.last?["image_url"] as? [String: Any])
        XCTAssertEqual(picture["url"] as? String, "data:image/jpeg;base64,Ag==")
        XCTAssertEqual(try self.body(config(.gemini, effort: .low)).1["reasoning_effort"] as? String, "low")
        XCTAssertEqual(try self.body(config(.gemini)).0.value(forHTTPHeaderField: "Authorization"), "Bearer " + fakeKey)
    }

    func testAnthropicMessages() throws {
        let (request, body) = try body(config(.anthropic, effort: .medium))
        XCTAssertEqual(request.url?.absoluteString, "https://api.anthropic.com/v1/messages")
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-api-key"), fakeKey)
        XCTAssertNotNil(request.value(forHTTPHeaderField: "anthropic-version"))
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
        XCTAssertEqual((body["output_config"] as? [String: String]), ["effort": "medium"])
        XCTAssertNotNil(body["max_tokens"])
        let messages = try XCTUnwrap(body["messages"] as? [[String: Any]])
        // Kept by the server: the instructions and the session so far, never the newest message.
        XCTAssertNotNil((body["system"] as? [[String: Any]])?.first?["cache_control"])
        XCTAssertNotNil((messages[1]["content"] as? [[String: Any]])?.last?["cache_control"])
        XCTAssertNil((messages[2]["content"] as? [[String: Any]])?.last?["cache_control"])
        let source = try XCTUnwrap((messages[2]["content"] as? [[String: Any]])?.last?["source"] as? [String: String])
        XCTAssertEqual(source, ["type": "base64", "media_type": "image/jpeg", "data": "Ag=="])
    }

    func testResponsesOfAnotherServer() throws {
        let service = try XCTUnwrap(ModelService.find("mine", in: ["mine": ServiceSettings(protocol: .responses, baseURL: "https://example.com/v1/")]))
        let (request, body) = try body(config(service))
        XCTAssertEqual(request.url?.absoluteString, "https://example.com/v1/responses")
        XCTAssertNil(body["reasoning"])
        XCTAssertEqual((body["input"] as? [[String: Any]])?.count, 3)
        XCTAssertNil(body["service_tier"])
    }

    func testEveryStreamGivesTheSameWords() async throws {
        let expected: [ModelEvent] = [.delta("a"), .delta("b"), .completed]
        let chat = try await reply(.openRouter, [#"{"choices":[{"delta":{"role":"assistant","content":"","reasoning":"hm"}}]}"#,
                                                 #"{"choices":[{"delta":{"content":"a"}}]}"#, #"{"choices":[{"delta":{"content":"b"},"finish_reason":"stop"}]}"#,
                                                 #"{"choices":[],"usage":{}}"#, "[DONE]"])
        XCTAssertEqual(chat.0, expected)
        // Some servers close the stream without the last mark.
        let short = try await reply(.ollama, [#"{"choices":[{"delta":{"content":"a"}}]}"#, #"{"choices":[{"delta":{"content":"b"},"finish_reason":"stop"}]}"#], key: nil)
        XCTAssertEqual(short.0, expected)
        let messages = try await reply(.anthropic, [#"{"type":"message_start","message":{}}"#, #"{"type":"content_block_delta","delta":{"type":"thinking_delta","thinking":"hm"}}"#,
                                                    #"{"type":"content_block_delta","delta":{"type":"text_delta","text":"a"}}"#, #"{"type":"ping"}"#,
                                                    #"{"type":"content_block_delta","delta":{"type":"text_delta","text":"b"}}"#,
                                                    #"{"type":"message_delta","delta":{"stop_reason":"end_turn"}}"#, #"{"type":"message_stop"}"#])
        XCTAssertEqual(messages.0, expected)
    }

    func testAStreamThatGoesWrong() async throws {
        let lost = try await reply(.ollama, [#"{"choices":[{"delta":{"content":"a"}}]}"#], key: nil)
        XCTAssertEqual(lost.1, .streamEnded)
        let long = try await reply(.ollama, [#"{"choices":[{"delta":{"content":"a"},"finish_reason":"length"}]}"#, "[DONE]"], key: nil)
        XCTAssertEqual(long.1, .outOfRoom)
        let limited = try await reply(.openRouter, [#"{"error":{"code":429,"message":"slow down"}}"#])
        XCTAssertEqual(limited.1, .rateLimited(retryAfter: nil))
        let plain = try await reply(.ollama, [#"{"error":"it broke"}"#], key: nil)
        XCTAssertNotNil(plain.1)
        let busy = try await reply(.anthropic, [#"{"type":"error","error":{"type":"overloaded_error","message":"x"}}"#])
        XCTAssertEqual(busy.1, .server(status: 500))
        let refused = try await reply(.anthropic, [#"{"type":"message_delta","delta":{"stop_reason":"refusal"}}"#])
        XCTAssertEqual(refused.1?.code, "refused")
    }

    func testWhereRequestsMayGo() {
        func problem(_ address: String) -> String? { ModelService.find("x", in: ["x": ServiceSettings(baseURL: address)])?.problem }
        for address in ["http://localhost:8000/v1", "http://127.0.0.1/v1", "http://192.168.1.7:11434/v1", "http://172.20.0.2/v1", "http://studio.local/v1", "https://example.com/v1"] {
            XCTAssertNil(problem(address), address)
        }
        for address in ["http://example.com/v1", "http://172.40.0.2/v1", "http://10.example.com/v1", "ftp://localhost/v1", "https://me:pw@example.com/v1", "localhost:80"] {
            XCTAssertNotNil(problem(address), address)
        }
        XCTAssertNil(ModelService.find("unknown", in: [:]))
        XCTAssertEqual(ModelService.find("openai", in: ["openai": ServiceSettings(baseURL: "https://example.com/v1")]), .openAI)
        XCTAssertThrowsError(try config(.gemini, key: nil).validate())
        XCTAssertNoThrow(try config(.ollama, key: nil).validate())
    }

    func testTheCheckFindsOutHowAModelNamesPlaces() async throws {
        let marker = VisionMarker(center: CGPoint(x: 320, y: 100))
        func check(_ x: Int, _ y: Int) async throws -> PictureGrid {
            let words = "```\\nclick \(x) \(y) \\\"Red square\\\"\\n```"
            let transport = FakeTransport(json: "data: {\"choices\":[{\"delta\":{\"content\":\"\(words)\"},\"finish_reason\":\"stop\"}]}\n\n")
            return try await ProviderFactory.checkVision(config(.ollama, key: nil), transport: transport, marker: marker)
        }
        let pixels = try await check(322, 98), thousandths = try await check(502, 252)
        XCTAssertEqual([pixels, thousandths], [.pixels, .thousandths])
        do {
            _ = try await check(100, 390)
            XCTFail("a miss must not pass")
        } catch { XCTAssertEqual((error as? ProviderError)?.code, "vision_check_failed") }
    }

    /// A real server. Runs only with OVC_LIVE_SERVICE set to its id, OVC_LIVE_MODEL to a model, and OVC_LIVE_URL for another address.
    func testARealServer() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let id = env["OVC_LIVE_SERVICE"], let model = env["OVC_LIVE_MODEL"] else { throw XCTSkip("Set OVC_LIVE_SERVICE and OVC_LIVE_MODEL to run") }
        let own = env["OVC_LIVE_URL"].map { [id: ServiceSettings(protocol: env["OVC_LIVE_PROTOCOL"].flatMap(ModelProtocol.init(rawValue:)), baseURL: $0)] } ?? [:]
        let service = try XCTUnwrap(ModelService.find(id, in: own))
        let grid = try await ProviderFactory.checkVision(ProviderConfig(model: model, apiKey: env["OVC_LIVE_KEY"], effort: ModelChoice.standardEffort(for: model, of: service), service: service))
        print("REAL grid", grid)
    }
}
