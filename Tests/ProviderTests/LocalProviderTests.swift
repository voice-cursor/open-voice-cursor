import CoreGraphics
import Foundation
import XCTest
@testable import Providers

final class LocalProviderTests: XCTestCase {
    func testLocalProviderUsesFixedLoopbackEndpointAndValidatesPort() {
        for port in [1, 8080, 11434, 65535] {
            let provider = ModelProvider.local(port: port)
            XCTAssertNoThrow(try provider.validate(), "port \(port)")
            XCTAssertEqual(provider.endpoint?.absoluteString, "http://127.0.0.1:\(port)/v1/chat/completions")
            XCTAssertEqual(provider.destinationHost, "127.0.0.1")
            XCTAssertEqual(provider.destinationAddress, "127.0.0.1:\(port)")
            XCTAssertFalse(provider.requiresKey)
            XCTAssertEqual(provider.wireFormat, .chatCompletions)
            XCTAssertFalse(provider.usesWebSocket)
            XCTAssertFalse(provider.supportsReasoning)
            XCTAssertFalse(provider.supportsServiceTier)
            XCTAssertFalse(provider.supportsWarmUp)
            XCTAssertFalse(provider.supportsVoice)
            XCTAssertEqual(provider.requestTimeout, 300)
        }
        for badPort in [0, -1, 65536, 100_000] {
            let provider = ModelProvider.local(port: badPort)
            XCTAssertNil(provider.endpoint)
            XCTAssertThrowsError(try provider.validate(), "port \(badPort)") {
                XCTAssertEqual(($0 as? ProviderError)?.code, "invalid_config")
            }
        }
    }

    func testLocalConfigRequiresNoKeyAndDropsAnySuppliedKey() throws {
        let config = ProviderConfig(provider: .local(port: 8080), model: "qwen2.5-vl", apiKey: "sk-should-not-stick")
        XCTAssertNil(config.apiKey)
        XCTAssertEqual(config.destinationHost, "127.0.0.1")
        XCTAssertEqual(config.endpoint?.absoluteString, "http://127.0.0.1:8080/v1/chat/completions")
        XCTAssertNoThrow(try config.validate())
    }

    func testLocalConfigValidateReportsActualProblem() {
        XCTAssertThrowsError(try ProviderConfig(provider: .local(port: 0), model: "qwen-vl").validate()) {
            XCTAssertEqual($0 as? ProviderError, .invalidConfig("The local server port must be between 1 and 65535."))
        }
        XCTAssertThrowsError(try ProviderConfig(provider: .local(port: 70_000), model: "").validate()) {
            XCTAssertEqual($0 as? ProviderError, .invalidConfig("The local server port must be between 1 and 65535."))
        }
        for badModel in [" ", "a\nb", String(repeating: "m", count: 201)] {
            XCTAssertThrowsError(try ProviderConfig(provider: .local(port: 8080), model: badModel).validate()) {
                XCTAssertEqual($0 as? ProviderError, .invalidConfig("The model name is empty or not valid."))
            }
        }
    }

    func testCoordinateSpaceScalingAndValidation() {
        let size = CGSize(width: 1280, height: 800)

        // Pixels: unchanged.
        let px = CoordinateSpace.pixels.pointToPixels(x: 640, y: 400, imageSize: size)
        XCTAssertEqual(px?.x, 640)
        XCTAssertEqual(px?.y, 400)
        let pxRect = CoordinateSpace.pixels.rectToPixels(CGRect(x: 10, y: 20, width: 300, height: 200), imageSize: size)
        XCTAssertEqual(pxRect, CGRect(x: 10, y: 20, width: 300, height: 200))

        // Thousandths: scaled to actual image dimensions, 1000 maps to last valid pixel.
        let mid = CoordinateSpace.thousandths.pointToPixels(x: 500, y: 250, imageSize: size)
        XCTAssertEqual(mid?.x, 640)
        XCTAssertEqual(mid?.y, 200)
        let origin = CoordinateSpace.thousandths.pointToPixels(x: 0, y: 0, imageSize: size)
        XCTAssertEqual(origin?.x, 0)
        XCTAssertEqual(origin?.y, 0)
        let edge = CoordinateSpace.thousandths.pointToPixels(x: 1000, y: 1000, imageSize: size)
        XCTAssertEqual(edge?.x, 1279)
        XCTAssertEqual(edge?.y, 799)

        // Non-finite or outside 0...1000 are rejected.
        for (x, y) in [(-1.0, 500.0), (500.0, -0.1), (1000.1, 500.0), (500.0, 1001.0),
                       (Double.nan, 500.0), (500.0, Double.infinity), (-Double.infinity, 0.0)] {
            XCTAssertNil(CoordinateSpace.thousandths.pointToPixels(x: x, y: y, imageSize: size), "(\(x), \(y))")
        }

        // Rect scaling and rejection.
        let rect = CoordinateSpace.thousandths.rectToPixels(CGRect(x: 100, y: 200, width: 500, height: 250), imageSize: size)
        XCTAssertEqual(rect, CGRect(x: 128, y: 160, width: 640, height: 200))
        XCTAssertNil(CoordinateSpace.thousandths.rectToPixels(CGRect(x: -10, y: 0, width: 100, height: 100), imageSize: size))
        XCTAssertNil(CoordinateSpace.thousandths.rectToPixels(CGRect(x: 900, y: 0, width: 200, height: 100), imageSize: size))
    }

    func testChatCompletionsParserHandlesSplitChunksCommentsReasoningAndDone() throws {
        let stream = """
        : keep-alive comment\r
        \r
        data: {"choices":[{"delta":{"role":"assistant","reasoning_content":"let me think"},"finish_reason":null}]}\r
        \r
        data: {"choices":[{"delta":{"content":"click 50"},"finish_reason":null}]}\r
        \r
        : another comment\r
        data: {"choices":[{"delta":{"reasoning_content":"still thinking","content":"0 250\\n"},"finish_reason":null}]}\r
        \r
        data: {"choices":[{"delta":{},"finish_reason":"stop"}]}\r
        \r
        data: [DONE]\r
        \r
        """
        let bytes = Array(stream.utf8)
        var parser = ChatCompletionsParser()
        var events: [ChatCompletionsParser.Event] = []
        // Feed in tiny 5-byte chunks so lines and UTF-8 / JSON tokens split across boundaries.
        for start in stride(from: 0, to: bytes.count, by: 5) {
            let chunk = Data(bytes[start..<min(start + 5, bytes.count)])
            events += try parser.feed(chunk)
        }
        events += try parser.finish()
        XCTAssertEqual(events, [
            .delta("click 50"),
            .delta("0 250\n"),
            .finished(reason: "stop"),
            .done,
        ])
    }

    func testToolCallsAreOptInAndHandleSplitUTF8() throws {
        let stream = #"data: {"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"name":"type","arguments":"{\"text\":\"☂\"}"}}]}}]}"# + "\r\n"
        var parser = ChatCompletionsParser(expectsToolCall: true)
        let events = try stream.utf8.flatMap { try parser.feed(Data([$0])) }
        XCTAssertEqual(events, [.toolDelta(name: "type", arguments: #"{"text":"☂"}"#)])
        let malformed = Data((#"data: {"choices":[{"delta":{"content":"done","tool_calls":[{}]}}]}"# + "\n").utf8)
        var plain = ChatCompletionsParser()
        XCTAssertEqual(try plain.feed(malformed), [.delta("done")])
        XCTAssertThrowsError(try parser.feed(malformed))
    }

    func testChatCompletionsParserRejectsMalformedJSONAndMapsServerErrors() {
        var parser = ChatCompletionsParser()
        XCTAssertThrowsError(try parser.feed(Data("data: {not json\n\n".utf8))) {
            XCTAssertEqual(($0 as? ProviderError)?.code, "invalid_response")
        }
        var errParser = ChatCompletionsParser()
        XCTAssertThrowsError(try errParser.feed(Data("data: {\"error\":{\"code\":\"server_error\"}}\n\n".utf8))) {
            XCTAssertEqual($0 as? ProviderError, .server(status: 500))
        }
    }

    func testRefusedLocalConnectionMapsToClearUnreachableError() {
        let error = ProviderError.from(URLError(.cannotConnectToHost), localAddress: "127.0.0.1:8080")
        XCTAssertEqual(error, .unreachable("127.0.0.1:8080"))
        XCTAssertEqual(error.code, "unreachable")
        XCTAssertTrue(error.localizedDescription.contains("127.0.0.1:8080"))
        XCTAssertTrue(error.localizedDescription.lowercased().contains("not reachable"))
    }
}
