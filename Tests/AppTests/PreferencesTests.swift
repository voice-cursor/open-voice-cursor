import AppKit
import Carbon
import OpenVoiceCursorCore
import XCTest
@testable import OpenVoiceCursorApp

@MainActor final class PreferencesTests: XCTestCase {
    private var folder: URL!
    private var url: URL { folder.appendingPathComponent("open-voice-cursor/config.json") }

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("preferences-\(UUID().uuidString)")
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    func testAFileMayNameOnlyWhatItChanges() throws {
        let read = try Preferences.parse(#"{"actionSpeed":"slow","shortcuts":{"talk":"rightOption"},"somethingNewer":1}"#).get()
        XCTAssertEqual(read.actionSpeed, .slow)
        XCTAssertEqual(read.shortcuts.switchMode, "ctrl+space")
        XCTAssertEqual(read.model, Preferences().model)
        XCTAssertEqual(try Preferences.parse(read.text).get(), read)
    }

    func testWhatIsWrongIsNamed() {
        let cases = [("{", "not valid JSON"), (#"{"theme":"pink"}"#, "theme: “pink”"), (#"{"fast":"yes"}"#, "fast: "),
                     (#"{"effort":"huge"}"#, "effort: “huge”"), (#"{"shortcuts":{"switchMode":"space"}}"#, "shortcuts.switchMode: “space”"),
                     (#"{"instructions":"\#(String(repeating: "a", count: 32_769))"}"#, "instructions: ")]
        for (text, expected) in cases {
            guard case .failure(let problem) = Preferences.parse(text) else { XCTFail(expected); continue }
            XCTAssertTrue(problem.message.contains(expected), problem.message)
        }
    }

    func testTheFileIsWrittenOnTheFirstChangeAndIsPrivate() throws {
        let file = PreferencesFile(url: url)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), "looking writes nothing")
        var next = file.value
        next.fast = false
        file.set(next)
        XCTAssertEqual(PreferencesFile(url: url).value, next)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int, 0o600)
        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertFalse(text.lowercased().contains("key\""), "no key is ever part of it")
    }

    func testAnEditorCanChangeItWhileTheAppRuns() async throws {
        let file = PreferencesFile(url: url)
        file.create()
        let changed = expectation(description: "read again")
        file.onChange = { changed.fulfill() }
        try Data(#"{"theme":"dark"}"#.utf8).write(to: url, options: .atomic)
        await fulfillment(of: [changed], timeout: 5)
        XCTAssertEqual(file.value.theme, .dark)
    }

    func testAnUnfinishedEditIsNeverWrittenOver() throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{ half".utf8).write(to: url)
        let file = PreferencesFile(url: url)
        XCTAssertNotNil(file.problem)
        var next = file.value
        next.fast = false
        file.set(next)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "{ half")
        XCTAssertNotNil(file.save("{"))
        XCTAssertNil(file.save("{}"))
        XCTAssertNil(file.problem)
        XCTAssertEqual(file.value, Preferences())
    }

    func testAFileThatIsALinkStaysOne() throws {
        let real = folder.appendingPathComponent("dotfiles.json")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: real)
        try FileManager.default.createSymbolicLink(at: url, withDestinationURL: real)
        let file = PreferencesFile(url: url)
        var next = file.value
        next.theme = .light
        file.set(next)
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: url.path), real.path)
        XCTAssertEqual(try Preferences.parse(String(contentsOf: real, encoding: .utf8)).get().theme, .light)
    }

    // MARK: In the app

    func testARunningSessionFollowsAChange() async {
        let backend = FakeBackend(grants: .execute), model = await connectedModel(backend)
        await model.startExecute()
        model.change { $0.actionSpeed = .slow }
        XCTAssertEqual(backend.runs[0].applied.last?.actionSpeed, .slow)
        XCTAssertEqual(backend.preferences.actionSpeed, .slow)
        backend.preferences.instructions = "Answer in French."
        backend.onPreferences()
        XCTAssertEqual(backend.runs[0].applied.last?.instructions, "Answer in French.")
        XCTAssertTrue(model.hasLive)
    }

    func testAnotherModelFromTheFileKeepsTheKeyAndNeedsACheck() async {
        let backend = FakeBackend(), model = await connectedModel(backend)
        backend.preferences.model = "gpt-6.2-sol"
        backend.preferences.recordSessions = true
        backend.onPreferences()
        XCTAssertEqual([model.draft.model, model.draft.key], ["gpt-6.2-sol", "test-key"])
        XCTAssertEqual(model.vision, .unchecked)
        XCTAssertTrue(model.isRecording && model.recording.isOn)
    }

    func testResetKeepsTheKeyAndMendsTheFile() async {
        let backend = FakeBackend(), model = await connectedModel(backend)
        model.change { ($0.instructions, $0.theme) = ("Be brief.", .dark) }
        backend.preferencesProblem = "This is not valid JSON."
        model.resetPreferences()
        XCTAssertEqual(model.preferences, Preferences())
        XCTAssertEqual(backend.preferences, Preferences())
        XCTAssertNil(model.preferencesProblem)
        XCTAssertEqual(backend.keychain, "test-key")
    }

    func testRecordingStartsOffAndStaysAsTheUserLeftIt() {
        let backend = FakeBackend()
        XCTAssertFalse(AppModel(backend: backend).recording.isOn)
        for on in [true, false] {
            AppModel(backend: backend).toggleRecording()
            let relaunched = AppModel(backend: backend)
            XCTAssertEqual([relaunched.isRecording, relaunched.recording.isOn], [on, on])
        }
    }

    func testTheSearchFindsARowByItsWords() {
        XCTAssertEqual(Setting.found("any app"), [.switchMode])
        XCTAssertEqual(Setting.found("openai"), [.fast])
        XCTAssertEqual(Setting.found("zebra"), [])
        XCTAssertEqual(Set(SettingsPage.allCases.flatMap { $0.sections.flatMap(\.rows) }), Set(Setting.allCases), "every row has a page")
    }

    // MARK: Shortcuts

    func testAShortcutIsWrittenAndReadTheSame() {
        for text in ["ctrl+space", "ctrl+alt+cmd+r", "f5", "shift+cmd+/"] { XCTAssertEqual(Shortcut(text)?.text, text) }
        XCTAssertEqual(Shortcut("Cmd + Shift + K")?.label, "⇧⌘ K")
        XCTAssertEqual(Shortcut.standard.label, "⌃ Space")
        for text in ["", "space", "shift+a", "ctrl", "ctrl+a+b", "ctrl+banana"] { XCTAssertNil(Shortcut(text), text) }
    }

    func testOnlyTheStandardOneGivesWayToMacOS() {
        XCTAssertEqual(Shortcut.effective("ctrl+space", taken: { _ in false }), .standard)
        XCTAssertEqual(Shortcut.effective("ctrl+space", taken: { $0 == .standard }), .fallback)
        XCTAssertEqual(Shortcut.effective("cmd+shift+k", taken: { _ in true })?.text, "shift+cmd+k", "a choice is never swapped")
        XCTAssertNil(Shortcut.effective("", taken: { _ in false }), "turned off")
    }
}
