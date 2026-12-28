import Providers
import XCTest
@testable import OpenVoiceCursorApp

/// Each press of Talk has its own microphone. What an older one still delivers never reaches a newer one.
@MainActor final class TalkLifecycleTests: XCTestCase {
    private let grants: [Permission: Bool] = .executeAndTalk

    private func executing(_ backend: FakeBackend) async -> AppModel {
        let model = await connectedModel(backend)
        await model.startExecute()
        return model
    }

    func testLateStatusOfAnOldMicrophoneDoesNotTouchTheNewOne() async {
        for late in [VoiceStatus.off, .failed, .transcribing] {
            let backend = FakeBackend(grants: grants), model = await executing(backend), run = backend.runs[0]
            await model.toggleTalk()
            await model.toggleTalk()
            await model.toggleTalk()
            run.statuses[1](.listening)
            await drainMain()
            let notice = model.notice
            run.statuses[0](late)
            await drainMain()
            XCTAssertTrue(model.talking, "\(late)")
            XCTAssertEqual(model.hud.phase, .listening, "\(late)")
            XCTAssertEqual(model.notice, notice, "\(late)")

            run.statuses[1](.off)
            await drainMain()
            XCTAssertFalse(model.talking, "the current one still reports")
        }
    }

    func testAnOldStartThatFailsLateDoesNotTouchTheNewOne() async {
        let backend = FakeBackend(grants: grants), model = await executing(backend), run = backend.runs[0]
        run.holdVoice = true
        let first = Task { await model.toggleTalk() }
        while run.heldVoices.count < 1 { await Task.yield() }
        await model.toggleTalk()
        XCTAssertFalse(model.talking)
        XCTAssertEqual(run.voiceStops, 1, "closed before the press returns")
        let second = Task { await model.toggleTalk() }
        while run.heldVoices.count < 2 { await Task.yield() }
        let notice = model.notice
        run.voiceError = ProviderError.missingKey
        run.heldVoices[0].resume()
        await first.value
        XCTAssertTrue(model.talking)
        XCTAssertEqual(model.notice, notice)
        run.voiceError = nil
        run.heldVoices[1].resume()
        await second.value
        XCTAssertTrue(model.talking)
    }

    func testNothingThatReplacesTalkLetsAWaitingPermissionOpenIt() async {
        let changes: [(String, @MainActor (AppModel) async -> Void)] = [
            ("press again", { await $0.toggleTalk() }),
            ("end", { $0.endSession() }), ("forget", { $0.forgetKey() }),
        ]
        for (name, change) in changes {
            let backend = FakeBackend(grants: grants), model = await executing(backend)
            backend.holdPermission = .microphone
            let talk = Task { await model.toggleTalk() }
            while !backend.isHoldingPermission { await Task.yield() }
            XCTAssertTrue(model.talkPending)
            XCTAssertFalse(model.talking, "the microphone is not open yet")
            await change(model)
            XCTAssertFalse(model.talkPending, name)
            backend.releasePermission()
            await talk.value
            XCTAssertFalse(model.talking, name)
            XCTAssertEqual(backend.runs[0].voiceStarts, 0, name)
        }
    }

    func testTypingLeavesTalkOnAndAStopToo() async {
        let backend = FakeBackend(grants: grants), model = await executing(backend), run = backend.runs[0]
        await model.toggleTalk()
        model.submitTask("Open Notes.")
        model.stop()
        XCTAssertTrue(model.talking)
        XCTAssertEqual(run.submits, ["Open Notes."])
        XCTAssertEqual([run.voiceStarts, run.voiceStops], [1, 0], "neither closed nor opened again")
    }
}
