import Providers
import OpenVoiceCursorCore
import XCTest
@testable import OpenVoiceCursorApp

/// What the app knows about the microphone, and what that does to the news of a task.
@MainActor final class VoiceActivityTests: XCTestCase {
    func testAudioLevelUpdatesWhileListeningAndResetsWhenStopped() async {
        let backend = FakeBackend(grants: .executeAndTalk)
        let model = await connectedModel(backend)
        await model.startExecute()
        model.receiveAudioLevel(0.25, generation: model.generation)
        XCTAssertEqual(model.audioLevel, 0, "the microphone is closed at the start")

        await model.toggleTalk()
        model.receiveAudioLevel(0.25, generation: model.generation)
        XCTAssertEqual(model.audioLevel, 0.25, accuracy: 0.0001)

        // Clamped and rejects stale generations.
        model.receiveAudioLevel(2.5, generation: model.generation)
        XCTAssertEqual(model.audioLevel, 1.0, accuracy: 0.0001)
        model.receiveAudioLevel(0.1, generation: model.generation - 1)
        XCTAssertEqual(model.audioLevel, 1.0, accuracy: 0.0001)

        // Turning hands-free off resets audioLevel to 0 and ignores further audio levels.
        await model.toggleTalk()
        XCTAssertEqual(model.audioLevel, 0)
        model.receiveAudioLevel(0.25, generation: model.generation)
        XCTAssertEqual(model.audioLevel, 0)
    }


    func testAppModelTracksVoiceActivityWhileTheMicrophoneIsOpen() async throws {
        let backend = FakeBackend(grants: .executeAndTalk)
        let model = await connectedModel(backend)
        await model.startExecute()
        let run = try XCTUnwrap(backend.runs.last)
        await model.toggleTalk()
        let status = try XCTUnwrap(run.statuses.last)

        model.receive(LabEvent(.finishedUnverified, run: 1, note: "Chrome is still open."), generation: model.generation)
        XCTAssertEqual(model.hud.phase, .unverified)
        XCTAssertEqual(model.voiceActivity, .idle)

        // Hands-free speaking -> transcribing -> quiet restores unverified without mutating HUDState.
        status(.speaking)
        await drainMain()
        XCTAssertEqual(model.voiceActivity, .speaking)
        XCTAssertEqual(model.hud.phase, .unverified)

        status(.transcribing)
        await drainMain()
        XCTAssertEqual(model.voiceActivity, .transcribing)
        XCTAssertEqual(model.hud.phase, .unverified)

        status(.listening)
        await drainMain()
        XCTAssertEqual(model.voiceActivity, .idle)
        XCTAssertEqual(model.hud.phase, .unverified)

        // Turning hands-free off mid-speech clears voiceActivity.
        status(.speaking)
        await drainMain()
        XCTAssertEqual(model.voiceActivity, .speaking)
        await model.toggleTalk()
        XCTAssertEqual(model.voiceActivity, .idle)

        // Ending the session clears voiceActivity.
        await model.toggleTalk()
        try XCTUnwrap(run.statuses.last)(.speaking)
        await drainMain()
        XCTAssertEqual(model.voiceActivity, .speaking)
        model.endSession()
        XCTAssertEqual(model.voiceActivity, .idle)
    }

    func testSoundWithoutWordsLeavesTheCardInTheApp() async throws {
        let backend = FakeBackend(grants: .executeAndTalk)
        let model = await connectedModel(backend)
        await model.startExecute()
        let run = try XCTUnwrap(backend.runs.last)
        model.receive(LabEvent(.failed, run: 1, reason: .maxTurns), generation: model.generation)
        XCTAssertTrue(model.canContinue)

        // Hands-free hears noise, then waits again.
        await model.toggleTalk()
        let status = try XCTUnwrap(run.statuses.last)
        status(.listening)
        await drainMain()
        XCTAssertEqual(model.hud.phase, .failed)
        for next in [VoiceStatus.speaking, .transcribing, .unheard, .listening] { status(next) }
        await drainMain()
        XCTAssertEqual(model.hud.phase, .failed)
        XCTAssertTrue(model.canContinue)
        status(.speaking)
        await drainMain()
        XCTAssertEqual(model.hud.phase, .listening)
        status(.transcribing)
        await drainMain()
        XCTAssertNotEqual(model.hud.phase, .failed)
        XCTAssertFalse(model.canContinue)
        status(.listening)
        await drainMain()
        XCTAssertEqual(model.hud.phase, .failed)
        XCTAssertTrue(model.canContinue)
    }

    func testWordsTakenInDropTheCoveredCard() async throws {
        let backend = FakeBackend(grants: .executeAndTalk)
        let model = await connectedModel(backend)
        await model.startExecute()
        let run = try XCTUnwrap(backend.runs.last)
        model.receive(LabEvent(.failed, run: 1, reason: .maxTurns), generation: model.generation)

        await model.toggleTalk()
        let status = try XCTUnwrap(run.statuses.last)
        for next in [VoiceStatus.listening, .speaking, .transcribing] { status(next) }
        await drainMain()
        model.receive(LabEvent(.instruction, run: 2, note: "Open Notes"), generation: model.generation)
        status(.listening)
        await drainMain()
        XCTAssertEqual(model.hud.phase, .planning)
        XCTAssertFalse(model.canContinue)
    }
}