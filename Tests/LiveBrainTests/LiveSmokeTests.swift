import XCTest
@testable import LiveBrain

/// One real request on the synthetic image. Runs only with OVC_LIVE_SMOKE=1 and OPENAI_API_KEY set.
final class LiveSmokeTests: XCTestCase {
    func testSyntheticImageFirstDelta() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard environment["OVC_LIVE_SMOKE"] == "1", let key = environment["OPENAI_API_KEY"], !key.isEmpty else {
            throw XCTSkip("Set OVC_LIVE_SMOKE=1 and OPENAI_API_KEY to run")
        }
        let frame = SyntheticScreen.frame()
        let options = LiveOptions()
        let body = LiveAPI.body(options: options, history: [["role": "user", "content": "Instruction: click the blue button."]],
                                words: nil, frame: frame)
        let request = try LiveAPI.request(options: options, key: key, body: body)
        let start = nowMs()
        let first = FirstBox()
        var lines: [String] = []
        try await LiveAPI.read(request, log: nil, onFirst: { first.mark(nowMs() - start) }) { lines.append($0) }
        let total = nowMs() - start
        let parsed = lines.first.flatMap { try? Step(line: $0) }
        print(String(format: "LIVE_BRAIN_SMOKE first_delta_ms=%.0f total_ms=%.0f lines=%d first_verb=%@",
                     first.value ?? -1, total, lines.count, parsed?.verb ?? "unparsed"))
        XCTAssertNotNil(first.value)
        XCTAssertNotNil(parsed)
    }
}

final class FirstBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Double?
    func mark(_ value: Double) { lock.withLock { if stored == nil { stored = value } } }
    var value: Double? { lock.withLock { stored } }
}
