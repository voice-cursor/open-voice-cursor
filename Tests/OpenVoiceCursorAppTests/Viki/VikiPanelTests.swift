import AppKit
import SwiftUI
import XCTest
@testable import OpenVoiceCursorApp

/// What the panel at the top right shows for each state of a session.
@MainActor final class VikiPanelStateTests: XCTestCase {
    private func hud(_ events: SessionEvent...) -> HUDState {
        var state = HUDState()
        events.forEach { state.apply($0) }
        return state
    }

    private func make(_ hud: HUDState = HUDState(), mode: AppModel.Mode = .live, starting: Bool = false, talking: Bool = false,
                      reconnecting: Bool = false, editing: Bool = false, notice: String? = nil) -> VikiPanelState? {
        .make(hud: hud, mode: mode, starting: starting, talking: talking, talkPending: false, reconnecting: reconnecting,
              voice: .idle, editing: editing, notice: notice)
    }

    func testNothingIsShownWithoutASession() {
        XCTAssertNil(make(mode: .idle))
        XCTAssertNil(make(mode: .idle, notice: "Connect OpenAI first."), "the workbench says that")
    }

    func testTheMicrophoneDecidesTheForm() {
        XCTAssertEqual(make()?.form, .typing)
        XCTAssertEqual(make(talking: true)?.form, .voice)
        XCTAssertEqual(make(talking: true)?.words, "Listening")
        XCTAssertEqual(make(talking: true, reconnecting: true)?.words, "Reconnecting…")
        XCTAssertEqual(make(talking: true, editing: true)?.form, .typing, "the field opens over the open microphone")
    }

    func testATaskIsNamedByTheModelAndStoppedBeforeTheSession() {
        var state = hud(SessionEvent(.started, run: 1, note: "Open the report"))
        XCTAssertEqual(make(state, talking: true)?.words, "Working…")
        XCTAssertEqual(make(state, talking: true)?.stop, .task)
        state.apply(SessionEvent(.titled, run: 1, note: "Open report"))
        XCTAssertEqual(make(state, talking: true)?.words, "Open report")
        XCTAssertEqual(make(state)?.task, "Open report")
        XCTAssertEqual(make(state)?.words, "Type a request")
        state.apply(SessionEvent(.finished, run: 1))
        XCTAssertEqual(make(state, talking: true)?.words, "Listening")
        XCTAssertNil(make(state)?.task)
        XCTAssertEqual(make(state)?.stop, .session)
        state.apply(SessionEvent(.started, run: 2, note: "Close it"))
        XCTAssertEqual(make(state, talking: true)?.words, "Working…", "the last name is not carried over")
    }

    func testTheCardHoldsTheAnswerButNotWhileTheUserWrites() {
        let state = hud(SessionEvent(.started, run: 1), SessionEvent(.answered, run: 1, note: "Two files."))
        XCTAssertEqual(make(state, talking: true)?.card, "Two files.")
        XCTAssertNil(make(state, talking: true, editing: true)?.card)
        XCTAssertEqual(make(hud(SessionEvent(.started, run: 1), SessionEvent(.failed, run: 1, note: "The connection was lost.")))?.card,
                       "The connection was lost.")
        XCTAssertNil(make(hud(SessionEvent(.started, run: 1), SessionEvent(.asked, run: 1)))?.card, "the question is on the screen itself")
    }

    func testASessionThatEndedByItselfSaysWhy() {
        var state = HUDState()
        state.fail("Screen capture stopped.")
        let shown = make(state, mode: .idle)
        XCTAssertEqual(shown?.stop, .dismiss)
        XCTAssertEqual(shown?.card, "Screen capture stopped.")
        XCTAssertEqual(shown?.takesText, false)
        XCTAssertEqual(make(starting: true)?.words, "Connecting…")
        XCTAssertEqual(make(starting: true)?.stop, .session)
    }
}

/// Switching between voice and typing. No panel here reaches the screen.
@MainActor final class VikiPanelTests: XCTestCase {
    private var panel: FakePanel!
    private var opens = 0

    private func running(_ backend: FakeBackend) async -> (AppModel, HUDPanelController, FakeLiveRun) {
        let model = await connectedModel(backend)
        await model.startExecute()
        return (model, makeController(model), backend.runs[0])
    }

    /// Only the test of a forgotten field shortens this, or a slow computer closes the field under the others.
    private var patience = Duration.seconds(10)

    private func makeController(_ model: AppModel) -> HUDPanelController {
        HUDPanelController(model: model, actions: .init(open: { [unowned self] in opens += 1 }), patience: patience,
                           makePanel: { [unowned self] in
            panel = FakePanel(contentRect: $0, styleMask: $1, backing: .buffered, defer: true)
            return panel
        })
    }

    func testTheShortcutStartsASessionWhenThereIsNone() {
        let viki = makeController(AppModel(backend: FakeBackend()))
        viki.switchInput()
        viki.typeTask()
        XCTAssertEqual(opens, 2)
        XCTAssertFalse(viki.state.typing)
        XCTAssertFalse(panel.shown)
    }

    func testTheFieldOpensOverTheMicrophoneAndTheTaskGoesOn() async {
        let (model, viki, run) = await running(FakeBackend(grants: .executeAndTalk))
        await model.toggleTalk()
        model.receive(SessionEvent(.started, run: 1, note: "Write a letter"), generation: model.generation)

        viki.switchInput()
        XCTAssertTrue(viki.state.typing && panel.hasKeyboard && model.talking)
        XCTAssertEqual(run.typing, [true])
        XCTAssertEqual([run.stops, run.voiceStops], [0, 0])

        viki.state.text = " in Spanish "
        viki.submit()
        XCTAssertEqual(run.submits, ["in Spanish"])
        XCTAssertEqual(run.typing, [true, false])
        XCTAssertFalse(viki.state.typing || panel.hasKeyboard || panel.allowsKey)
        XCTAssertTrue(panel.shown && model.talking, "Viki is back, still listening")

        viki.switchInput()
        viki.switchInput()
        XCTAssertFalse(viki.state.typing, "a second press closes the field")
        XCTAssertEqual(run.voiceStarts, 1)
    }

    func testFromTypingToVoice() async {
        let (model, viki, run) = await running(FakeBackend(grants: .executeAndTalk))
        viki.typeTask()
        viki.switchInput()
        XCTAssertFalse(viki.state.typing)
        while !model.talking { await Task.yield() }
        XCTAssertEqual(run.voiceStarts, 1)
    }

    func testWithoutTheMicrophoneTypingStays() async {
        let (model, viki, run) = await running(FakeBackend(grants: .execute))
        viki.switchInput()
        while model.notice == nil { await Task.yield() }
        XCTAssertFalse(model.talking)
        XCTAssertEqual(run.voiceStarts, 0)
        viki.typeTask()
        XCTAssertTrue(viki.state.typing)
    }

    /// As macOS tells it when another window takes the keyboard.
    private func loseKeyboard(_ viki: HUDPanelController) async throws {
        panel.hasKeyboard = false
        viki.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification))
        try await Task.sleep(for: .milliseconds(300))
    }

    func testAnEmptyFieldStaysWhenTheTaskTakesTheKeyboard() async throws {
        let (_, viki, run) = await running(FakeBackend(grants: .execute))
        // The click that opened the field came before it.
        run.lastUserPress = .now
        viki.typeTask()
        try await loseKeyboard(viki)
        XCTAssertTrue(viki.state.typing && panel.hasKeyboard)
        XCTAssertEqual(run.typing, [true], "the task waits all the time")
        viki.state.text = "Name it Beta"
        try await loseKeyboard(viki)
        XCTAssertTrue(panel.hasKeyboard, "the next letters belong here too")
        viki.submit()
        XCTAssertEqual(run.submits, ["Name it Beta"])
        XCTAssertEqual(run.typing, [true, false])
    }

    func testTheFieldDoesNotFightForTheKeyboard() async throws {
        let (_, viki, _) = await running(FakeBackend(grants: .execute))
        viki.typeTask()
        for _ in 1...4 { try await loseKeyboard(viki) }
        XCTAssertFalse(viki.state.typing || panel.hasKeyboard)
    }

    func testGoingToAnotherWindowLetsTheTaskGoOn() async throws {
        let (_, viki, run) = await running(FakeBackend(grants: .execute))
        viki.typeTask()
        run.lastUserPress = .now
        try await loseKeyboard(viki)
        XCTAssertFalse(viki.state.typing || panel.hasKeyboard, "an empty field closes")
        XCTAssertEqual(run.typing, [true, false])

        viki.typeTask()
        viki.state.text = "Name it"
        run.lastUserPress = .now
        try await loseKeyboard(viki)
        XCTAssertTrue(viki.state.typing && !viki.state.isWriting, "the words stay")
        XCTAssertEqual(run.typing, [true, false, true, false])
        panel.hasKeyboard = true
        viki.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification))
        XCTAssertEqual(run.typing.last, true, "back in the field")
    }

    func testATaskDoesNotWaitForAForgottenField() async throws {
        patience = .milliseconds(200)
        let (model, viki, run) = await running(FakeBackend(grants: .execute))
        viki.typeTask()
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertTrue(viki.state.typing, "no task waits")
        model.receive(SessionEvent(.started, run: 1), generation: model.generation)
        viki.state.text = "Name"
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertTrue(viki.state.typing, "something is written")
        viki.state.text = ""
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertFalse(viki.state.typing)
        XCTAssertEqual(run.typing, [true, false])
    }

    /// The panel can have the keyboard while the field in it does not, and then every letter is lost.
    func testTheFieldTakesTheLettersAlsoDuringATask() async throws {
        let (model, viki, run) = await running(FakeBackend(grants: .execute))
        for text in ["one", "two"] {
            model.receive(SessionEvent(.started, run: 1), generation: model.generation)
            model.receive(SessionEvent(.titled, run: 1, note: "Write the numbers"), generation: model.generation)
            try await Task.sleep(for: .milliseconds(100))
            viki.typeTask()
            let editor = try await focusedEditor()
            editor.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
            editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        }
        XCTAssertEqual(run.submits, ["one", "two"])
        // Something in the panel took the letters away from the field.
        viki.typeTask()
        _ = try await focusedEditor()
        panel.makeFirstResponder(nil)
        XCTAssertFalse(panel.firstResponder is NSTextView)
        let editor = try await focusedEditor()
        editor.insertText("three", replacementRange: NSRange(location: NSNotFound, length: 0))
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        XCTAssertEqual(run.submits.last, "three")
    }

    /// Leaves the main actor free while it waits, so the panel can do its part.
    private func focusedEditor() async throws -> NSTextView {
        let limit = ContinuousClock.now + .seconds(2)
        while !(panel.firstResponder is NSTextView), ContinuousClock.now < limit {
            // A panel on the screen does this by itself.
            panel.contentView?.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(10))
        }
        return try XCTUnwrap(panel.firstResponder as? NSTextView)
    }

    func testClosingTheFieldKeepsTheDraftAndSendsNothing() async {
        let (_, viki, run) = await running(FakeBackend(grants: .execute))
        viki.typeTask()
        viki.state.text = "Reply to"
        viki.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification))
        XCTAssertTrue(viki.state.typing, "another window does not lose the words")
        viki.cancelTyping()
        viki.state.text += " Sam"
        XCTAssertEqual(run.submits, [])
        viki.typeTask()
        XCTAssertEqual(viki.state.text, "Reply to Sam")
    }

    func testEndingTheSessionDiscardsTheDraftAndHidesThePanel() async {
        for end in [{ $0.endSession() }, { $0.forgetKey() }, { $0.draft.key = "other-key" }] as [@MainActor (AppModel) -> Void] {
            let (model, viki, _) = await running(FakeBackend(grants: .execute))
            viki.typeTask()
            viki.state.text = "Reply to Sam"
            end(model)
            XCTAssertEqual(viki.state.text, "")
            XCTAssertFalse(viki.state.typing || panel.hasKeyboard || panel.allowsKey)
            await drainMain()
            XCTAssertFalse(panel.shown)
        }
    }

    func testAPanelThatMacOSTookOutOfEverySpaceComesBack() async throws {
        let (model, _, _) = await running(FakeBackend(grants: .execute))
        await drainMain()
        try await Task.sleep(for: .milliseconds(300))
        let usual = panel.collectionBehavior
        XCTAssertTrue(usual.contains(.canJoinAllSpaces))
        XCTAssertEqual(panel.behaviors, [usual], "a panel that is on its space is left alone")

        model.endSession()
        await drainMain()
        panel.isOnSpace = false
        await model.startExecute()
        for _ in 0..<100 where panel.behaviors.count < 3 { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(panel.behaviors, [usual, [], usual])
    }

    func testTheStopButtonEndsTheTaskOrTheSession() async {
        let (model, viki, run) = await running(FakeBackend(grants: .execute))
        model.receive(SessionEvent(.started, run: 1), generation: model.generation)
        viki.stop(.task)
        XCTAssertEqual(run.stops, 1)
        XCTAssertTrue(model.hasLive)
        viki.stop(.session)
        XCTAssertFalse(model.hasLive)
    }

    /// The field in the panel itself, once it has taken the keyboard.
    private func editor() throws -> NSTextView {
        let limit = Date().addingTimeInterval(2)
        panel.contentView?.layoutSubtreeIfNeeded()
        while !(panel.firstResponder is NSTextView), Date() < limit { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        return try XCTUnwrap(panel.firstResponder as? NSTextView)
    }

    func testReturnSendsAndEscapeOnlyClosesTheField() async throws {
        let (_, viki, run) = await running(FakeBackend(grants: .execute))
        viki.typeTask()
        viki.state.text = "Open Notes"
        try editor().doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        XCTAssertFalse(viki.state.typing)
        XCTAssertEqual(run.submits, [])
        viki.typeTask()
        try editor().doCommand(by: #selector(NSResponder.insertNewline(_:)))
        XCTAssertEqual(run.submits, ["Open Notes"])
        XCTAssertEqual(run.stops, 0)
    }

    func testLostVoiceComesBackOrLeavesTyping() async {
        let (model, _, run) = await running(FakeBackend(grants: .executeAndTalk))
        await model.toggleTalk()
        run.statuses[0](.reconnecting)
        await drainMain()
        XCTAssertTrue(model.reconnecting && model.talking)
        run.statuses[0](.listening)
        await drainMain()
        XCTAssertFalse(model.reconnecting)
        run.statuses[0](.reconnecting)
        run.statuses[0](.failed)
        await drainMain()
        XCTAssertFalse(model.reconnecting || model.talking)
        XCTAssertEqual(model.notice, "Voice stopped. You can type instead.")
    }

    // MARK: Pictures

    func testDrawsEveryForm() async throws {
        let backend = FakeBackend(grants: .executeAndTalk)
        let (model, viki, _) = await running(backend)
        func draw(_ name: String, hint: Bool = false) throws {
            try render(HUDView(model: model, hud: viki.state, showsHint: hint), name: "viki-\(name)")
        }
        try draw("typing", hint: true)
        model.receive(SessionEvent(.started, run: 1), generation: model.generation)
        model.receive(SessionEvent(.titled, run: 1, note: "Rename the screenshots"), generation: model.generation)
        try draw("typing-task")
        await model.toggleTalk()
        try draw("voice-task")
        let answer = "The report has three parts. The first is about revenue, the second about cost, and the last lists what is still open."
        model.receive(SessionEvent(.answered, run: 1, note: answer), generation: model.generation)
        try draw("voice-answer", hint: true)
        viki.state.typing = true
        viki.state.text = "Now send it to Sam"
        try draw("typing-open")
        model.receive(SessionEvent(.started, run: 2), generation: model.generation)
        viki.state.isWriting = true
        try draw("typing-waits")
        (viki.state.typing, viki.state.isWriting) = (false, false)
        model.receive(SessionEvent(.answered, run: 2, note: answer), generation: model.generation)
        model.toggleRecording()
        viki.state.side = .left
        try draw("voice-left", hint: true)
    }
}

final class FakePanel: HUDPanel {
    var hasKeyboard = false
    private(set) var shown = false
    /// False once macOS has taken the panel out of every space.
    var isOnSpace = true
    private(set) var behaviors: [NSWindow.CollectionBehavior] = []

    override var isVisible: Bool { shown }
    override var isOnActiveSpace: Bool { isOnSpace }
    override var collectionBehavior: NSWindow.CollectionBehavior { didSet { behaviors.append(collectionBehavior) } }
    override var isKeyWindow: Bool { hasKeyboard }
    override func makeKeyAndOrderFront(_ sender: Any?) { (hasKeyboard, shown) = (true, true) }
    override func orderFrontRegardless() { shown = true }
    override func orderOut(_ sender: Any?) { (hasKeyboard, shown) = (false, false) }
}
