import CoreGraphics
import XCTest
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

        old.onEvent(SessionEvent(.failed, run: 9, note: "Late"))
        old.onEnded("Late.")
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
        _ = await starting.value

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
        for (run, kind, phase) in [(1, SessionEvent.Kind.paused, HUDState.Phase.paused), (2, .stopped, .stopped)] {
            model.receive(SessionEvent(.started, run: run, note: "Submit the form"), generation: model.generation)
            model.receive(SessionEvent(kind, run: run), generation: model.generation)
            XCTAssertEqual(model.hud.phase, phase)
            XCTAssertEqual(model.canContinue, kind == .paused)
            XCTAssertEqual(model.canStop, kind == .paused)
            XCTAssertTrue(model.talking)
        }
        model.receive(SessionEvent(.started, run: 50, note: "Submit the form"), generation: model.generation)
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
}
