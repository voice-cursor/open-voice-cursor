import Providers
import XCTest
@testable import OpenVoiceCursorApp

/// Connecting services and changing the model on the Models page.
@MainActor final class ServiceBoardTests: XCTestCase {
    private func claude(_ index: Int = 0) -> ServiceBoard.Choice {
        let choice = ModelService.anthropic.models[index]
        return .init(service: .anthropic, model: .init(id: choice.id, name: choice.name))
    }

    func testTheFirstConnectedServiceIsUsedAtOnce() async {
        let backend = FakeBackend(), model = AppModel(backend: backend), board = model.board
        board.refresh()
        XCTAssertEqual(board.connected, [])
        backend.validKeys = ["good"]
        await board.connect(.anthropic, key: "bad")
        XCTAssertNil(backend.savedKey(.anthropic))
        XCTAssertEqual(board.state(.anthropic).problem, "Anthropic did not accept this key.")
        await board.connect(.anthropic, key: " good ")
        XCTAssertEqual(backend.savedKey(.anthropic), "good")
        XCTAssertEqual(model.draft.service, .anthropic)
        XCTAssertEqual(model.vision, .passed)
        XCTAssertEqual(backend.preferences.provider, "anthropic")
        XCTAssertEqual(backend.preferences.model, "claude-opus-5-6")
        XCTAssertEqual(backend.visionCalls, 1)
        // A second one leaves the model in use alone.
        await board.connect(.openAI, key: "good")
        XCTAssertEqual(model.draft.service, .anthropic)
        XCTAssertEqual(model.voiceKey(.openAI), "good")
        XCTAssertEqual(backend.visionCalls, 1)
        let next = AppModel(backend: backend)
        next.loadSavedKey()
        XCTAssertEqual(next.vision, .passed)
    }

    func testAModelThatFailsItsCheckChangesNothing() async {
        let backend = FakeBackend(grants: .execute), model = await connectedModel(backend)
        await model.open(.typing)
        backend.saveKey("claude-key", for: .anthropic)
        backend.visionError = ProviderError.visionCheckFailed("the click missed the marker")
        await model.board.use(claude())
        XCTAssertEqual(model.draft.service, .openAI)
        XCTAssertEqual(model.vision, .passed)
        XCTAssertTrue(model.hasLive, "the session goes on")
        XCTAssertEqual(backend.preferences.provider, "openai")
        XCTAssertTrue(model.board.isMissed(.anthropic, "claude-opus-5-6"))
        XCTAssertEqual(model.board.problem?.hasSuffix("Still using GPT-6.1 Terra."), true)
        backend.visionError = nil
        backend.grid = .thousandths
        await model.board.use(claude())
        XCTAssertEqual(model.draft.key, "claude-key")
        XCTAssertEqual(backend.checkedGrid, .thousandths)
        XCTAssertNil(model.board.problem)
        XCTAssertFalse(model.board.isMissed(.anthropic, "claude-opus-5-6"))
        XCTAssertFalse(model.hasLive, "a session keeps the model it started with, so it ends")
    }

    func testOnlyTheLastChoiceCounts() async {
        let backend = FakeBackend(), model = await connectedModel(backend)
        backend.saveKey("k", for: .anthropic)
        backend.holdVision = true
        let first = Task { await model.board.use(claude(0)) }
        while backend.heldVisionChecks < 1 { await Task.yield() }
        let second = Task { await model.board.use(claude(1)) }
        while backend.heldVisionChecks < 2 { await Task.yield() }
        backend.releaseVision()
        await first.value
        XCTAssertEqual(model.draft.service, .openAI)
        XCTAssertEqual(model.board.trying, claude(1))
        backend.releaseVision()
        await second.value
        XCTAssertEqual(model.draft.model, "claude-sonnet-5-6")
        XCTAssertNil(model.board.trying)
    }

    func testDisconnectForgetsOnlyThatKey() async {
        let backend = FakeBackend(), model = await connectedModel(backend)
        backend.saveKey("k", for: .anthropic)
        model.board.refresh()
        XCTAssertEqual(model.board.connected, [.openAI, .anthropic])
        model.board.disconnect(.anthropic)
        XCTAssertEqual(model.board.connected, [.openAI])
        XCTAssertEqual(model.vision, .passed)
        model.board.disconnect(.openAI)
        XCTAssertNil(backend.keychain)
        XCTAssertEqual(model.vision, .unchecked)
        XCTAssertEqual(model.board.connected, [])
    }

    func testAServerOfTheUsersOwnComesAndGoes() async throws {
        let backend = FakeBackend(), model = await connectedModel(backend), board = model.board
        let missing = await board.add(address: "https://example.com", name: "", key: "", wire: nil)
        XCTAssertNil(missing)
        XCTAssertNotNil(board.findProblem)
        backend.found = .init(settings: ServiceSettings(protocol: .chat, baseURL: "https://example.com/v1", needsKey: true), models: [.init(id: "m")])
        let added = await board.add(address: "https://example.com", name: "", key: "k", wire: nil)
        let id = try XCTUnwrap(added), service = try XCTUnwrap(board.services.first { $0.id == id })
        XCTAssertEqual(id, "example.com")
        XCTAssertEqual(backend.savedKey(service), "k")
        XCTAssertEqual(try Preferences.parse(backend.preferences.text).get().services[id]?.baseURL, "https://example.com/v1")
        await board.use(.init(service: service, model: .init(id: "m")))
        XCTAssertEqual(model.draft.service, service)
        let again = await board.add(address: "https://example.com", name: "", key: "", wire: nil)
        XCTAssertEqual(again, "example.com 2")
        board.disconnect(service)
        XCTAssertNil(backend.preferences.services[id])
        XCTAssertNil(backend.savedKey(service))
        XCTAssertEqual(model.draft.service, .openAI)
        XCTAssertEqual(model.draft.key, "test-key")
    }

    func testALocalServerShowsUpByItselfAndCanMove() async {
        let backend = FakeBackend(), model = AppModel(backend: backend), board = model.board
        await board.lookForServers()
        XCTAssertFalse(board.state(.ollama).isConnected)
        backend.lists["ollama"] = ["qwen3-vl:8b"]
        await board.lookForServers()
        XCTAssertEqual(board.state(.ollama).models, [.init(id: "qwen3-vl:8b")])
        XCTAssertEqual(board.connected, [.ollama])
        await board.use(.init(service: .ollama, model: .init(id: "qwen3-vl:8b")))
        XCTAssertEqual(model.vision, .passed)
        XCTAssertNotNil(board.move(.ollama, to: "http://example.com/v1"))
        XCTAssertNil(board.move(.ollama, to: "192.168.1.5:11434"))
        XCTAssertEqual(model.draft.service.baseURL.absoluteString, "http://192.168.1.5:11434/v1")
        XCTAssertEqual(model.vision, .unchecked, "another server is another model")
        XCTAssertNil(board.move(.ollama, to: ""))
        XCTAssertEqual(model.draft.service, .ollama)
    }

    // MARK: One press

    func testOnePressChecksTheKeyAndTheModel() async {
        let backend = FakeBackend(), model = AppModel(backend: backend), board = model.board
        backend.validKeys = ["good"]
        var works = await board.setUp(.openAI, key: "bad", model: "gpt-6.1-terra")
        XCTAssertFalse(works)
        XCTAssertEqual(board.problem(with: .openAI), "OpenAI did not accept this key.")
        XCTAssertNil(backend.keychain)
        works = await board.setUp(.anthropic, key: "good", model: "claude-sonnet-5-6")
        XCTAssertTrue(works)
        XCTAssertEqual(model.draft.model, "claude-sonnet-5-6")
        XCTAssertEqual(backend.visionCalls, 1, "only the chosen model is paid for")
        works = await board.setUp(.anthropic, key: "", model: "claude-sonnet-5-6")
        XCTAssertTrue(works)
        XCTAssertEqual(backend.visionCalls, 1)
    }

    func testANewKeyTakesBackEverythingSaidAboutTheOldOne() async {
        let backend = FakeBackend(grants: .executeAndTalk)
        _ = await connectedModel(backend)
        let model = AppModel(backend: backend), board = model.board
        model.loadSavedKey()
        await model.refreshPermissions()
        backend.validKeys = ["new"]
        await model.checkKeys()
        // Trying what is there first leaves its own words behind.
        backend.visionError = ProviderError.unauthorized
        backend.voiceError = ProviderError.unauthorized
        await board.use(.init(service: .openAI, model: .init(id: "another-model")))
        await model.voices.use(.openAI)
        await board.connect(.openAI, key: "wrong")
        XCTAssertNotNil(board.problem ?? board.state(.openAI).problem)
        XCTAssertNotNil(model.voices.problem)
        XCTAssertTrue(model.isKeyRefused)
        XCTAssertFalse(board.isMissed(.openAI, "another-model"), "it was the key, not the model")
        (backend.visionError, backend.voiceError) = (nil, nil)
        await board.setUp(.openAI, key: "new", model: model.draft.model)
        XCTAssertNil(board.problem)
        XCTAssertNil(board.problem(with: .openAI))
        XCTAssertNil(model.voices.problem)
        XCTAssertNil(model.notice)
        XCTAssertNil(model.missing)
        XCTAssertFalse(model.isKeyRefused)
        XCTAssertNil(model.setupNeeded)
    }

    func testOnlyTheFirstRunIsASetup() async {
        let backend = FakeBackend(grants: .executeAndTalk)
        let first = await connectedModel(backend)
        XCTAssertFalse(first.wasSetUp)
        await first.open(.typing)
        XCTAssertTrue(first.wasSetUp)
        XCTAssertTrue(AppModel(backend: backend).wasSetUp)
    }
}
