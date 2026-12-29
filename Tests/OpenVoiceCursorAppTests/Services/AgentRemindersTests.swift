import CodingAgents
import XCTest
@testable import OpenVoiceCursorApp

@MainActor final class AgentRemindersTests: XCTestCase {
    private var backend: FakeBackend!
    private var model: AppModel!

    override func setUp() async throws {
        backend = FakeBackend(environment: ["OPENAI_API_KEY": "k"], grants: .executeAndTalk)
        model = AppModel(backend: backend)
        model.change { $0.codingAgents = true }
        _ = model.reminders
    }

    private func session(_ id: Int, _ title: String, _ state: AgentSummary.State) -> AgentSummary {
        AgentSummary(id: "codex:\(id)", app: .codex, title: title, folder: "~/code", place: "Codex in a terminal", state: state, updated: Date(timeIntervalSince1970: 0))
    }

    /// One look at the sessions, and what comes of it.
    private func look(_ sessions: AgentSummary...) async {
        backend.shelf.listings = [.codex: AgentListing(sessions)]
        await model.agents.lookForOpen()
        try? await Task.sleep(for: .milliseconds(30))
    }

    private var shown: [String] { model.reminders.toasts.filter { !$0.isLeaving }.map { "\($0.title): \($0.detail)" } }

    func testTellsOfFinishedWorkAndGoesAway() async {
        backend.shelf.talk = AgentConversation([.init(.user, "Fix it"), .init(.agent, "## **All** tests pass\nMore")], opensIn: "ChatGPT")
        await look(session(1, "Fix the login", .working))
        XCTAssertEqual(shown, [])
        await look(session(1, "Fix the login", .idle))
        XCTAssertEqual(shown, ["Fix the login: All tests pass"])
        backend.secondsSinceInput = 100
        for _ in 0..<20 { model.reminders.tick() }
        XCTAssertEqual(shown.count, 1, "nobody was there to see it")
        backend.secondsSinceInput = 0
        for _ in 0..<AgentReminders.stay { model.reminders.tick() }
        XCTAssertEqual(shown, [])
    }

    func testWhatNeedsTheUserStaysUntilItIsSeenTo() async {
        await look(session(1, "Move billing", .working), session(2, "Notes", .working))
        await look(session(1, "Move billing", .needsApproval), session(2, "Notes", .idle))
        XCTAssertEqual(shown.first, "Move billing: Needs your approval")
        XCTAssertEqual(shown.count, 2)
        for _ in 0..<20 { model.reminders.tick() }
        XCTAssertEqual(shown, ["Move billing: Needs your approval"])
        await look(session(1, "Move billing", .working), session(2, "Notes", .idle))
        XCTAssertEqual(shown, [])
    }

    func testStaysQuietAboutWhatTheUserKnows() async {
        backend.shelf.talk = AgentConversation(ending: .interrupted)
        await look(session(1, "Fix", .working))
        await look(session(1, "Fix", .idle))
        XCTAssertEqual(shown, [], "the user stopped it")
        backend.shelf.talk = AgentConversation()
        model.reminders.isInView = { $0 == "codex:1" }
        await look(session(1, "Fix", .working))
        await look(session(1, "Fix", .idle))
        XCTAssertEqual(shown, [], "it is on the page before them")
        model.reminders.isInView = { _ in false }
        model.change { $0.agentReminders = .sent }
        await look(session(1, "Fix", .working))
        await look(session(1, "Fix", .idle))
        XCTAssertEqual(shown, [], "nothing was sent to it from here")
        model.change { $0.agentReminders = .off }
        await look(session(1, "Fix", .needsApproval))
        XCTAssertEqual(shown, [])
    }

    func testAFailureSaysWhy() async {
        backend.shelf.talk = AgentConversation([.init(.agent, "Working on it"), .init(.status, "This turn failed. No credit")], ending: .failed)
        await look(session(1, "Fix", .working))
        await look(session(1, "Fix", .idle))
        XCTAssertEqual(model.reminders.toasts.first?.kind, .failed)
        XCTAssertEqual(shown, ["Fix: This turn failed. No credit"])
    }

    func testVikiKnowsOfItAndSaysItButNotDuringATask() async throws {
        await model.verifyModel()
        let started = await model.startExecute()
        XCTAssertTrue(started)
        let run = try XCTUnwrap(backend.runs.last)
        await look(session(1, "Fix", .working), session(2, "Bill", .working))
        model.receive(SessionEvent(.started, run: 1), generation: model.generation)
        await look(session(1, "Fix", .idle), session(2, "Bill", .needsApproval))
        XCTAssertEqual(shown, ["Bill: Needs your approval"], "finished work can wait until the task has let go of the mouse")
        model.receive(SessionEvent(.finished, run: 1), generation: model.generation)
        model.reminders.tick()
        XCTAssertEqual(shown.count, 2)
        XCTAssertEqual(run.said, ["Codex needs you: Bill.", "Codex finished: Fix."])
        XCTAssertEqual(run.reminders.map(\.ref), ["codex:2", "codex:1"])
        model.endSession()
        _ = await model.startExecute()
        XCTAssertEqual(backend.runs.last?.reminders.count, 2, "the next session knows them too")
    }

    func testDrawsTheToasts() async throws {
        let state = HUDController()
        func draw(_ name: String, spread: Bool = false) throws { try render(HUDView(model: model, hud: state, showsHint: spread), name: "toast-\(name)") }
        backend.shelf.talk = AgentConversation([.init(.agent, "It now waits for the page itself, and passes ten times in a row.")])
        await look(session(1, "Fix the login test", .working), session(2, "Move billing to the new API", .working), session(3, "Write the release notes", .working))
        await look(session(1, "Fix the login test", .idle), session(2, "Move billing to the new API", .working), session(3, "Write the release notes", .working))
        try draw("alone")
        await model.verifyModel()
        _ = await model.startExecute()
        await model.toggleTalk()
        try draw("finished")
        await look(session(1, "Fix the login test", .idle), session(2, "Move billing to the new API", .needsApproval), session(3, "Write the release notes", .idle))
        try draw("stack")
        try draw("spread", spread: true)
        model.reminders.dismiss("codex:1")
        model.reminders.dismiss("codex:3")
        try await Task.sleep(for: .milliseconds(300))
        try draw("needs")
    }
}
