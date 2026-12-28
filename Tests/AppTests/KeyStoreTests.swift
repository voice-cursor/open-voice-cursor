import XCTest
@testable import OpenVoiceCursorApp

/// When the pasted key reaches the Keychain, comes back and goes away. The Keychain here is a fake: the suite never
/// touches the real one.
@MainActor final class KeyStoreTests: XCTestCase {
    func testCreatingTheModelReadsNoKeychain() {
        let backend = FakeBackend()
        backend.keychain = "saved-key"
        let model = AppModel(backend: backend)
        XCTAssertEqual(backend.keyReads, 0)
        XCTAssertEqual(model.draft.key, "")
    }

    func testAKeyThatPassesCheckModelIsSavedAndComesBackAtLaunch() async {
        let backend = FakeBackend()
        _ = await connectedModel(backend)
        XCTAssertEqual(backend.keychain, "test-key")

        let relaunched = AppModel(backend: backend)
        relaunched.loadSavedKey()
        XCTAssertEqual(relaunched.draft.key, "test-key")
        XCTAssertEqual(relaunched.vision, .passed, "it passed with this model before")
        XCTAssertEqual(backend.visionCalls, 1)

        // Another model has not been seen to work with it.
        backend.preferences.model = "other-model"
        let other = AppModel(backend: backend)
        other.loadSavedKey()
        XCTAssertEqual(other.vision, .unchecked)
    }

    func testAKeyThatFailsCheckModelIsNotSaved() async {
        let backend = FakeBackend()
        backend.visionError = URLError(.userAuthenticationRequired)
        let model = AppModel(backend: backend)
        model.draft.key = "  mistyped-key "
        await model.verifyModel()
        XCTAssertNil(backend.keychain)
    }

    func testAKeyFromTheLaunchEnvironmentIsNeverSaved() async {
        let backend = FakeBackend(environment: [ProviderDraft.environmentName: "env-key"])
        let model = AppModel(backend: backend)
        await model.verifyModel()
        XCTAssertEqual(model.vision, .passed)
        XCTAssertNil(backend.keychain)
    }

    func testForgetKeyIsTheOnlyWayItGoes() async {
        let backend = FakeBackend()
        let model = await connectedModel(backend)
        model.endSession()
        XCTAssertEqual(backend.keychain, "test-key", "ending a session keeps it")
        model.forgetKey()
        XCTAssertNil(backend.keychain)
        XCTAssertEqual(model.draft.key, "")
        let relaunched = AppModel(backend: backend)
        relaunched.loadSavedKey()
        XCTAssertEqual(relaunched.draft.key, "")
    }

    func testAKeyTypedBeforeLoadingWins() {
        let backend = FakeBackend()
        backend.keychain = "saved-key"
        let model = AppModel(backend: backend)
        model.draft.key = "typed-key"
        model.loadSavedKey()
        XCTAssertEqual(model.draft.key, "typed-key")
    }

    func testANewWorkingKeyReplacesTheSavedOne() async {
        let backend = FakeBackend()
        backend.keychain = "old-key"
        let model = AppModel(backend: backend)
        model.loadSavedKey()
        model.draft.key = "new-key"
        await model.verifyModel()
        XCTAssertEqual(backend.keychain, "new-key")
    }

    @MainActor func testAKeyInTheShellIsOfferedAndTakenOnlyWhenAsked() async {
        let backend = FakeBackend()
        backend.shell = "sk-test"
        let model = AppModel(backend: backend)
        await model.lookForKey()
        XCTAssertTrue(model.foundKey)
        XCTAssertEqual(model.draft.key, "")
        XCTAssertEqual(backend.visionCalls, 0)
        await model.useFoundKey()
        XCTAssertEqual(model.vision, .passed)
        XCTAssertEqual(backend.keychain, "sk-test")
    }

    @MainActor func testTheShellIsNotAskedWhenAKeyIsKnown() async {
        let backend = FakeBackend(environment: [ProviderDraft.environmentName: "sk-other"])
        backend.shell = "sk-test"
        let model = AppModel(backend: backend)
        await model.lookForKey()
        XCTAssertFalse(model.foundKey)
    }

    func testTheShellAnswersBetweenItsOwnWordsAndNeverHoldsTheAppUp() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("shell-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func shell(_ name: String, _ text: String) throws -> String {
            let url = folder.appendingPathComponent(name)
            try Data(("#!/bin/sh\n" + text).utf8).write(to: url)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
            return url.path
        }
        let chatty = try shell("chatty", "echo Welcome\nOPENAI_API_KEY=sk-test exec /bin/sh -c \"$2\"\n")
        let found = await ShellKey.find(shell: chatty)
        XCTAssertEqual(found, "sk-test")
        let empty = try shell("empty", "unset OPENAI_API_KEY\nexec /bin/sh -c \"$2\"\n")
        let none = await ShellKey.find(shell: empty)
        XCTAssertNil(none)
        let start = Date(), stuck = try shell("stuck", "exec sleep 20\n")
        let late = await ShellKey.find(shell: stuck, limit: 0.3)
        XCTAssertNil(late)
        XCTAssertLessThan(Date().timeIntervalSince(start), 5)
    }
}
