import CoreGraphics
import XCTest
import OpenVoiceCursorCore
@testable import LiveBrain

/// The hard lines: blocked apps, password fields, shortcut allowlist. Everything else runs without a question.
@MainActor final class HardLineTests: XCTestCase {
    private var desktop: FakeDesktop!
    private var sink: RecordingSink!
    private var frames: FakeFrames!

    override func setUp() async throws {
        desktop = FakeDesktop()
        sink = RecordingSink()
        frames = FakeFrames(makeFrame(id: 1))
    }

    private func perform(_ line: String, frame: LiveFrame? = nil) async throws -> Outcome {
        let gate = LiveGate()
        let executor = Executor(sink: sink, gate: gate, desktop: desktop, frames: frames)
        let context = StepContext(run: gate.ticket, turn: 1, frame: frame ?? makeFrame(id: 1), windows: desktop.windowList, front: desktop.front?.pid, focus: desktop.focused.element)
        return await executor.perform(try Step(line: line), context)
    }

    private func refused(_ line: String) async throws -> Rejection? { reason(try await perform(line)) }

    private func reason(_ outcome: Outcome) -> Rejection? {
        if case .refused(_, _, let reason, _) = outcome { return reason }
        return nil
    }

    func testPlainClickPostsOnce() async throws {
        let outcome = try await perform("click 100 60")
        XCTAssertTrue(outcome.ran)
        XCTAssertEqual(sink.actions, [.click(CGPoint(x: 100, y: 60), count: 1)])
    }

    func testBlockedAppUnderPointIsRefused() async throws {
        for app in ["com.1password.1password", "com.apple.keychainaccess", "com.apple.ScriptEditor2"] {
            desktop.bundles[42] = app
            do { let got = try await refused("click 100 60"); XCTAssertEqual(got, .blockedApp, app) }
        }
        XCTAssertTrue(sink.actions.isEmpty)
    }

    func testBlockedFrontAppRefusesTyping() async throws {
        desktop.front = (42, "com.apple.keychainaccess")
        do { let got = try await refused("type ls"); XCTAssertEqual(got, .blockedApp) }
        XCTAssertTrue(sink.actions.isEmpty)
    }

    func testOpeningBlockedAppIsRefused() async throws {
        do { let got = try await refused("open_app com.apple.keychainaccess"); XCTAssertEqual(got, .blockedApp) }
        XCTAssertTrue(desktop.opened.isEmpty)
    }

    func testATerminalTakesTyping() async throws {
        desktop.front = (42, "com.apple.Terminal")
        let outcome = try await perform("type ls")
        XCTAssertTrue(outcome.ran)
    }

    func testPasswordFieldAndSecureInputRefuseTyping() async throws {
        desktop.focused = LiveTarget(label: "", isPassword: true)
        do { let got = try await refused("type hunter2"); XCTAssertEqual(got, .secureField) }
        desktop.focused = known("", role: "AXTextField")
        desktop.secureInput = true
        do { let got = try await refused("type hunter2"); XCTAssertEqual(got, .secureField) }
        do { let got = try await refused("key tab"); XCTAssertEqual(got, .secureField) }
        XCTAssertTrue(sink.actions.isEmpty)
    }

    func testClickOnPasswordFieldIsRefused() async throws {
        desktop.targets = [LiveTarget(label: "Password", isPassword: true)]
        do { let got = try await refused("click 100 60"); XCTAssertEqual(got, .secureField) }
    }

    func testLogOutAndLockScreenShortcutsAreRefused() async throws {
        for line in ["key cmd+shift+q", "key opt+shift+cmd+q", "key ctrl+cmd+q"] {
            do { let got = try await refused(line); XCTAssertEqual(got, .blockedKey, line) }
        }
        XCTAssertTrue(sink.actions.isEmpty)
    }

    func testCommonShortcutsRunDirectly() async throws {
        for line in ["key cmd+t", "key cmd+tab", "key cmd+space", "key cmd+return", "key shift+return", "key ctrl+tab"] {
            let outcome = try await perform(line)
            XCTAssertTrue(outcome.ran, line)
        }
    }

    func testSendingDeletingAndDraggingRunDirectly() async throws {
        desktop.front = (42, "com.apple.MobileSMS")
        for label in ["Send", "发送", "Eliminar"] {
            desktop.targets = [known(label)]
            let outcome = try await perform("click 100 60")
            XCTAssertTrue(outcome.ran, label)
        }
        for line in ["key return", "type hola\\n", "key cmd+delete", "drag 10 10 150 90"] {
            let outcome = try await perform(line)
            XCTAssertTrue(outcome.ran, line)
        }
    }

    func testStaleTargetIsRefusedWithoutPosting() async throws {
        frames.latest = makeFrame(id: 2, mark: CGRect(x: 80, y: 50, width: 40, height: 20))
        let outcome = try await perform("click 100 60")
        XCTAssertEqual(reason(outcome), .staleTarget)
        XCTAssertGreaterThan(outcome.changed ?? 0, 0.08)
        XCTAssertTrue(sink.actions.isEmpty)
    }

    func testOwnWindowAtTargetIsRefused() async throws {
        desktop.windowList.insert(WindowStamp(id: 8, pid: getpid(), bounds: CGRect(x: 90, y: 50, width: 30, height: 30),
                                              isOwn: true), at: 0)
        let gate = LiveGate()
        let executor = Executor(sink: sink, gate: gate, desktop: desktop, frames: frames)
        let context = StepContext(run: gate.ticket, turn: 1, frame: makeFrame(id: 1), windows: desktop.windowList, front: desktop.front?.pid, focus: desktop.focused.element)
        let outcome = await executor.perform(try Step(line: "click 100 60"), context)
        XCTAssertEqual(reason(outcome), .ownWindow)
    }

    func testDisplayChangeAndOutOfImageAreRefused() async throws {
        do { let got = try await refused("click 500 60"); XCTAssertEqual(got, .outOfBounds) }
        desktop.displayRect = CGRect(x: 0, y: 0, width: 300, height: 120)
        do { let got = try await refused("click 100 60"); XCTAssertEqual(got, .displayChanged) }
    }

    func testAdvancedGateVoidsPost() async throws {
        let gate = LiveGate()
        let executor = Executor(sink: sink, gate: gate, desktop: desktop, frames: frames)
        let context = StepContext(run: gate.ticket, turn: 1, frame: makeFrame(id: 1), windows: desktop.windowList, front: desktop.front?.pid, focus: desktop.focused.element)
        gate.advance()
        let outcome = await executor.perform(try Step(line: "click 100 60"), context)
        XCTAssertEqual(reason(outcome), .superseded)
        XCTAssertTrue(sink.actions.isEmpty)
    }

    func testDragAlwaysReleasesTheButton() async throws {
        let canvas = known("", role: "AXGroup")
        desktop.targets = [canvas, canvas, canvas, canvas]
        let outcome = try await perform("drag 10 10 150 90")
        XCTAssertTrue(outcome.ran)
        XCTAssertEqual(sink.actions.first, .dragDown(CGPoint(x: 10, y: 10)))
        XCTAssertEqual(sink.actions.last, .dragUp(CGPoint(x: 150, y: 90)))
    }

    func testTypingSplitsLinesIntoReturnKeys() async throws {
        _ = try await perform("type ab\\ncd")
        XCTAssertEqual(sink.actions, [.text("ab"), .key(KeyChord("return")!), .text("cd")])
    }
}
