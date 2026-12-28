import Foundation
import XCTest
@testable import Providers
import OpenVoiceCursorCore

final class OpenAIResponsesTests: XCTestCase {
    override func setUp() { TierMemory.reset() }
    override func tearDown() { TierMemory.reset() }

    private func client(_ transport: FakeTransport) throws -> OpenAIResponsesClient {
        try OpenAIResponsesClient(config: ProviderConfig(model: "gpt-6.1-terra", apiKey: fakeKey), transport: transport)
    }

    func testRequestFormat() async throws {
        let transport = FakeTransport(chunks: [sse("response.completed")])
        _ = await collect(try client(transport).stream(sampleRequest()))
        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.url?.absoluteString, "https://api.openai.com/v1/responses")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer \(fakeKey)")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "text/event-stream")
        let body = jsonBody(request)
        XCTAssertEqual(body["model"] as? String, "gpt-6.1-terra")
        XCTAssertEqual(body["stream"] as? Bool, true)
        XCTAssertEqual(body["store"] as? Bool, false)
        XCTAssertEqual(body["service_tier"] as? String, "fast")
        XCTAssertEqual((body["reasoning"] as? [String: Any])?["effort"] as? String, "low")
        XCTAssertTrue((body["instructions"] as? String ?? "").contains(Command.instructions))
        XCTAssertFalse((body["instructions"] as? String ?? "").contains("exactly one command"))
        let content = (((body["input"] as? [[String: Any]])?.first)?["content"] as? [[String: Any]]) ?? []
        XCTAssertEqual(content.map { $0["type"] as? String }, ["input_text", "input_image"])
        XCTAssertTrue((content[0]["text"] as? String ?? "").contains("8 x 6 pixels"))
        XCTAssertTrue((content[1]["image_url"] as? String ?? "").hasPrefix("data:image/jpeg;base64,/9j/"))
        XCTAssertFalse(String(decoding: request.httpBody ?? Data(), as: UTF8.self).contains(fakeKey))
    }

    func testTheModelCheckNeverUsesTheReasoningEffort() async throws {
        XCTAssertEqual(ProviderConfig(model: "custom-model").effort, .standard)
        XCTAssertEqual([ReasoningEffort.standard, .noReasoning].map(\.rawValue), ["low", "none"])
        let transport = FakeTransport(chunks: [sse("response.completed")])
        let config = ProviderConfig(model: "custom-model", apiKey: fakeKey, effort: .noReasoning)
        _ = await collect(try OpenAIResponsesClient(config: config, transport: transport).stream(sampleRequest()))
        let body = jsonBody(try XCTUnwrap(transport.requests.first))
        XCTAssertEqual((body["reasoning"] as? [String: Any])?["effort"] as? String, "low")
    }

    func testStreamsEveryDeltaUntilTheReplyEnds() async throws {
        // Several command lines in one reply, split across SSE events and TCP chunks, with CRLF.
        let stream = sse("response.created") +
            sse("response.output_text.delta", #""delta":"click 120 48 \"Fi""#) +
            sse("response.output_text.delta", #""delta":"le\"\nkey cm""#) +
            sse("response.output_text.delta", #""delta":"d+s\n""#) +
            ": keep-alive comment\n\n" +
            sse("response.output_text.done", #""text":"ignored""#) +
            sse("response.completed", #""response":{"status":"completed"}"#)
        let crlf = stream.replacingOccurrences(of: "\n", with: "\r\n")
        let pieces = stride(from: 0, to: crlf.utf8.count, by: 7).map { i -> String in
            let bytes = Array(crlf.utf8)
            return String(decoding: bytes[i..<min(i + 7, bytes.count)], as: UTF8.self)
        }
        let transport = FakeTransport(chunks: pieces)
        let (events, error) = await collect(try client(transport).stream(sampleRequest()))
        XCTAssertNil(error)
        XCTAssertEqual(events, [.delta("click 120 48 \"Fi"), .delta("le\"\nkey cm"), .delta("d+s\n"), .completed])
        let text = events.compactMap { if case .delta(let d) = $0 { return d } else { return nil } }.joined()
        XCTAssertEqual(text.split(separator: "\n"), ["click 120 48 \"File\"", "key cmd+s"])
    }

    func testIncompleteBecomesTruncated() async throws {
        let transport = FakeTransport(chunks: [sse("response.output_text.delta", #""delta":"click 1""#),
                                               sse("response.incomplete", #""response":{"incomplete_details":{"reason":"max_output_tokens"}}"#)])
        let (events, error) = await collect(try client(transport).stream(sampleRequest()))
        XCTAssertNil(error)
        XCTAssertEqual(events, [.delta("click 1"), .truncated("max_output_tokens")])
    }

    func testFailureEvents() async throws {
        let failed = FakeTransport(chunks: [sse("response.failed", #""response":{"error":{"code":"server_error"}}"#)])
        let (_, e1) = await collect(try client(failed).stream(sampleRequest()))
        XCTAssertEqual(e1, .server(status: 500))
        let limited = FakeTransport(chunks: [sse("error", #""error":{"code":"rate_limit_exceeded"}"#)])
        let (_, e2) = await collect(try client(limited).stream(sampleRequest()))
        XCTAssertEqual(e2, .rateLimited(retryAfter: nil))
        let refusal = FakeTransport(chunks: [sse("response.refusal.delta", #""delta":"no""#)])
        let (_, e3) = await collect(try client(refusal).stream(sampleRequest()))
        XCTAssertEqual(e3?.code, "refused")
        let garbage = FakeTransport(chunks: ["data: {not json\n\n"])
        let (_, e4) = await collect(try client(garbage).stream(sampleRequest()))
        XCTAssertEqual(e4?.code, "invalid_response")
    }

    func testStreamThatEndsEarlyDropsTheRest() async throws {
        let transport = FakeTransport(chunks: [sse("response.output_text.delta", #""delta":"click 1 2 \"A\"\nkey""#)])
        let (events, error) = await collect(try client(transport).stream(sampleRequest()))
        XCTAssertEqual(events, [.delta("click 1 2 \"A\"\nkey")])
        XCTAssertEqual(error, .streamEnded)
        let dropped = FakeTransport(chunks: [sse("response.output_text.delta", #""delta":"x""#)], failure: URLError(.networkConnectionLost))
        let (_, e2) = await collect(try client(dropped).stream(sampleRequest()))
        XCTAssertEqual(e2, .streamEnded)
    }

    func testCancelEndsTheStreamAndDeliversNothingMore() async throws {
        let transport = FakeTransport(chunks: [sse("response.output_text.delta", #""delta":"click 5 5 \"OK\"\n""#)], hang: true)
        let stream = try client(transport).stream(sampleRequest())
        var iterator = stream.events.makeAsyncIterator()
        let first = try await iterator.next()
        XCTAssertEqual(first, .delta("click 5 5 \"OK\"\n"))
        stream.cancel()
        do {
            let next = try await iterator.next()
            XCTAssertNil(next, "no event may arrive after cancel")
            XCTFail("expected a cancellation error")
        } catch {
            XCTAssertEqual(error as? ProviderError, .cancelled)
        }
        stream.cancel() // idempotent
    }

    func testHTTPErrorsAreDistinctAndNeverEchoTheBody() async throws {
        let secretBody = #"{"error":{"message":"Incorrect API key provided: sk-test-0123456789-secret","code":"invalid_api_key"}}"#
        let cases: [(Int, [String: String], String, ProviderError)] = [
            (401, [:], secretBody, .unauthorized),
            (403, [:], "{}", .forbidden),
            (404, [:], "{}", .modelNotFound),
            (400, [:], "{}", .badRequest(status: 400)),
            (429, ["Retry-After": "7"], #"{"error":{"code":"rate_limit_exceeded"}}"#, .rateLimited(retryAfter: 7)),
            (429, [:], #"{"error":{"code":"insufficient_quota"}}"#, .quotaExceeded),
            (500, [:], "oops", .server(status: 500)),
            (503, [:], "", .server(status: 503)),
            (302, ["Location": "https://elsewhere.example"], "", .redirectRefused),
        ]
        for (status, headers, body, expected) in cases {
            let transport = FakeTransport(json: body, status: status, headers: headers)
            let (events, error) = await collect(try client(transport).stream(sampleRequest()))
            XCTAssertEqual(events, [])
            XCTAssertEqual(error, expected, "status \(status)")
            let message = error?.localizedDescription ?? ""
            XCTAssertFalse(message.contains("sk-"), "status \(status)")
            XCTAssertFalse(message.contains("Incorrect"), "status \(status)")
        }
        let timeout = FakeTransport(openError: URLError(.timedOut))
        let (_, e1) = await collect(try client(timeout).stream(sampleRequest()))
        XCTAssertEqual(e1, .timeout)
        let offline = FakeTransport(openError: URLError(.notConnectedToInternet))
        let (_, e2) = await collect(try client(offline).stream(sampleRequest()))
        XCTAssertEqual(e2, .network)
    }

    func testOversizedReplyIsRejected() async throws {
        let big = String(repeating: "a", count: 70_000)
        let chunks = (0..<4).map { _ in sse("response.output_text.delta", "\"delta\":\"\(big)\"") }
        let (_, error) = await collect(try client(FakeTransport(chunks: chunks)).stream(sampleRequest()))
        XCTAssertEqual(error?.code, "invalid_response")
    }
}

final class SSEParserTests: XCTestCase {
    func testChunksSplitAnywhereIncludingInsideUTF8() throws {
        let text = "event: a\ndata: {\"t\":\"caf\u{00E9} \u{1F600}\"}\n\ndata: line1\ndata: line2\r\n\r\n: comment\n\ndata: tail-without-blank-line"
        var parser = SSEParser()
        var events: [SSEParser.Event] = []
        for byte in Data(text.utf8) { events += try parser.feed(Data([byte])) }
        XCTAssertEqual(events, [SSEParser.Event(name: "a", data: "{\"t\":\"caf\u{00E9} \u{1F600}\"}"),
                                SSEParser.Event(name: nil, data: "line1\nline2")])
    }

    func testOverlongLineThrows() {
        var parser = SSEParser(maxLineBytes: 16)
        XCTAssertThrowsError(try parser.feed(Data(String(repeating: "x", count: 32).utf8)))
    }
}
