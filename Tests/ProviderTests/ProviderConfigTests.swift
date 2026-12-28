import Foundation
import XCTest
@testable import Providers
import OpenVoiceCursorCore

final class ProviderConfigTests: XCTestCase {
    func testAModelAndAKeyAreNeededBeforeAnythingIsSent() {
        XCTAssertNoThrow(try ProviderConfig(model: "gpt-6.1-terra", apiKey: fakeKey).validate())
        for key in [nil, ""] {
            XCTAssertThrowsError(try OpenAIResponsesClient(config: ProviderConfig(model: "gpt-6.1-terra", apiKey: key))) {
                XCTAssertEqual($0 as? ProviderError, .missingKey)
            }
        }
        for model in [" ", "a\nb", String(repeating: "m", count: 201)] {
            XCTAssertThrowsError(try ProviderConfig(model: model, apiKey: fakeKey).validate()) {
                XCTAssertEqual(($0 as? ProviderError)?.code, "invalid_config")
            }
        }
    }

    func testKeyNeverAppearsInDescriptions() {
        let config = ProviderConfig(model: "gpt-6.1-terra", apiKey: fakeKey)
        var dumped = ""
        dump(config, to: &dumped)
        for text in [config.description, config.debugDescription, String(describing: config), String(reflecting: config), dumped] {
            XCTAssertFalse(text.contains(fakeKey))
            XCTAssertFalse(text.contains("secret"))
        }
    }
}

final class VisionCheckTests: XCTestCase {
    struct Scripted: ModelClient {
        let reply: String
        func stream(_ request: TurnRequest) -> ModelStream {
            let (events, c) = AsyncThrowingStream<ModelEvent, Error>.makeStream()
            c.yield(.delta(reply))
            c.yield(.completed)
            c.finish()
            return ModelStream(events: events, cancel: {})
        }
    }

    func testMarkerPicture() {
        let marker = VisionMarker(center: CGPoint(x: 100, y: 80))
        let frame = marker.frame()
        XCTAssertTrue(frame.isValid)
        let i = (80 * marker.width + 100) * 4
        XCTAssertEqual(Array(frame.pixels[i..<i + 4]), [0, 0, 230, 255])
        XCTAssertTrue(marker.accepts(CGPoint(x: 110, y: 70)))
        XCTAssertFalse(marker.accepts(CGPoint(x: 200, y: 80)))
    }

    func testNonCommandReplyFails() async {
        let marker = VisionMarker(center: CGPoint(x: 100, y: 80))
        do {
            try await ProviderFactory.checkVision(client: Scripted(reply: "I see a red square."), marker: marker)
            XCTFail("expected failure")
        } catch {
            XCTAssertEqual((error as? ProviderError)?.code, "vision_check_failed")
        }
    }

    func testAccurateClickPasses() async throws {
        let marker = VisionMarker(center: CGPoint(x: 100, y: 80))
        try await ProviderFactory.checkVision(client: Scripted(reply: "click 101 79 \"Red square\"\n"), marker: marker)
    }

    /// The whole check as the app runs it: one synthetic picture to the disclosed host, and the key only in the header.
    func testTheCheckSendsOnlyTheMarkerToOpenAI() async throws {
        let marker = VisionMarker(center: CGPoint(x: 100, y: 80))
        let config = ProviderConfig(model: "gpt-6.1-terra", apiKey: fakeKey)
        let transport = FakeTransport(chunks: [sse("response.output_text.delta", #""delta":"click 99 82 \"Red square\"""#),
                                               sse("response.completed")])
        try await ProviderFactory.checkVision(config, transport: transport, marker: marker)
        XCTAssertEqual(transport.requests.count, 1)
        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.url?.absoluteString, "https://api.openai.com/v1/responses")
        XCTAssertEqual(request.url?.host, config.destinationHost)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer \(fakeKey)")
        XCTAssertFalse(String(decoding: request.httpBody ?? Data(), as: UTF8.self).contains(fakeKey))
        let content = ((jsonBody(request)["input"] as? [[String: Any]])?.first?["content"] as? [[String: Any]]) ?? []
        XCTAssertEqual(content.count, 2)
        XCTAssertTrue((content.first?["text"] as? String ?? "").contains(VisionMarker.task))
        XCTAssertEqual(content.last?["image_url"] as? String,
                       "data:image/jpeg;base64," + (try ImageEncoder.base64JPEG(marker.frame())))
    }

    func testARejectedKeyFailsTheCheck() async {
        let transport = FakeTransport(json: #"{"error":{"message":"\#(fakeKey)"}}"#, status: 401)
        do {
            try await ProviderFactory.checkVision(ProviderConfig(model: "gpt-6.1-terra", apiKey: fakeKey), transport: transport)
            XCTFail("expected failure")
        } catch {
            XCTAssertEqual(error as? ProviderError, .unauthorized)
            XCTAssertFalse(error.localizedDescription.contains(fakeKey))
        }
    }
}
