import LiveBrain
import LiveEngine
import OpenVoiceCursorCore
import Providers
import XCTest
@testable import OpenVoiceCursorApp

/// What the app hears of a session. The session is never started, so there is no screen, network or input.
@MainActor final class EngineRunTests: XCTestCase {
    private final class News: @unchecked Sendable {
        var events: [LabEvent] = []
        var ends: [String?] = []
    }

    private let history = TaskHistory()

    private func make() -> (EngineSession, EngineRun, News) {
        let news = News()
        let session = EngineSession(config: ProviderConfig(model: "gpt-6.1-terra", apiKey: "test"), settings: EngineSettings(model: "gpt-6.1-terra", effort: "low"))
        let callbacks = LiveCallbacks(onEvent: { news.events.append($0) }, onCaptureStopped: {},
                                      onEnded: { news.ends.append($0) })
        let recorder = EngineRecorder(SessionRecorder(toggle: RecordingSwitch(), trace: nil, model: "gpt-6.1-terra"), toggle: RecordingSwitch(),
                                      history: history)
        let run = EngineRun(session: session, recorder: recorder, callbacks: callbacks)
        return (session, run, news)
    }

    func testTheSettingsReachTheEngine() {
        var preferences = Preferences(), settings = EngineSettings(model: "gpt-6.1-terra", effort: "low")
        settings.take(preferences)
        XCTAssertFalse(settings.readAloud, "nothing is spoken unless asked for")
        preferences.readAloud = true
        preferences.shortcuts.switchMode = "ctrl+alt+k"
        settings.take(preferences)
        XCTAssertTrue(settings.readAloud)
        XCTAssertEqual(settings.ownShortcut, .init(code: 40, flags: [.maskControl, .maskAlternate]))
    }

    func testATaskIsToldFromStartToEnd() {
        let (session, run, news) = make()
        withExtendedLifetime(run) {
            session.onEvent(.working("Open the report"))
            session.onEvent(.title("Open report"))
            session.onEvent(.finished)
        }
        XCTAssertEqual(news.events.map(\.kind), [.instruction, .titled, .finished])
        XCTAssertEqual(news.events.map(\.note), ["Open the report", "Open report", nil])
        XCTAssertEqual(Set(news.events.map(\.run)), [1])
    }

    func testEachTaskHasItsOwnNumber() {
        let (session, run, news) = make()
        withExtendedLifetime(run) {
            session.onEvent(.working("One"))
            session.onEvent(.answered("Yes"))
            session.onEvent(.working("Two"))
            session.onEvent(.asked("Which?"))
        }
        XCTAssertEqual(news.events.map(\.run), [1, 1, 2, 2])
        XCTAssertEqual(news.events.map(\.kind), [.instruction, .answered, .instruction, .asked])
    }

    func testEscIsAPauseAndALostConnectionAFailure() {
        let (session, run, news) = make()
        withExtendedLifetime(run) {
            session.onEvent(.working("One"))
            session.onEvent(.paused("You pressed Esc.", byUser: true))
            session.onEvent(.paused("The connection was lost.", byUser: false))
            session.onEvent(.stopped)
        }
        XCTAssertEqual(news.events.dropFirst().map(\.kind), [.stopped, .failed, .stopped])
        XCTAssertEqual(news.events.dropFirst().map(\.reason), [.takeoverEscape, nil, .cancelled])
        XCTAssertEqual(news.events[2].note, "The connection was lost.")
    }

    func testTheEndOfASessionReachesTheApp() {
        let (session, run, news) = make()
        withExtendedLifetime(run) {
            session.onEvent(.ended("The picture of the screen stopped."))
            session.onEvent(.hungUp)
        }
        XCTAssertEqual(news.ends, ["The picture of the screen stopped.", nil])
        XCTAssertTrue(news.events.isEmpty)
    }

    /// Esc and Continue belong to one task; the next words begin another.
    func testTheWorkbenchListsOneTaskForEachRequest() async {
        let (session, run, _) = make()
        session.onEvent(.working("One"))
        session.onEvent(.paused("You pressed Esc.", byUser: true))
        XCTAssertEqual(history.tasks.map(\.state), [.paused])
        session.onEvent(.working("One"))
        session.onEvent(.answered("Yes"))
        session.onEvent(.working("Two"))
        XCTAssertEqual(history.tasks.map(\.said), ["Two", "One"])
        XCTAssertEqual(history.tasks.map(\.state), [.working, .finished])
        XCTAssertEqual(history.tasks[1].note, "Yes")
        await run.shutdown()
        XCTAssertEqual(history.tasks[0].state, .stopped)
    }

    func testNothingIsHeardAfterShutdown() async {
        let (_, run, news) = make()
        await run.shutdown()
        run.submit("Open the report", sentAt: 0)
        XCTAssertTrue(news.events.isEmpty)
    }
}
