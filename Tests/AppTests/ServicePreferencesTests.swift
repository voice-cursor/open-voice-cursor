import Providers
import XCTest
@testable import OpenVoiceCursorApp

/// Another service chosen in the settings file.
@MainActor final class ServicePreferencesTests: XCTestCase {
    private func parse(_ text: String) throws -> Preferences { try Preferences.parse(text).get() }

    func testTheSettingsFileNamesTheService() throws {
        XCTAssertEqual(try parse("{}").service, .openAI)
        let ollama = try parse(#"{"provider": "ollama", "model": "qwen3-vl:8b"}"#)
        XCTAssertEqual(ollama.service, .ollama)
        XCTAssertEqual(ollama.effort, "default")
        XCTAssertEqual(try parse(#"{"provider": "anthropic"}"#).model, "claude-opus-5-6")
        let own = try parse(#"{"provider": "mine", "model": "m", "services": {"mine": {"baseURL": "https://example.com/v1", "protocol": "messages"}}}"#)
        XCTAssertEqual(own.service.wire, .messages)
        XCTAssertTrue(own.service.needsKey)
        XCTAssertEqual(try parse(own.text), own)
        for text in [#"{"provider": "nobody"}"#, #"{"provider": "x", "services": {"x": {"baseURL": "http://example.com/v1"}}}"#] {
            XCTAssertThrowsError(try parse(text))
        }
    }

    func testAKeyStaysWithItsService() async {
        let backend = FakeBackend()
        backend.keychain = "openai-key"
        let model = AppModel(backend: backend)
        model.loadSavedKey()
        XCTAssertNil(model.savePreferences(#"{"provider": "openrouter", "model": "m"}"#))
        XCTAssertEqual(model.draft.service, .openRouter)
        XCTAssertEqual(model.draft.key, "", "the OpenAI key is not for another service")
        model.draft.key = "router-key"
        await model.verifyModel()
        XCTAssertEqual(backend.savedKey(.openRouter), "router-key")
        XCTAssertEqual(backend.keychain, "openai-key")
        XCTAssertNil(model.savePreferences("{}"))
        XCTAssertEqual(model.draft.key, "openai-key")
    }

    func testALocalModelNeedsNoKey() async {
        let backend = FakeBackend(grants: .execute)
        backend.preferences.provider = "ollama"
        backend.preferences.model = "qwen3-vl:8b"
        backend.preferences.effort = "default"
        backend.grid = .thousandths
        let model = AppModel(backend: backend)
        let isOpen = await model.open(.typing)
        XCTAssertTrue(isOpen)
        XCTAssertEqual(backend.liveRequests.first?.config.service, .ollama)
        XCTAssertEqual(backend.liveRequests.first?.config.grid, .thousandths)
        XCTAssertNil(backend.liveRequests.first?.hearing)
        // Loading a local model to check it again at every launch would take a minute.
        let next = AppModel(backend: backend)
        next.loadSavedKey()
        XCTAssertEqual(next.vision, .passed)
        await model.toggleTalk()
        XCTAssertEqual(model.notice?.contains("Set up a voice model"), true)
    }
}
