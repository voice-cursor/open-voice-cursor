import CoreGraphics
import XCTest
import OpenVoiceCursorCore
@testable import OpenVoiceCursorApp

/// Ending a session must stop it and void anything it still delivers.
@MainActor final class ModeSwitchTests: XCTestCase {
    func testOldLiveCallbacksAreIgnoredAfterTheSessionEnds() async {
        let backend = FakeBackend(grants: .execute)
        let model = await connectedModel(backend)
        await model.startExecute()
        let old = backend.callbacks[0]
        let oldGeneration = model.generation

        model.endSession()
        await drainMain()
        XCTAssertEqual(backend.runs[0].stops, 1)
        XCTAssertEqual(backend.runs[0].shutdowns, 1)
        XCTAssertFalse(model.hasLive)

        old.onEvent(LabEvent(.failed, run: 9, reason: .modelFailed))
        old.onCaptureStopped()
        await drainMain()
        XCTAssertEqual(model.hud.phase, .ready)
        XCTAssertEqual(model.mode, .idle)
        XCTAssertNotEqual(oldGeneration, model.generation)
    }

    func testSessionThatFinishesStartingAfterItWasEndedIsShutDown() async {
        let backend = FakeBackend(grants: .execute)
        let model = await connectedModel(backend)
        backend.holdLive = true
        let starting = Task { await model.startExecute() }
        while !backend.isHoldingLive { await Task.yield() }

        model.endSession()
        backend.releaseLive()
        await starting.value

        XCTAssertEqual(backend.runs.count, 1)
        XCTAssertEqual(backend.runs[0].shutdowns, 1)
        XCTAssertFalse(model.hasLive)
        XCTAssertEqual(model.mode, .idle)
    }

    /// The task, the microphone and the session are three things, each with its own way to end.
    func testTakingOverOrStoppingATaskLeavesTheMicrophoneAlone() async {
        let backend = FakeBackend(grants: .executeAndTalk)
        let model = await connectedModel(backend)
        await model.startExecute()
        await model.toggleTalk()
        let run = backend.runs[0]
        for (number, reason) in [Rejection.takeoverEscape, .takeoverKey, .takeoverClick, .takeoverDrag, .takeoverScroll, .cancelledByUser].enumerated() {
            model.receive(LabEvent(.instruction, run: number * 2 + 1, note: "Submit the form"), generation: model.generation)
            model.receive(LabEvent(.stopped, run: number * 2 + 1, reason: reason), generation: model.generation)
            XCTAssertEqual(model.hud.phase, reason.isPause ? .paused : .stopped)
            XCTAssertEqual(model.hud.detail, reason.userText)
            XCTAssertEqual(model.canContinue, reason.isPause)
            XCTAssertEqual(model.canStop, reason.isPause)
            XCTAssertTrue(model.talking)
        }
        model.receive(LabEvent(.instruction, run: 50, note: "Submit the form"), generation: model.generation)
        model.stop()
        XCTAssertTrue(model.talking)
        XCTAssertEqual([run.stops, run.voiceStops, run.shutdowns], [1, 0, 0])
        await model.toggleTalk()
        XCTAssertFalse(model.talking)
        XCTAssertTrue(model.hasLive)
        XCTAssertEqual([run.stops, run.voiceStops, run.shutdowns], [1, 1, 0])
        model.endSession()
        await drainMain()
        XCTAssertFalse(model.hasLive)
        XCTAssertEqual(run.shutdowns, 1)
    }

    func testALostMonitorClosesTheMicrophone() async {
        let backend = FakeBackend(grants: .executeAndTalk)
        let model = await connectedModel(backend)
        await model.startExecute()
        await model.toggleTalk()
        model.receive(LabEvent(.stopped, run: 1, reason: .listeningLost), generation: model.generation)
        XCTAssertFalse(model.talking)
        XCTAssertEqual(model.hud.phase, .failed)
    }

    func testSupersededStopKeepsListening() async {
        let backend = FakeBackend(environment: ["OPENAI_API_KEY": "voice-key"],
                                  grants: .executeAndTalk)
        let model = AppModel(backend: backend)
        await model.verifyModel()
        await model.startExecute()
        await model.toggleTalk()
        model.receive(LabEvent(.stopped, run: 1, reason: .superseded), generation: model.generation)
        XCTAssertTrue(model.talking)
    }
}
