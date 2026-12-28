import XCTest
@testable import OpenVoiceCursorApp

final class SpeechHintsTests: XCTestCase {
    func testLanguagesAreShortCodesInTheOrderOfTheSystem() {
        XCTAssertEqual(SpeechHints.languages(preferred: ["en-CN", "zh-Hans-CN"], keyboards: ["en", "zh-Hans", "pt-BR"]), ["en", "zh", "pt"])
        XCTAssertEqual(SpeechHints.languages(preferred: ["fil-PH", "haw-US", "", "de"], keyboards: []), ["de"], "no two-letter code, no hint")
        XCTAssertEqual(SpeechHints.languages(preferred: ["en", "fr", "de", "es", "it", "ja"], keyboards: ["ko"]).count, SpeechHints.maxLanguages)
        XCTAssertEqual(SpeechHints.languages(preferred: [], keyboards: []), [])
    }

    func testKeywordsAreTheNamesOnceEach() {
        XCTAssertEqual(SpeechHints.keywords(["Finder", " Notes ", "Finder", "", "微信"]), ["Finder", "Notes", "微信"])
        XCTAssertEqual(SpeechHints.keywords((0..<90).map { "App \($0)" }).count, SpeechHints.maxKeywords)
    }

    func testKeywordsStayWithinTheirLengths() {
        let longest = String(repeating: "a", count: SpeechHints.maxKeywordLength)
        XCTAssertEqual(SpeechHints.keywords([longest + "a", longest, "Notes"]), [longest, "Notes"])
        let many = SpeechHints.keywords((10..<50).map { "\($0)" + String(repeating: "x", count: 38) })
        XCTAssertEqual(many.count, SpeechHints.maxKeywordsLength / 40)
    }

    func testASessionGetsTheHintsAsASentence() {
        XCTAssertEqual(SpeechHints.prompt(languages: ["Chinese", "English"], apps: ["Finder", "Notes"]),
                       "The speaker uses Chinese and English. Apps open on their computer: Finder, Notes.")
        XCTAssertNil(SpeechHints.prompt(languages: [], apps: []))
    }
}
