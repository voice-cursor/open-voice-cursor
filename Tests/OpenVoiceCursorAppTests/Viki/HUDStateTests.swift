import CoreGraphics
import Providers
import XCTest
@testable import OpenVoiceCursorApp

final class HUDStateTests: XCTestCase {
    func testATaskWalksThroughItsStates() {
        var hud = HUDState()
        XCTAssertEqual(hud.phase, .ready)
        hud.voice(listening: true)
        XCTAssertEqual(hud.phase, .listening)
        hud.apply(SessionEvent(.started, run: 1, note: "Open the File menu"))
        XCTAssertEqual(hud.phase, .working)
        XCTAssertEqual(hud.detail, "“Open the File menu”")
        XCTAssertTrue(hud.isActive)
        hud.apply(SessionEvent(.titled, run: 1, note: "File menu"))
        XCTAssertEqual(hud.name, "File menu")
        XCTAssertEqual(hud.phase, .working)
        hud.apply(SessionEvent(.finished, run: 1, note: "The File menu is open."))
        XCTAssertEqual(hud.phase, .done)
        XCTAssertEqual(hud.detail, "The File menu is open.")
        XCTAssertFalse(hud.isActive)
    }

    func testAPauseStaysUntilANewRun() {
        var hud = HUDState()
        hud.apply(SessionEvent(.started, run: 3))
        hud.apply(SessionEvent(.paused, run: 3, note: "You pressed Esc."))
        XCTAssertEqual(hud.phase, .paused)
        XCTAssertEqual(hud.detail, "You pressed Esc.")
        XCTAssertTrue(hud.isResumable)
        XCTAssertFalse(hud.isActive)

        // Late events from the same run never resume it.
        hud.apply(SessionEvent(.titled, run: 3, note: "Late"))
        hud.apply(SessionEvent(.finished, run: 3))
        hud.voice(listening: true)
        XCTAssertEqual(hud.phase, .paused)

        hud.apply(SessionEvent(.started, run: 4, note: "Try again"))
        XCTAssertEqual(hud.phase, .working)
    }

    func testOnlyAFailedOrPausedTaskCanGoOn() {
        for (kind, phase, resumable) in [(SessionEvent.Kind.failed, HUDState.Phase.failed, true), (.paused, .paused, true), (.stopped, .stopped, false),
                                         (.asked, .asking, false), (.answered, .answered, false), (.finished, .done, false)] {
            var hud = HUDState()
            hud.apply(SessionEvent(.started, run: 1))
            hud.apply(SessionEvent(kind, run: 1, note: "Why"))
            XCTAssertEqual(hud.phase, phase)
            XCTAssertEqual(hud.detail, "Why")
            XCTAssertEqual(hud.isResumable, resumable, "\(kind)")
            XCTAssertFalse(hud.isActive)
        }
    }

    func testTalkDoesNotHideAQuestion() {
        var hud = HUDState()
        hud.apply(SessionEvent(.asked, run: 1, note: "Which one?"))
        hud.voice(listening: true)
        XCTAssertEqual(hud.phase, .asking)
        XCTAssertEqual(hud.detail, "Which one?")
    }

    func testVoiceLeavesAnOpenTaskAsItIs() {
        var hud = HUDState()
        hud.apply(SessionEvent(.started, run: 1, note: "Open Notes"))
        let before = hud
        hud.voice(listening: true)
        XCTAssertEqual(hud, before)
        hud.voice(listening: false)
        XCTAssertEqual(hud, before)
    }

    func testAnAnswerEndsTheRunAndKeepsTheWholeText() {
        var hud = HUDState()
        hud.apply(SessionEvent(.started, run: 1, note: "Summarize this page"))
        let summary = String(repeating: "A long summary line.\n", count: 40)
        hud.apply(SessionEvent(.answered, run: 1, note: summary))
        XCTAssertEqual(hud.phase, .answered)
        XCTAssertEqual(hud.detail, summary)
        XCTAssertFalse(hud.isActive)
        XCTAssertFalse(hud.isResumable)
        hud.voice(listening: true)
        hud.voice(listening: false)
        XCTAssertEqual(hud.detail, summary, "talking does not hide it")
        hud.apply(SessionEvent(.started, run: 2))
        XCTAssertNil(hud.detail)
    }

    func testOlderRunEventsAreIgnored() {
        var hud = HUDState()
        hud.apply(SessionEvent(.started, run: 5))
        hud.apply(SessionEvent(.failed, run: 4, note: "Late"))
        XCTAssertEqual(hud.phase, .working)
        XCTAssertEqual(hud.run, 5)
    }

    func testVoiceListeningOnlyWhileIdleOrPlanning() {
        var hud = HUDState()
        hud.voice(listening: true)
        XCTAssertEqual(hud.phase, .listening)
        hud.voice(listening: false)
        XCTAssertEqual(hud.phase, .ready)
    }

    private let resultCards: [(SessionEvent, HUDState.Phase, Bool)] = [
        (SessionEvent(.failed, run: 1, note: "The connection was lost."), .failed, true),
        (SessionEvent(.stopped, run: 1, note: "Stopped."), .stopped, false),
    ]

    func testSoundWithoutWordsGivesBackTheCardItCovered() {
        for (event, phase, resumable) in resultCards {
            var hud = HUDState()
            hud.apply(SessionEvent(.started, run: 1, note: "Open the File menu"))
            hud.apply(event)
            let detail = hud.detail
            XCTAssertNotNil(detail)
            for round in 1...2 {
                hud.voice(listening: true)
                XCTAssertEqual(hud.phase, .listening, "\(phase) round \(round)")
                XCTAssertFalse(hud.isResumable)
                hud.voice(listening: false)
                XCTAssertEqual(hud.phase, phase, "\(phase) round \(round)")
                XCTAssertEqual(hud.detail, detail)
                XCTAssertEqual(hud.isResumable, resumable)
            }
        }
    }

    /// Done shows for a moment and then looks like Ready, so sound without words must not show it again.
    func testSoundWithoutWordsDoesNotBringBackDone() {
        var hud = HUDState()
        hud.apply(SessionEvent(.finished, run: 1, note: "The File menu is open."))
        hud.voice(listening: true)
        XCTAssertEqual(hud.phase, .listening)
        hud.voice(listening: false)
        XCTAssertEqual(hud.phase, .ready)
        XCTAssertNil(hud.detail)
    }

    func testAnythingWhileListeningDropsTheCoveredCard() {
        let between: [(String, (inout HUDState) -> Void)] = [
            ("instruction", { $0.apply(SessionEvent(.started, run: 2, note: "Open Notes")) }),
            ("late event of the same run", { $0.apply(SessionEvent(.finished, run: 1)) }),
            ("stop", { $0.stoppedByUser() }),
            ("failure", { $0.fail("Screen capture stopped.") }),
        ]
        for (event, _, _) in resultCards {
            for (name, step) in between {
                var hud = HUDState()
                hud.apply(event)
                let card = hud
                hud.voice(listening: true)
                step(&hud)
                let after = hud
                hud.voice(listening: false)
                if after.phase == .listening { XCTAssertEqual(hud.phase, .ready, name) } else { XCTAssertEqual(hud, after, name) }
                XCTAssertNotEqual(hud, card, name)
            }
        }
    }

    func testHandsFreeWaitingKeepsFailedAndStoppedCards() {
        var hud = HUDState()
        hud.voiceWaiting()
        XCTAssertEqual(hud.phase, .listening)
        hud.voiceWaiting()
        XCTAssertEqual(hud.phase, .listening)
        for (event, phase, _) in resultCards {
            hud.apply(event)
            hud.voiceWaiting()
            XCTAssertEqual(hud.phase, phase, "turning hands-free on does not hide a card")
            hud.voice(listening: true)
            hud.voiceWaiting()
            XCTAssertEqual(hud.phase, phase)
            XCTAssertEqual(hud.detail, event.note)
        }
    }

    func testHandsFreeWaitingShowsListeningOverDone() {
        var hud = HUDState()
        hud.apply(SessionEvent(.finished, run: 1, note: "Done."))
        hud.voiceWaiting()
        XCTAssertEqual(hud.phase, .listening)
    }

}

final class HUDLayoutTests: XCTestCase {
    let visible = CGRect(x: 0, y: 0, width: 1440, height: 875)

    /// What is drawn, without the room around it for the shadow.
    private func drawn(_ size: CGSize, side: HUDLayout.Side, in visible: CGRect) -> CGRect {
        HUDLayout.frame(for: size, in: visible, side: side).insetBy(dx: HUDLayout.shadow, dy: HUDLayout.shadow)
    }

    func testEachSideKeepsItsDistanceFromTheEdges() {
        let size = CGSize(width: 200, height: 100)
        XCTAssertEqual(drawn(size, side: .right, in: visible).maxX, visible.maxX - 12)
        XCTAssertEqual(drawn(size, side: .left, in: visible).minX, visible.minX + 12)
        XCTAssertEqual(drawn(size, side: .center, in: visible).midX, visible.midX, accuracy: 1)
        for side in [HUDLayout.Side.left, .center, .right] {
            XCTAssertEqual(drawn(size, side: side, in: visible).maxY, visible.maxY - 8)
        }
    }

    func testGrowingKeepsTheCorner() {
        let small = HUDLayout.frame(for: CGSize(width: 100, height: 60), in: visible, side: .right)
        let large = HUDLayout.frame(for: CGSize(width: 330, height: 300), in: visible, side: .right)
        XCTAssertEqual([small.maxX, small.maxY], [large.maxX, large.maxY])
    }

    func testOddSizesStillGiveAFrame() {
        for size in [CGSize.zero, CGSize(width: -10, height: -10), CGSize(width: CGFloat.nan, height: .infinity)] {
            let frame = HUDLayout.frame(for: size, in: visible, side: .right)
            XCTAssertGreaterThanOrEqual(frame.width, 1)
            XCTAssertGreaterThanOrEqual(frame.height, 1)
            XCTAssertTrue(frame.minX.isFinite && frame.minY.isFinite)
        }
    }

    func testAnotherDisplay() {
        let second = CGRect(x: -1200, y: 200, width: 1200, height: 700)
        XCTAssertTrue(second.contains(drawn(CGSize(width: 380, height: 80), side: .left, in: second)))
    }

    func testADropGoesToTheThirdItIsIn() {
        let screen = CGRect(x: -900, y: 0, width: 900, height: 600)
        XCTAssertEqual([-880, -450, -20].map { HUDLayout.Side.at($0, in: screen) }, [.left, .center, .right])
    }
}

final class ProviderDraftTests: XCTestCase {
    func testPastedKeyWinsOverEnvironment() throws {
        var draft = ProviderDraft()
        draft.key = "  pasted  "
        let config = try draft.config(environment: ["OPENAI_API_KEY": "from-env"]).get()
        XCTAssertEqual(config.apiKey, "pasted")
        XCTAssertEqual(config.destinationHost, "api.openai.com")
        XCTAssertEqual(config.model, ProviderDraft.defaultModel)
    }

    func testEnvironmentKeyIsUsedWhenNothingPasted() throws {
        let config = try ProviderDraft().config(environment: ["OPENAI_API_KEY": "from-env"]).get()
        XCTAssertEqual(config.apiKey, "from-env")
    }

    func testOtherProvidersKeysAreNeverBorrowed() {
        let draft = ProviderDraft()
        XCTAssertTrue(draft.config(environment: ["ANTHROPIC_API_KEY": "x", "OPENAI_API_KEY": "  "])
                      == .failure(.missingKey(.openAI)))
    }

    func testModelIsRequired() {
        var draft = ProviderDraft()
        draft.key = "k"
        draft.model = " "
        XCTAssertTrue(draft.config(environment: [:]) == .failure(.missingModel))
    }
}

extension Result where Success == ProviderConfig, Failure == SetupProblem {
    static func == (lhs: Self, rhs: Self) -> Bool {
        switch (lhs, rhs) {
        case let (.failure(a), .failure(b)): return a == b
        default: return false
        }
    }
}
