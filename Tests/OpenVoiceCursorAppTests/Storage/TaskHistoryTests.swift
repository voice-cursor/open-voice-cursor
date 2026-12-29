import Providers
import XCTest
@testable import OpenVoiceCursorApp

@MainActor final class TaskHistoryTests: XCTestCase {
    private let history = TaskHistory()
    private var now: TimeInterval = 100
    private var written: [(name: String, data: Data)] = []

    private func makeLog(recording: Bool = false) -> TaskLog {
        let toggle = RecordingSwitch()
        toggle.isOn = recording
        return TaskLog(history: history, recording: toggle, clock: { [unowned self] in now },
                       price: { usage, model in model == "m" ? Double(usage.input) / 1000 : nil }) { [unowned self] in written.append(($1, $0)) }
    }

    private func plan(_ id: String, _ request: String) -> [String: String] {
        ["id": id, "request": request, "message": "Request: \(request)", "model": "m", "effort": "low", "app": "Notes", "picture": "\(id).jpg"]
    }

    func testATaskHoldsItsRequestsAndCommands() {
        let log = makeLog()
        log.begin("Open Notes")
        log.note("plan", plan("1", "Open Notes"))
        now += 0.9
        log.note("command", ["id": "1", "line": "a"])
        now += 0.1
        log.note("do", ["id": "1", "line": #"["click",1,2]"#])
        now += 0.2
        log.note("did", ["id": "1", "sent": "yes", "receipt": "clicked"])
        log.note("do", ["id": "1", "line": #"["wait"]"#])
        log.note("did", ["id": "1", "error": "cancelled"])
        now += 1
        log.end(.finished, note: "Done.")

        let task = history.tasks[0]
        XCTAssertEqual([task.said, task.app, task.note], ["Open Notes", "Notes", "Done."])
        XCTAssertEqual(task.seconds ?? 0, 2.2, accuracy: 0.001)
        XCTAssertEqual(task.requests.count, 1)
        XCTAssertEqual(task.requests[0].first ?? 0, 0.9, accuracy: 0.001)
        XCTAssertEqual(task.requests[0].commands.map(\.outcome), ["sent", "interrupted"])
        XCTAssertEqual(task.requests[0].commands[0].at, 1, accuracy: 0.001)
        XCTAssertEqual(task.requests[0].commands[0].took ?? 0, 0.2, accuracy: 0.001)
        XCTAssertEqual(task.spans.map(\.kind), [.thinking, .acting])
        XCTAssertEqual([task.time(.thinking), task.time(.acting)].map { ($0 * 10).rounded() }, [9, 2])
        XCTAssertEqual(TaskPage.summary(task.requests[0]), "first command after 0.9 s · 2 commands, 1 not carried out")
        XCTAssertTrue(written.isEmpty, "nothing goes to disk while recording is off")
    }

    /// The model is asked while the user still speaks, also when an older task ended long ago.
    func testARequestCanBeOlderThanItsTask() {
        let log = makeLog()
        log.begin("One")
        log.end(.finished)
        now += 500
        log.note("plan", plan("1", "Two"))
        now += 0.6
        log.note("command", ["id": "1"])
        log.begin("Two")
        log.note("do", ["id": "1", "line": "x"])
        XCTAssertEqual(history.tasks[0].requests[0].at, -0.6, accuracy: 0.001)
        XCTAssertEqual(history.tasks[0].spans.map(\.to).map { abs($0) < 0.001 }, [true], "a command that still runs has no length yet")
    }

    func testTasksOfEarlierVersionsAreStillRead() throws {
        let old = #"{"id":"1","started":"2026-12-25T10:00:00Z","said":"Open","state":"finished","requests":[{"id":"r","at":0,"message":"","model":"m","effort":"low","app":"","picture":"","first":0.5,"commands":[{"at":0.5,"line":"x","outcome":"sent","receipt":""}]}]}"#
        let task = try TaskLog.decoder.decode(TaskRecord.self, from: Data(old.utf8))
        XCTAssertEqual(task.spans.map(\.kind), [.thinking])
    }

    func testARequestThatNewerWordsOvertookIsNotShown() {
        let log = makeLog()
        log.begin("Open")
        log.note("plan", plan("1", "Open"))
        log.note("plan", plan("2", "Open Notes"))
        log.note("command", ["id": "1"])
        log.note("do", ["id": "2", "line": "x"])
        XCTAssertEqual(history.tasks[0].requests.map(\.id), ["2"])
        XCTAssertEqual(history.tasks[0].said, "Open Notes")
    }

    func testARecordedTaskComesBackAtTheNextLaunch() async throws {
        let log = makeLog(recording: true)
        log.begin("Open Notes")
        log.note("plan", plan("1", "Open Notes"))
        log.note("do", ["id": "1", "line": "x"])
        log.finish()
        XCTAssertEqual(written.count, 1)

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("history-\(UUID().uuidString)")
        let session = root.appendingPathComponent("2026-12-25")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: session, withIntermediateDirectories: true)
        try written[0].data.write(to: session.appendingPathComponent(written[0].name))
        try Data("picture".utf8).write(to: session.appendingPathComponent("1.jpg"))
        try Data("{".utf8).write(to: session.appendingPathComponent("task-broken.json"))

        let next = TaskHistory()
        await next.load(from: root.path)
        XCTAssertEqual(next.tasks.map(\.said), ["Open Notes"])
        XCTAssertEqual(next.tasks[0].state, .stopped)
        XCTAssertEqual(next.picture(of: next.tasks[0].requests[0], in: next.tasks[0]), Data("picture".utf8))
        await next.load(from: root.path)
        XCTAssertEqual(next.tasks.count, 1)
    }

    /// Recording turned on in the middle of a task keeps the next one, not what was said before.
    func testATaskBegunWithoutRecordingIsNeverWritten() {
        let toggle = RecordingSwitch()
        let log = TaskLog(history: history, recording: toggle) { [unowned self] in written.append(($1, $0)) }
        log.begin("One")
        toggle.isOn = true
        log.end(.finished)
        XCTAssertTrue(written.isEmpty)
        log.begin("Two")
        log.end(.finished)
        XCTAssertEqual(written.count, 1)
    }

    private func usage(_ id: String, _ input: Int) -> [String: String] { ["id": id, "input": "\(input)", "cached": "5", "written": "0", "output": "2"] }

    func testATaskCostsWhatAllItsRequestsCost() throws {
        let log = makeLog(recording: true)
        // Asked while the user still spoke, and overtaken by newer words.
        log.note("plan", plan("1", "Open"))
        log.begin("Open Notes")
        log.note("plan", plan("2", "Open Notes"))
        XCTAssertEqual(history.tasks[0].cost, "")
        log.note("usage", usage("1", 10))
        log.note("do", ["id": "2", "line": "x"])
        XCTAssertEqual(history.tasks[0].cost, "$0.010", "one is still on its way")
        log.end(.finished)
        XCTAssertEqual(history.tasks[0].cost, "$0.010+")
        log.begin("Next")
        // The count comes after the last command.
        log.note("usage", usage("2", 20))
        log.note("usage", usage("2", 20))
        let task = try XCTUnwrap(history.tasks.last)
        XCTAssertEqual([task.cost, history.tasks[0].cost], ["$0.030", ""])
        XCTAssertEqual(task.spent?.input, 30)
        XCTAssertEqual(task.requests.first?.spent?.cached, 5)
        let last = try TaskLog.decoder.decode(TaskRecord.self, from: XCTUnwrap(written.last).data)
        XCTAssertEqual(last.spent?.counted, 2, "written again with the late count")
        XCTAssertEqual(Set(written.map(\.name)).count, 1)
    }

    func testAmounts() {
        func amount(_ dollars: Double?, counted: Int = 1) -> String {
            TaskSpending(requests: 2, counted: counted, input: 12_000, output: 345, dollars: dollars).amount()
        }
        XCTAssertEqual(amount(nil, counted: 2), "12,345 tokens")
        XCTAssertEqual(amount(nil), "12,345+ tokens")
        XCTAssertEqual([0.00001, 0.0042, 0.018, 1.2].map { amount($0, counted: 2) }, ["<$0.0001", "$0.0042", "$0.018", "$1.20"])
        XCTAssertEqual(amount(0.018, counted: 0), "")
        let log = makeLog()
        log.begin("x")
        log.note("plan", plan("1", "x").merging(["model": "other"]) { $1 })
        log.note("usage", usage("1", 10))
        XCTAssertEqual(history.tasks[0].cost, "12 tokens")
    }

    func testOnlySoManyTasksAndPicturesAreKept() {
        let log = makeLog()
        for index in 0..<(TaskHistory.limit + 5) {
            log.begin("Task \(index)")
            log.end(.finished)
        }
        XCTAssertEqual(history.tasks.count, TaskHistory.limit)
        XCTAssertEqual(history.tasks[0].said, "Task \(TaskHistory.limit + 4)")
        let names = (0...TaskHistory.pictureLimit).map { _ in log.picture(Data("x".utf8)) }
        func picture(_ name: String) -> Data? {
            history.picture(of: .init(id: "", at: 0, message: "", model: "", effort: "", app: "", picture: name), in: history.tasks[0])
        }
        XCTAssertNil(picture(names[0]))
        XCTAssertNotNil(picture(names[1]))
    }

    func testSearchAndFilter() {
        let request = TaskRecord.Request(id: "1", at: 0, message: "", model: "", effort: "", app: "Safari", picture: "",
                                         commands: [.init(at: 0, line: #"["type","hello"]"#, outcome: "sent", receipt: "")])
        let task = TaskRecord(said: "Read the page", state: .paused, requests: [request])
        for words in ["", "PAGE", "safari", "hello"] { XCTAssertTrue(task.matches(words), words) }
        XCTAssertFalse(task.matches("mail"))
        XCTAssertEqual(TaskFilter.allCases.filter { $0.takes(.paused) }, [.all, .stopped])
    }

    func testThePointOfACommand() {
        XCTAssertEqual(TaskPage.spot(#"["click",620,340]"#), CGPoint(x: 620, y: 340))
        for line in [#"["type","1"]"#, #"["click"]"#, "", "wait"] { XCTAssertNil(TaskPage.spot(line), line) }
    }

    func testDaysReadAsPeopleSayThem() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        let now = Date(timeIntervalSince1970: 1_798_200_000)
        let names = [0, 1, 3, 30].map { TasksPage.name(now.addingTimeInterval(-Double($0) * 86_400), now: now, calendar: calendar) }
        XCTAssertEqual(names, ["Today", "Yesterday", "Tuesday", "25 November 2026"])
    }
}
