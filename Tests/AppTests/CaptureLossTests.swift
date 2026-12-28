@testable import LiveBrain
import XCTest
import OpenVoiceCursorCore
@testable import OpenVoiceCursorApp

/// A lost capture ends Execute. Nothing the user says, types or continues may work on the last picture.
@MainActor final class CaptureLossTests: XCTestCase {
    private func running(_ backend: FakeBackend) async -> AppModel {
        let model = await connectedModel(backend)
        await model.startExecute()
        XCTAssertTrue(model.hasLive)
        return model
    }

    private func assertOver(_ model: AppModel, line: UInt = #line) {
        XCTAssertEqual(model.mode, .idle, line: line)
        XCTAssertFalse(model.hasLive || model.talking || model.talkPending || model.starting || model.canContinue, line: line)
        XCTAssertTrue(model.canStart, line: line)
        XCTAssertEqual(model.hud.phase, .failed, line: line)
        XCTAssertTrue(model.notice?.hasPrefix("Screen capture stopped.") == true, line: line)
    }

    func testItEndsTheSessionTheMicrophoneAndEveryWayToAct() async {
        let backend = FakeBackend(grants: .executeAndTalk), model = await running(backend), run = backend.runs[0]
        await model.toggleTalk()
        model.receive(LabEvent(.instruction, run: 1), generation: model.generation)
        backend.callbacks[0].onCaptureStopped()
        await drainMain()
        assertOver(model)
        XCTAssertEqual([run.stops, run.voiceStops, run.shutdowns], [1, 1, 1])

        model.submitTask("Open Notes")
        model.continueTask()
        await model.toggleTalk()
        run.statuses[0](.listening)
        backend.callbacks[0].onEvent(LabEvent(.finished, run: 1))
        await drainMain()
        XCTAssertEqual(run.submits, [])
        XCTAssertEqual([run.continues, run.voiceStarts], [0, 1])
        XCTAssertFalse(model.talking)
        XCTAssertNotEqual(model.hud.phase, .done)
        XCTAssertEqual(backend.liveRequests.count, 1, "nothing starts by itself")
    }

    func testAMicrophoneStillBeingAskedForStaysClosed() async {
        let backend = FakeBackend(grants: .executeAndTalk), model = await running(backend)
        backend.holdPermission = .microphone
        let talk = Task { await model.toggleTalk() }
        while !backend.isHoldingPermission { await Task.yield() }
        backend.callbacks[0].onCaptureStopped()
        await drainMain()
        backend.releasePermission()
        await talk.value
        assertOver(model)
        XCTAssertEqual(backend.runs[0].voiceStarts, 0)
    }

    func testALossWhileStartingLeavesNoSession() async {
        let backend = FakeBackend(grants: .execute), model = await connectedModel(backend)
        backend.holdLive = true
        let start = Task { await model.startExecute() }
        while !backend.isHoldingLive { await Task.yield() }
        backend.callbacks[0].onCaptureStopped()
        await drainMain()
        backend.releaseLive()
        let started = await start.value
        XCTAssertFalse(started)
        assertOver(model)
        XCTAssertEqual(backend.runs[0].shutdowns, 1)
    }

    /// The way the app wires the two together: input is dead on the thread of the failure, before the main thread runs.
    func testTheGateIsClosedBeforeTheAppHearsOfIt() async {
        let gate = LiveGate(), other = LiveGate(), source = NSObject()
        let told = expectation(description: "told")
        let screen = LiveBrainRun.screen(closing: gate) {
            XCTAssertFalse(Thread.isMainThread)
            if (try? gate.post(.text("x"), run: gate.ticket, sink: ListSink())) != nil { XCTFail("input is still possible") }
            told.fulfill()
        }
        XCTAssertTrue(screen.begin(source))
        XCTAssertNoThrow(try gate.post(.text("x"), run: gate.ticket, sink: ListSink()))
        DispatchQueue.global().async { screen.fail(from: source) }
        await fulfillment(of: [told], timeout: 2)
        XCTAssertNoThrow(try other.post(.text("x"), run: other.ticket, sink: ListSink()), "another session is not touched")
    }

    func testThePanelStaysUpToSayWhyUntilTheUserPutsItAway() async throws {
        let backend = FakeBackend(grants: .execute), model = await running(backend)
        var panel: FakePanel!
        let viki = HUDPanelController(model: model, makePanel: {
            panel = FakePanel(contentRect: $0, styleMask: $1, backing: .buffered, defer: true)
            return panel
        })
        viki.typeTask()
        viki.state.text = "Half a ta"
        model.captureStopped(generation: model.generation)
        await drainMain()
        XCTAssertEqual(viki.state.text, "")
        XCTAssertFalse(panel.hasKeyboard)
        XCTAssertTrue(panel.shown)
        try render(HUDView(model: model, hud: viki.state), name: "viki-capture-lost")
        viki.stop(.dismiss)
        await drainMain()
        XCTAssertFalse(panel.shown)
        XCTAssertNil(model.notice)
    }

    func testALateLossOfAnOldSessionLeavesTheNewOneAlone() async {
        let backend = FakeBackend(grants: .executeAndTalk), model = await running(backend)
        backend.callbacks[0].onCaptureStopped()
        await drainMain()
        await model.startExecute()
        await model.toggleTalk()
        backend.callbacks[0].onCaptureStopped()
        await drainMain()
        XCTAssertTrue(model.hasLive && model.talking)
        XCTAssertNotEqual(model.hud.phase, .failed)
        model.submitTask("Open Notes")
        XCTAssertEqual(backend.runs[1].submits, ["Open Notes"])
    }
}
