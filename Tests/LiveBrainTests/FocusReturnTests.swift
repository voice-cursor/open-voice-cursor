import XCTest
import OpenVoiceCursorCore
@testable import LiveBrain

/// The wait between Send and the first look, on a made-up clock: early only on proof, never longer than before.
final class FocusReturnTests: XCTestCase {
    /// Steps 5 ms at a time. The screen is checked every 100 ms from `firstCheck` on, like the real capture.
    private func run(heldUntil: Double, firstCheck: Double?, heldAgain: ClosedRange<Double>? = nil)
        -> (at: Double, verdict: FocusReturn.Verdict, checkedAt: Double) {
        var focus = FocusReturn(sentAt: 1000), now = 1000.0
        while true {
            var checked = -50.0 + 1000
            if let firstCheck, now >= 1000 + firstCheck { checked = 1000 + firstCheck + ((now - 1000 - firstCheck) / 100).rounded(.down) * 100 }
            let held = now < 1000 + heldUntil || heldAgain?.contains(now - 1000) == true
            let verdict = focus.check(now: now, held: held, checkedAt: checked)
            if verdict != .wait { return (now - 1000, verdict, checked - 1000) }
            now += 5
        }
    }

    func testGoesOnAsSoonAsAPictureFromAfterTheReturnIsThere() {
        for first in stride(from: 0.0, to: 100, by: 10) {
            let result = run(heldUntil: 0, firstCheck: first)
            XCTAssertEqual(result.verdict, .confirmed)
            XCTAssertGreaterThanOrEqual(result.checkedAt, FocusReturn.settle, "first check at \(first)")
            XCTAssertLessThan(result.at, FocusReturn.limit)
        }
    }

    func testALateReturnMovesTheRequiredPictureToo() {
        let result = run(heldUntil: 80, firstCheck: 50)
        XCTAssertEqual(result.verdict, .confirmed)
        XCTAssertEqual(result.checkedAt, 150, "the check at 50 ms came before the return")
    }

    func testTakingTheKeyboardAgainStartsOver() {
        let result = run(heldUntil: 0, firstCheck: 50, heldAgain: 30...60)
        XCTAssertEqual(result.checkedAt, 150)
    }

    func testWaitsNoLongerThanTheLimitWithoutProof() {
        for (held, check) in [(1000.0, 10.0), (0.0, nil)] as [(Double, Double?)] {
            let result = run(heldUntil: held, firstCheck: check)
            XCTAssertEqual(result.verdict, .timedOut)
            XCTAssertEqual(result.at, FocusReturn.limit)
        }
    }
}

/// The same wait in the brain, with a fake keyboard and screen.
@MainActor final class FocusWaitTests: XCTestCase {
    private final class StalledFrames: LiveFrameSource, @unchecked Sendable {
        let latest: LiveFrame? = makeFrame(id: 1)
        let checkedAt = 0.0
    }

    private func wait(_ desktop: FakeDesktop, _ frames: LiveFrameSource = FakeFrames(makeFrame(id: 1)),
                      during: (LiveBrain) -> Void = { _ in }) async -> (ready: Bool, ms: Double) {
        let brain = LiveBrain(options: LiveOptions(), key: "k", frames: frames, desktop: desktop, sink: RecordingSink(), log: nil,
                              onEvent: { _ in }, reader: { _, _, _, _ in })
        let start = nowMs(), ticket = brain.holdForTyping()
        let wait = Task { await brain.waitForFocus(sentAt: start, ticket: ticket) }
        await Task.yield()
        during(brain)
        return (await wait.value, nowMs() - start)
    }

    func testEarlyWhenTheKeyboardIsBack() async {
        let result = await wait(FakeDesktop())
        XCTAssertTrue(result.ready)
        XCTAssertGreaterThanOrEqual(result.ms, FocusReturn.settle)
        XCTAssertLessThan(result.ms, 150)
    }

    func testFullWaitWhenOpenVoiceCursorKeepsTheKeyboardIsInFrontOrTheScreenStalls() async {
        let keyboard = FakeDesktop(), front = FakeDesktop()
        keyboard.ownsKeyboard = true
        front.front = (getpid(), nil)
        for result in [await wait(keyboard), await wait(front), await wait(FakeDesktop(), StalledFrames())] {
            XCTAssertFalse(result.ready)
            XCTAssertGreaterThanOrEqual(result.ms, FocusReturn.limit)
        }
    }

    func testAStopEndsTheWait() async {
        let desktop = FakeDesktop()
        desktop.ownsKeyboard = true
        let result = await wait(desktop) { $0.gate.advance(stop: true) }
        XCTAssertFalse(result.ready)
        XCTAssertLessThan(result.ms, 100)
    }
}
