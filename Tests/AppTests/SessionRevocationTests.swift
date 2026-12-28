import Providers
import XCTest
import OpenVoiceCursorCore
@testable import OpenVoiceCursorApp

/// Changing credentials or ending a session takes effect at once, whatever is still waiting.
@MainActor final class SessionRevocationTests: XCTestCase {
    private let all = [Permission: Bool].executeAndTalk

    private func executing(_ backend: FakeBackend) async -> AppModel {
        let model = await connectedModel(backend)
        await model.startExecute()
        XCTAssertTrue(model.hasLive)
        return model
    }

    private func assertEnded(_ model: AppModel, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(model.mode, .idle, file: file, line: line)
        XCTAssertFalse(model.hasLive, file: file, line: line)
        XCTAssertFalse(model.starting, file: file, line: line)
    }

    // MARK: Credentials

    func testForgetKeyEndsTheSessionAndTheMicrophone() async {
        let backend = FakeBackend(grants: all)
        let model = await executing(backend)
        await model.toggleTalk()
        XCTAssertTrue(model.talking)
        model.forgetKey()
        // Synchronous: nothing can slip in before the next turn of the main queue.
        XCTAssertEqual(backend.runs[0].stops, 1)
        XCTAssertFalse(model.talking)
        XCTAssertEqual(model.vision, .unchecked)
        XCTAssertTrue(model.notice?.contains("Start again") == true)
        assertEnded(model)
        await drainMain()
        XCTAssertEqual(backend.runs[0].shutdowns, 1)

        model.submitTask("Open Notes.")
        model.continueTask()
        XCTAssertEqual(backend.runs[0].submits, [])
    }

    func testEditingKeyOrModelEndsTheSession() async {
        for edit in [{ $0.draft.key = "other-key" }, { $0.draft.model = "other-model" }] as [@MainActor (AppModel) -> Void] {
            let backend = FakeBackend(grants: all)
            let model = await executing(backend)
            edit(model)
            assertEnded(model)
            await drainMain()
            XCTAssertEqual(backend.runs[0].shutdowns, 1)
        }
    }

    func testEditingKeyWhileASessionStartsShutsItDown() async {
        let backend = FakeBackend(grants: all)
        let model = await connectedModel(backend)
        backend.holdLive = true
        let start = Task { await model.startExecute() }
        while !backend.isHoldingLive { await Task.yield() }
        model.draft.key = "other-key"
        backend.releaseLive()
        await start.value
        assertEnded(model)
        XCTAssertEqual(backend.runs[0].shutdowns, 1)
    }

    func testLateCheckCannotPassAKeyThatWasForgottenAndPastedAgain() async {
        let backend = FakeBackend(grants: all)
        let model = AppModel(backend: backend)
        model.draft.key = "test-key"
        backend.holdVision = true
        let first = Task { await model.verifyModel() }
        while backend.heldVisionChecks < 1 { await Task.yield() }
        model.forgetKey()
        model.draft.key = "test-key"
        let second = Task { await model.verifyModel() }
        while backend.heldVisionChecks < 2 { await Task.yield() }

        backend.releaseVision()
        await first.value
        XCTAssertEqual(model.vision, .checking)
        XCTAssertTrue(backend.primedModels.isEmpty)
        backend.releaseVision(Rejection.modelFailed)
        await second.value
        if case .failed = model.vision {} else { XCTFail("The newer check decides") }
    }

    // MARK: Reasoning effort

    func testChangingTheSpeedEndsExecuteButKeepsThePaidCheck() async {
        let backend = FakeBackend(grants: all)
        let model = await executing(backend)
        XCTAssertEqual(backend.liveRequests.map(\.config.effort), [.standard])
        await model.toggleTalk()
        model.submitTask("Open Notes.")
        let callbacks = backend.callbacks[0]
        let checks = backend.visionCalls, primed = backend.primedModels.count

        model.draft.effort = .noReasoning
        XCTAssertEqual(backend.runs[0].stops, 1)
        XCTAssertFalse(model.talking)
        assertEnded(model)
        XCTAssertEqual(model.vision, .passed)
        XCTAssertEqual(model.notice, "The reasoning effort changed, so the session ended. Start again to go on.")
        callbacks.onEvent(LabEvent(.instruction, run: 2, note: "late"))
        await drainMain()
        XCTAssertEqual(model.hud.phase, .ready, "the old session can no longer change anything")
        XCTAssertEqual(backend.runs[0].shutdowns, 1)
        XCTAssertEqual(backend.visionCalls, checks)
        XCTAssertEqual(backend.primedModels.count, primed + 1, "the next session gets a connection for the new effort")

        // Only the user's press starts it at the new speed.
        XCTAssertEqual(backend.liveRequests.count, 1)
        await model.startExecute()
        XCTAssertEqual(backend.liveRequests.last?.config.effort, .noReasoning)
        XCTAssertEqual(backend.visionCalls, checks)
    }

    func testChangingTheSpeedDropsACheckUnderWay() async {
        let backend = FakeBackend(grants: all)
        let model = AppModel(backend: backend)
        model.draft.key = "test-key"
        XCTAssertTrue(model.canChangeEffort)
        backend.holdVision = true
        let check = Task { await model.verifyModel() }
        while backend.heldVisionChecks < 1 { await Task.yield() }
        XCTAssertFalse(model.canChangeEffort, "setup does not offer it now")

        model.draft.effort = .noReasoning
        XCTAssertEqual(model.vision, .unchecked)
        backend.releaseVision()
        await check.value
        XCTAssertEqual(model.vision, .unchecked, "the late answer does not count")
        XCTAssertTrue(backend.primedModels.isEmpty)
    }

    func testChangingTheSpeedWhileASessionStartsShutsItDown() async {
        let backend = FakeBackend(grants: all)
        let model = await connectedModel(backend)
        backend.holdLive = true
        let start = Task { await model.startExecute() }
        while !backend.isHoldingLive { await Task.yield() }
        XCTAssertFalse(model.canChangeEffort)
        model.draft.effort = .noReasoning
        backend.releaseLive()
        await start.value
        assertEnded(model)
        XCTAssertEqual(backend.runs[0].shutdowns, 1)
        XCTAssertEqual(model.vision, .passed)
        XCTAssertTrue(model.canChangeEffort)
    }

    func testAnotherModelGoesBackToStandard() {
        var draft = ProviderDraft()
        XCTAssertEqual(draft.effort, .standard)
        draft.effort = .noReasoning
        draft.key = "test-key"
        XCTAssertEqual(draft.effort, .noReasoning)
        draft.model = "custom-model"
        XCTAssertEqual(draft.effort, .standard)
        draft.effort = .noReasoning
        draft.model = ProviderDraft.defaultModel
        XCTAssertEqual(draft.effort, .standard)

        let model = AppModel(backend: FakeBackend())
        model.draft.effort = .noReasoning
        model.draft.model = "custom-model"
        XCTAssertEqual(model.draft.effort, .standard)
    }

    func testEachOfferedModelShowsOnlyTheEffortsItsPageLists() {
        XCTAssertEqual(ModelChoice.offered.map(\.id), ["gpt-6.1-terra", "gpt-6.2-sol", "gpt-6.3-astra"])
        XCTAssertEqual(ProviderDraft.defaultModel, ModelChoice.terra.id)
        var draft = ProviderDraft()
        XCTAssertEqual(draft.efforts.map(\.rawValue), ["none", "low", "medium", "high", "xhigh", "max"])
        for id in ["gpt-6.2-sol", "gpt-6.3-astra"] {
            draft.model = id
            XCTAssertEqual(draft.efforts.map(\.rawValue), ["low", "medium", "high", "xhigh", "max"], id)
        }
        draft.model = "custom-model"
        XCTAssertEqual(draft.efforts, [.noReasoning, .low], "a typed model keeps what setup offered before")
    }

    func testSwitchingModelNeverKeepsAnEffortItRejects() {
        let model = AppModel(backend: FakeBackend())
        model.draft.key = "test-key"
        model.draft.effort = .noReasoning
        model.draft.model = ModelChoice.sol.id
        XCTAssertEqual(model.draft.effort, .low)
        guard case .success(let config) = model.draft.config(environment: [:]) else { return XCTFail("low suits Sol") }
        XCTAssertEqual(config.effort, .low)

        // Even set by hand, an effort the model rejects never becomes a config, and so never a task or a check.
        model.draft.effort = .noReasoning
        guard case .failure(.unsupportedEffort) = model.draft.config(environment: [:]) else { return XCTFail("Sol rejects none") }
        XCTAssertThrowsError(try ProviderConfig(model: ModelChoice.astra.id, apiKey: "k", effort: .noReasoning).validate())
        XCTAssertNoThrow(try ProviderConfig(model: ModelChoice.astra.id, apiKey: "k", effort: .max).validate())
    }

    func testTheChosenModelAndEffortReachTheTask() async {
        let backend = FakeBackend(grants: all)
        let model = await connectedModel(backend)
        model.draft.model = ModelChoice.astra.id
        model.draft.effort = .xhigh
        await model.verifyModel()
        await model.startExecute()
        XCTAssertEqual(backend.liveRequests.last?.config.model, "gpt-6.3-astra")
        XCTAssertEqual(backend.liveRequests.last?.config.effort, .xhigh)
    }

    func testTheModelAndEffortChosenAtTheLastLaunchStartTheNextSession() async {
        let backend = FakeBackend(grants: all)
        (backend.preferences.model, backend.preferences.effort) = (ModelChoice.astra.id, "medium")
        let model = AppModel(backend: backend)
        XCTAssertEqual([model.draft.model, model.draft.effort.rawValue], ["gpt-6.3-astra", "medium"])
        XCTAssertNil(model.notice)
        XCTAssertEqual(model.vision, .unchecked)
        XCTAssertEqual(backend.visionCalls, 0, "restoring checks nothing and pays for nothing")
        XCTAssertTrue(backend.primedModels.isEmpty)

        model.draft.key = "test-key"
        await model.verifyModel()
        await model.startExecute()
        XCTAssertEqual(backend.liveRequests.last?.config.model, "gpt-6.3-astra")
        XCTAssertEqual(backend.liveRequests.last?.config.effort, .medium)
    }

    func testAChoiceInSetupIsKeptForTheNextLaunch() {
        let backend = FakeBackend()
        let model = AppModel(backend: backend)
        XCTAssertEqual(backend.preferenceWrites, 0, "launching alone writes nothing")
        model.draft.model = ModelChoice.sol.id
        model.draft.effort = .high
        XCTAssertEqual([backend.preferences.model, backend.preferences.effort], ["gpt-6.2-sol", "high"])
        model.draft.model = "my-model"
        XCTAssertEqual([backend.preferences.model, backend.preferences.effort], ["my-model", "low"], "another model starts at low again")
        model.draft.key = "test-key"
        XCTAssertEqual(AppModel(backend: backend).draft, ProviderDraft(model: "my-model", effort: "low"))
    }

    func testAKeptEffortTheModelDoesNotTakeStartsAtLow() {
        let cases: [(String, String, String, ReasoningEffort)] = [
            (ModelChoice.sol.id, "none", "gpt-6.2-sol", .low),
            ("custom-model", "max", "custom-model", .low),
            ("  ", "high", "gpt-6.1-terra", .high),
        ]
        for (kept, effort, expectedModel, expectedEffort) in cases {
            let backend = FakeBackend()
            (backend.preferences.model, backend.preferences.effort) = (kept, effort)
            let draft = AppModel(backend: backend).draft
            XCTAssertEqual(draft.model, expectedModel, "\(kept) \(effort)")
            XCTAssertEqual(draft.effort, expectedEffort, "\(kept) \(effort)")
        }
    }

    func testFailedRecheckEndsExecute() async {
        let backend = FakeBackend(grants: all)
        let model = await executing(backend)
        backend.visionError = Rejection.modelFailed
        await model.verifyModel()
        assertEnded(model)
        XCTAssertNotNil(model.notice)
    }

    // MARK: Waiting for a permission

    func testNothingChangedDuringAPermissionWaitStartsExecute() async {
        let changes: [(String, @MainActor (AppModel) -> Void)] = [("end", { $0.endSession() }), ("forget", { $0.forgetKey() }), ("stop", { $0.stop() })]
        for permission in Permission.required {
            for (name, change) in changes {
                let backend = FakeBackend(grants: all)
                let model = await connectedModel(backend)
                backend.holdPermission = permission
                let start = Task { await model.startExecute() }
                while !backend.isHoldingPermission { await Task.yield() }
                change(model)
                backend.releasePermission()
                await start.value
                assertEnded(model)
                XCTAssertTrue(backend.liveRequests.isEmpty, "\(permission) \(name)")
            }
        }
    }

    func testEndSessionDuringTheScreenPromptKeepsItEnded() async {
        let backend = FakeBackend(grants: all)
        let model = await connectedModel(backend)
        backend.holdPermission = .screen
        let start = Task { await model.startExecute() }
        while !backend.isHoldingPermission { await Task.yield() }
        model.endSession()
        backend.releasePermission()
        await start.value
        assertEnded(model)
        XCTAssertTrue(backend.liveRequests.isEmpty)
    }
}
