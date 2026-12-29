import XCTest
@testable import OpenVoiceCursorApp

@MainActor final class UpdateCheckTests: XCTestCase {
    func testOnlyAHigherVersionIsNewer() {
        let release = Release(tag: "v0.10.0")
        XCTAssertEqual(["0.9.9", "0.2.1", "0.10.0", "0.10.1", "1.0.0", "unknown", ""].map { release?.isNewer(than: $0) },
                       [true, true, false, false, false, false, false])
    }

    func testReadsWhatGitHubAnswers() {
        let release = Release(answer: Data(#"{"tag_name":"v0.3.0","html_url":"https://example.com/other"}"#.utf8))
        XCTAssertEqual(release?.page.absoluteString, "https://github.com/voice-cursor/open-voice-cursor/releases/tag/v0.3.0")
        for tag in ["0.3.0", "v0.3", "v0.3.0-beta", "v0.3.0/../..", "v0..1", "nightly"] { XCTAssertNil(Release(tag: tag), tag) }
        XCTAssertNil(Release(answer: Data(#"{"message":"rate limit"}"#.utf8)))
    }

    func testLooksOnceADayAndSoonerAfterAFailure() async {
        var now = Date(timeIntervalSince1970: 0), calls = 0
        var release = Release(tag: "v0.3.0")
        let updates = UpdateCheck(installed: "0.2.1", now: { now }) {
            calls += 1
            guard let release else { throw URLError(.notConnectedToInternet) }
            return release
        }
        await updates.lookIfDue()
        await updates.lookIfDue()
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(updates.newer?.version, "0.3.0")
        release = nil
        now += UpdateCheck.pause
        await updates.lookIfDue()
        XCTAssertEqual(updates.state, .failed)
        XCTAssertEqual(updates.newer?.version, "0.3.0", "known already")
        now += UpdateCheck.shortPause
        release = Release(tag: "v0.2.1")
        await updates.lookIfDue()
        XCTAssertEqual([calls], [3])
        XCTAssertNil(updates.newer)
        await updates.look()
        XCTAssertEqual(calls, 4, "the button does not wait for the next day")
    }
}
