import CoreGraphics
import Providers
import XCTest
import OpenVoiceCursorCore
@testable import OpenVoiceCursorApp

@MainActor final class AppModelTests: XCTestCase {
    func testLaunchWithoutKeyAsksForNothing() async {
        let backend = FakeBackend()
        let model = AppModel(backend: backend)

        XCTAssertEqual(model.mode, .idle)
        XCTAssertFalse(model.hasLive)
        XCTAssertEqual(model.hud.phase, .ready)
        XCTAssertTrue(backend.permissionCalls.isEmpty)
        XCTAssertEqual(backend.visionCalls, 0)
        XCTAssertTrue(backend.liveRequests.isEmpty)
        XCTAssertTrue(model.draft.config(environment: model.environment) == .failure(.missingKey(.openAI)))

        model.submitTask("Export this report as a PDF.")
        XCTAssertNotNil(model.notice)
        XCTAssertTrue(backend.liveRequests.isEmpty)

        await model.verifyModel()
        XCTAssertEqual(backend.visionCalls, 0, "No key means no request at all")
        if case .failed = model.vision {} else { XCTFail("Missing key should fail the check locally") }
    }

    func testDeniedScreenRecordingStartsNothing() async {
        let backend = FakeBackend(grants: [.screen: false])
        let model = await connectedModel(backend)
        XCTAssertEqual(model.vision, .passed)

        await model.startExecute()
        XCTAssertTrue(backend.liveRequests.isEmpty)
        XCTAssertEqual(model.mode, .idle)
        XCTAssertTrue(model.notice?.contains("Screen Recording") == true)
        XCTAssertTrue(model.wasRefused(.screen))
        XCTAssertFalse(model.wasRefused(.microphone), "never asked for")
        backend.grants[.screen] = true
        await model.refreshPermissions()
        XCTAssertFalse(model.wasRefused(.screen))
    }

    /// Watching the user's input rides on Accessibility: Execute never asks for Input Monitoring.
    func testExecuteStartsWithOnlyScreenRecordingAndAccessibility() async {
        let backend = FakeBackend()
        backend.grants = [.screen: true, .accessibility: true]
        let model = await connectedModel(backend)
        let before = backend.permissionCalls.count
        await model.startExecute()
        XCTAssertTrue(model.hasLive)
        XCTAssertEqual(backend.permissionCalls.dropFirst(before).map(\.0), [.screen, .accessibility])
    }

    func testStartAsksForOneMissingPermissionPerPressAndNamesIt() async {
        let backend = FakeBackend()
        let model = await connectedModel(backend)
        func press() async -> [Permission] {
            let before = backend.permissionCalls.count
            await model.startExecute()
            return backend.permissionCalls.dropFirst(before).filter(\.1).map(\.0)
        }
        for permission in Permission.required {
            let asked = await press()
            XCTAssertEqual(asked, [permission])
            XCTAssertEqual(model.notice, AppModel.executeNeeds(permission))
            XCTAssertFalse(model.hasLive)
            // Back from System Settings: shown at once, but starting stays the user's press.
            backend.grants[permission] = true
            await model.refreshPermissions()
            XCTAssertTrue(model.notice?.hasPrefix("\(permission.title) is on.") == true)
            XCTAssertEqual(model.mode, .idle)
            XCTAssertTrue(backend.liveRequests.isEmpty)
        }
        let asked = await press()
        XCTAssertEqual(asked, [], "the microphone is asked for when the user first talks")
        XCTAssertTrue(model.hasLive)
        XCTAssertNil(model.notice, "a session that has started has nothing to explain")
    }

    /// Being allowed to use the microphone is no reason to open it.
    func testASessionStartsWithTheMicrophoneClosed() async {
        let backend = FakeBackend(grants: .executeAndTalk)
        let model = await connectedModel(backend)
        for start in 0..<2 {
            let started = await model.startExecute()
            XCTAssertTrue(started)
            XCTAssertFalse(model.talking || model.talkPending || model.isBusy)
            XCTAssertEqual(backend.runs[start].voiceStarts, 0)
            // Hands-free of one session is not carried over to the next.
            await model.toggleTalk()
            XCTAssertTrue(model.talking)
            model.endSession()
        }
        XCTAssertFalse(backend.permissionCalls.contains { $0 == (.microphone, true) })
    }

    func testAPermissionTakenAwayEndsExecuteForGood() async {
        for permission in Permission.required {
            let backend = FakeBackend(grants: .execute)
            let model = await connectedModel(backend)
            await model.startExecute()
            backend.grants[permission] = false
            await model.refreshPermissions()
            XCTAssertEqual(model.mode, .idle, "\(permission)")
            XCTAssertEqual(model.notice, "\(permission.title) was turned off, so the session ended.")
            backend.grants[permission] = true
            await model.refreshPermissions()
            XCTAssertEqual(model.mode, .idle)
            XCTAssertEqual(backend.liveRequests.count, 1, "only the user starts it again")
        }
    }

    func testStartWhileRunningChangesNothing() async {
        let backend = FakeBackend(grants: .execute)
        let model = await connectedModel(backend)
        XCTAssertTrue(model.canStart)
        await model.startExecute()
        XCTAssertFalse(model.canStart)
        let again = await model.startExecute()
        XCTAssertFalse(again)
        XCTAssertEqual(backend.liveRequests.count, 1)
        model.captureStopped(generation: model.generation)
        XCTAssertTrue(model.canStart)
        XCTAssertFalse(model.canContinue)
    }

    func testRefreshingPermissionsNeverPromptsAndSeesRevokedOnes() async {
        let backend = FakeBackend(grants: .executeAndTalk)
        let model = AppModel(backend: backend)
        await model.refreshPermissions()
        backend.grants[.microphone] = false
        await model.refreshPermissions()
        XCTAssertEqual(model.permissions[.microphone], false)
        XCTAssertFalse(backend.permissionCalls.contains { $0.1 })
        XCTAssertNil(model.notice)
    }

    func testDeniedMicrophoneKeepsTyping() async {
        let backend = FakeBackend(grants: .execute)
        let model = await connectedModel(backend)
        await model.startExecute()
        await model.toggleTalk()

        XCTAssertFalse(model.talking)
        XCTAssertEqual(backend.runs[0].voiceStarts, 0)
        XCTAssertTrue(model.notice?.contains("type") == true)

        model.submitTask("Open the Downloads folder.")
        await drainMain()
        XCTAssertEqual(backend.runs[0].submits, ["Open the Downloads folder."])
    }

    func testTheNextConnectionIsOpenedOnlyBetweenSessionsWithACheckedKey() async {
        let backend = FakeBackend(grants: .executeAndTalk)
        let model = await connectedModel(backend)
        XCTAssertEqual(backend.primedModels, [model.draft.model])
        await model.startExecute()
        model.warmUp()
        model.primeForTask()
        await model.toggleTalk()
        XCTAssertEqual(backend.primedModels.count, 1, "a session has a connection of its own")
        XCTAssertEqual(backend.runs[0].connects, 2, "for typing and for hands-free")
        model.endSession()
        XCTAssertEqual(backend.primedModels.count, 2)
        model.draft.model = "another-model"
        model.warmUp()
        XCTAssertEqual(backend.primedModels.count, 2, "nothing goes out for a model that was not checked")
    }

    func testFailedVisionCheckKeepsRealControlOff() async {
        let backend = FakeBackend(grants: .execute)
        backend.visionError = ProviderError.unauthorized
        let model = await connectedModel(backend)
        XCTAssertEqual(model.vision, .failed("The provider rejected the API key (401)."))
        XCTAssertTrue(backend.primedModels.isEmpty)

        await model.startExecute()
        XCTAssertTrue(backend.liveRequests.isEmpty)
    }

    func testChangingModelVoidsVisionCheck() async {
        let backend = FakeBackend(grants: .execute)
        let model = await connectedModel(backend)
        XCTAssertEqual(model.vision, .passed)
        model.draft.model = "gpt-other-vision"
        XCTAssertEqual(model.vision, .unchecked)
    }

    /// Every word the user types is the model's to understand; none is picked out here.
    func testTypedWordsAreNeverInterpretedLocally() async {
        let backend = FakeBackend(grants: .execute)
        let model = await connectedModel(backend)
        await model.startExecute()
        let words = ["Stop now.", "停", "¡Detente!", "para Juan escribe hola", "取消订单"]
        words.forEach { model.submitTask($0) }
        XCTAssertEqual(backend.runs[0].submits, words)
        XCTAssertEqual(backend.runs[0].stops, 0)
    }

    func testContinueNeverSubmitsTheOldTaskAgain() async {
        let backend = FakeBackend(grants: .execute)
        let model = await connectedModel(backend)
        await model.startExecute()
        model.submitTask("Export this report as a PDF.")
        model.receive(LabEvent(.instruction, run: 1), generation: model.generation)
        XCTAssertFalse(model.canContinue)
        model.receive(LabEvent(.stopped, run: 1, reason: .takeoverClick), generation: model.generation)
        model.continueTask()
        XCTAssertEqual(backend.runs[0].continues, 1)
        XCTAssertEqual(backend.runs[0].submits, ["Export this report as a PDF."])

        model.receive(LabEvent(.instruction, run: 2), generation: model.generation)
        model.stop()
        XCTAssertFalse(model.canContinue, "a stopped task is over")
        model.continueTask()
        XCTAssertEqual(backend.runs[0].continues, 1)
    }

    func testAMicrophoneRefusedBeforeThisLaunchOrTakenAwaySinceIsKnownWithoutAsking() async {
        let backend = FakeBackend(grants: .execute), model = await connectedModel(backend)
        backend.refusedBySystem = [.microphone]
        await model.refreshPermissions()
        XCTAssertTrue(model.wasRefused(.microphone))
        XCTAssertEqual(backend.permissionCalls.filter { $0.0 == .microphone }.map(\.1), [false], "looked, never asked")
        (backend.refusedBySystem, backend.grants[.microphone]) = ([], true)
        await model.refreshPermissions()
        XCTAssertFalse(model.wasRefused(.microphone))
    }
}
