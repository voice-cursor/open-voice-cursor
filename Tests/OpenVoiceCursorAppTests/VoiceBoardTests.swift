import Providers
import XCTest
@testable import OpenVoiceCursorApp

/// Choosing what hears the user.
@MainActor final class VoiceBoardTests: XCTestCase {
    func testAServiceIsTriedBeforeItIsChosen() async {
        let backend = FakeBackend(), model = await connectedModel(backend)
        backend.voiceError = ProviderError.unauthorized
        let failed = await model.voices.use(.deepgram, key: "bad")
        XCTAssertFalse(failed)
        XCTAssertEqual(model.voices.problem, .init(service: "deepgram", words: "Deepgram did not accept this key."))
        XCTAssertEqual(model.preferences.voice?.provider, "openai", "a failed choice changes nothing")
        XCTAssertFalse(model.hasVoiceKey(.deepgram))
        backend.voiceError = nil
        let worked = await model.voices.use(.deepgram, key: " good ")
        XCTAssertTrue(worked)
        XCTAssertEqual(model.hearing, Hearing(service: .deepgram, key: "good"))
        XCTAssertEqual(backend.preferences.voice, VoiceSettings(provider: "deepgram"))
        model.voices.forget(.deepgram)
        XCTAssertFalse(model.canSpeak)
        XCTAssertNil(model.setupNeeded, "a lost key does not bring the setup back")
    }

    func testThisMacListensInOneLanguage() async {
        let backend = FakeBackend(), model = await connectedModel(backend)
        backend.macHears = true
        let worked = await model.voices.useMac("zh-CN")
        XCTAssertTrue(worked)
        XCTAssertEqual(backend.installed, ["zh-CN"])
        XCTAssertEqual(model.hearing, Hearing(service: .mac, language: "zh-CN"))
        backend.installError = ProviderError.invalidConfig("No connection.")
        let failed = await model.voices.useMac("en-US")
        XCTAssertFalse(failed)
        XCTAssertEqual(model.hearing?.language, "zh-CN")
    }

    func testOnlyAMainModelThatHearsCanBeUsedAgain() async {
        let backend = FakeBackend(), model = await connectedModel(backend)
        XCTAssertEqual(model.voices.sameAsModel, .openAI)
        model.draft = ProviderDraft(service: .ollama, model: "m", effort: nil)
        XCTAssertNil(model.voices.sameAsModel)
    }

    func testTheSettingsFileNamesTheVoice() throws {
        let own = try Preferences.parse(#"{"voice": {"provider": "mac", "language": "zh-CN"}}"#).get()
        XCTAssertEqual(own.voice, VoiceSettings(provider: "mac", language: "zh-CN"))
        XCTAssertEqual(try Preferences.parse(own.text).get(), own)
        XCTAssertNil(try Preferences.parse("{}").get().voice)
        XCTAssertThrowsError(try Preferences.parse(#"{"voice": {"provider": "nobody"}}"#).get())
    }

    func testTheLikelyLanguageIsOneThatIsOffered() {
        XCTAssertEqual(SpeechHints.likely(of: ["xx-XX"]), "xx-XX")
        XCTAssertNil(SpeechHints.likely(of: []))
    }
}
