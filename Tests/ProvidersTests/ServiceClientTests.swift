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

    func testCountsOfEachProtocol() async throws {
        let chat = try await reply(.openRouter, [#"{"choices":[{"delta":{"content":"a"},"finish_reason":"stop"}]}"#,
            #"{"choices":[],"usage":{"prompt_tokens":10,"completion_tokens":2,"prompt_tokens_details":{"cached_tokens":4,"audio_tokens":null}}}"#, "[DONE]"])
        XCTAssertEqual(chat.0, [.delta("a"), .counted(TokenUsage(input: 10, cached: 4, output: 2)), .completed])
        let messages = try await reply(.anthropic, [#"{"type":"message_start","message":{"id":"msg_1","usage":{"input_tokens":3,"cache_read_input_tokens":40,"cache_creation_input_tokens":7,"output_tokens":1}}}"#,
            #"{"type":"content_block_delta","delta":{"type":"text_delta","text":"a"}}"#,
            #"{"type":"message_delta","delta":{"stop_reason":"end_turn"},"usage":{"output_tokens":9}}"#, #"{"type":"message_stop"}"#])
        XCTAssertEqual(messages.0, [.named("msg_1"), .delta("a"), .counted(TokenUsage(input: 50, cached: 40, written: 7, output: 9)), .completed])
        let event = #"{"type":"response.completed","response":{"id":"r","service_tier":"priority","usage":{"input_tokens":9,"input_tokens_details":{"cached_tokens":5},"output_tokens":1}}}"#
        XCTAssertEqual(TokenUsage(responsesEvent: event), TokenUsage(input: 9, cached: 5, output: 1, tier: "priority"))
        XCTAssertNil(TokenUsage(responsesEvent: #"{"type":"response.completed","response":{"id":"r"}}"#))
    }

    func testPrices() throws {
        func dollars(_ usage: TokenUsage, _ model: String, _ service: ModelService) -> Double { ModelPrice.dollars(usage, model: model, service: service) ?? -1 }
        let million = TokenUsage(input: 200_000, cached: 100_000, output: 100_000, tier: "default")
        XCTAssertEqual(dollars(million, "gpt-6.1-terra", .openAI), 0.605, accuracy: 1e-9)
        XCTAssertEqual(dollars(TokenUsage(input: 200_000, cached: 100_000, output: 100_000, tier: "priority"), "gpt-6.1-terra", .openAI), 1.21, accuracy: 1e-9)
        XCTAssertEqual(dollars(TokenUsage(input: 100_000, written: 100_000, output: 0), "claude-opus-5-6", .anthropic), 0.5, accuracy: 1e-9)
        XCTAssertEqual(dollars(TokenUsage(input: 200_000, output: 100_000), "claude-haiku-5-5", .anthropic), 0.35, accuracy: 1e-9)
        for model in ModelChoice.offered { XCTAssertGreaterThan(dollars(million, model.id, .openAI), 0, model.id) }
        for model in ModelChoice.claude { XCTAssertGreaterThan(dollars(million, model.id, .anthropic), 0, model.id) }
        let other = try XCTUnwrap(ModelService.find("anthropic", in: ["anthropic": ServiceSettings(baseURL: "https://example.com/v1")]))
        XCTAssertEqual([dollars(million, "claude-opus-5-6", other), dollars(million, "claude-opus-5-6", .openRouter), dollars(million, "typed", .openAI),
                        dollars(TokenUsage(input: 1, output: 1, tier: "flex"), "gpt-6.1-terra", .openAI)], [-1, -1, -1, -1])
        XCTAssertFalse(other.keepsThreads)
        XCTAssertTrue(ModelService.anthropic.keepsThreads)
    }

    func testAMessageThread() throws {
        let config = config(.anthropic, effort: .low)
        func parts(_ thread: MessageThread?) throws -> (URLRequest, [String: Any]) {
            let request = try ServiceWire.request(config, instructions: "rules", turns: turns, thread: thread)
            return (request, jsonBody(request))
        }
        let first = try parts(.new), next = try parts(.after("msg_1")), plain = try parts(nil)
        XCTAssertEqual(first.1["thread"] as? [String: String], ["type": "create"])
        XCTAssertNotNil(first.1["system"])
        XCTAssertEqual(next.1["thread"] as? [String: String], ["type": "continue", "previous_message_id": "msg_1"])
        XCTAssertNil(next.1["system"], "a thread that goes on refuses the instructions")
        for key in ["model", "output_config", "cache_control"] { XCTAssertEqual(first.1[key] as? NSObject, next.1[key] as? NSObject, key) }
        for request in [first.0, next.0] { XCTAssertEqual(request.value(forHTTPHeaderField: "anthropic-beta"), "message-threads-2026-08-12") }
        XCTAssertNil(plain.0.value(forHTTPHeaderField: "anthropic-beta"))
        XCTAssertNil(plain.1["thread"])
        XCTAssertFalse(String(decoding: try XCTUnwrap(first.0.httpBody), as: UTF8.self).components(separatedBy: "cache_control").count > 3)
    }

    func testALostThreadIsToldApartFromAMissingModel() async throws {
        func failure(_ body: String) async throws -> ProviderError? {
            let transport = FakeTransport(json: body, status: 404)
            return await collect(try ServiceClient(config: config(.anthropic), transport: transport).stream(instructions: "", turns: turns, thread: .after("m"))).1
        }
        let lost = try await failure(#"{"type":"error","error":{"type":"not_found_error","message":"x","details":{"error_code":"thread_not_found"}}}"#)
        XCTAssertEqual(lost, .threadRefused("thread_not_found"))
        let missing = try await failure(#"{"type":"error","error":{"type":"not_found_error","message":"thread_ model"}}"#)
        XCTAssertEqual(missing, .modelNotFound)
    }

    /// Fields that are only a convenience are left out for a server that refuses them, from then on.
    func testAServerThatRefusesTheExtras() async throws {
        RefusedFields.reset()
        defer { RefusedFields.reset() }
        let good = FakeTransport(chunks: ["data: {\"choices\":[{\"delta\":{\"content\":\"a\"},\"finish_reason\":\"stop\"}]}\n\n"])
        let transport = SequenceTransport([FakeTransport(json: "{}", status: 400), good])
        let client = try ServiceClient(config: config(.ollama, key: nil), transport: transport)
        for _ in 1...2 {
            let (events, error) = await collect(client.stream(instructions: "", turns: turns))
            XCTAssertEqual(events, [.delta("a"), .completed])
            XCTAssertNil(error)
        }
        let bodies = transport.requests.map { jsonBody($0) }
        XCTAssertEqual(bodies.map { $0["stream_options"] != nil }, [true, false, false])
        XCTAssertEqual(bodies.map { $0["reasoning_effort"] as? String }, ["low", nil, nil])
        XCTAssertEqual(bodies.map { $0["max_tokens"] as? Int }, [4096, 4096, 4096])
    }

    func testAThoughtThatNeverEndsIsAskedOnceMoreWithout() async throws {
        RefusedFields.reset()
        let cut = "data: {\"choices\":[{\"delta\":{\"reasoning_content\":\"hm\"},\"finish_reason\":\"length\"}]}\n\ndata: [DONE]\n\n"
        let good = "data: {\"choices\":[{\"delta\":{\"content\":\"a\"},\"finish_reason\":\"stop\"}]}\n\n"
        let transport = SequenceTransport([FakeTransport(chunks: [cut]), FakeTransport(chunks: [good])])
        let answer = await collect(try ServiceClient(config: config(.lmStudio, key: nil), transport: transport).stream(instructions: "", turns: turns))
        XCTAssertEqual(answer.0, [.delta("a"), .completed])
        XCTAssertEqual(transport.requests.map { jsonBody($0)["reasoning_effort"] as? String }, ["low", "none"])
        let stuck = SequenceTransport([FakeTransport(chunks: [cut])])
        let nothing = await collect(try ServiceClient(config: config(.lmStudio, key: nil), transport: stuck).stream(instructions: "", turns: turns))
        XCTAssertEqual(nothing.1, .outOfRoom)
        XCTAssertEqual(stuck.requests.count, 2)
    }

    func testALocalServerThatDoesNotRun() async throws {
        let transport = FakeTransport(openError: URLError(.cannotConnectToHost))
        let answer = await collect(try ServiceClient(config: config(.ollama, key: nil), transport: transport).stream(instructions: "", turns: turns))
        XCTAssertEqual(answer.1, .unreachable("localhost:11434"))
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
            return try await ModelCheck.run(config(.ollama, key: nil), transport: transport, marker: marker)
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
        let grid = try await ModelCheck.run(ProviderConfig(model: model, apiKey: env["OVC_LIVE_KEY"], effort: ModelChoice.standardEffort(for: model, of: service), service: service))
        print("REAL grid", grid)
    }
}
