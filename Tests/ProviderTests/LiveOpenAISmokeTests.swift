import Foundation
import XCTest
import Providers

/// Check Model against the real OpenAI Responses API, with the synthetic picture only.
/// Skipped unless OVC_LIVE_OPENAI=1 and OPENAI_API_KEY are set.
final class LiveOpenAISmokeTests: XCTestCase {
    func testCheckModel() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["OVC_LIVE_OPENAI"] == "1", let key = env["OPENAI_API_KEY"], !key.isEmpty else {
            throw XCTSkip("Set OVC_LIVE_OPENAI=1 and OPENAI_API_KEY to run")
        }
        try await ProviderFactory.checkVision(ProviderConfig(model: "gpt-6.1-terra", apiKey: key))
    }
}
