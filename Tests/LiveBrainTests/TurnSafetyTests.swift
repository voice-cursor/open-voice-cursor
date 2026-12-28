import CoreGraphics
import XCTest
import OpenVoiceCursorCore
@testable import LiveBrain

/// What an older request, watcher or stop may still do once something newer has begun: nothing.
@MainActor final class TurnSafetyTests: XCTestCase {
    private static let calm = [UInt8](repeating: 100, count: 2560)
    private static let changed = [UInt8](repeating: 200, count: 40) + calm.dropFirst(40)

    /// What each request carried, and which ones were cancelled while they were streaming.
    private final class Server: @unchecked Sendable {
        private let lock = NSLock()
        private var list: [String] = [], cut: Set<Int> = []
        var inputs: [String] { lock.withLock { list } }
        var cancelled: Set<Int> { lock.withLock { cut } }
        func add(_ request: URLRequest) -> Int {
            let body = (try? JSONSerialization.jsonObject(with: request.httpBody ?? Data())) as? [String: Any]
            let text = (body?["input"] as? [[String: Any]] ?? []).compactMap { $0["content"] as? String }.joined(separator: "\n")
            return lock.withLock { list.append(text); return list.count }
        }
        func hold(_ call: Int, ms: UInt64) async throws {
            do { try await Task.sleep(nanoseconds: ms * 1_000_000) } catch {
                lock.withLock { _ = cut.insert(call) }
                throw error
            }
        }
    }

    private let server = Server(), events = Collector(), sink = RecordingSink(), frames = FakeFrames(makeFrame(id: 1, signature: calm))

    private func start(_ reply: @escaping @Sendable (Int, (String) -> Void, Server) async throws -> Void) -> LiveBrain {
        let (server, events) = (server, events)
        let brain = LiveBrain(options: LiveOptions(), key: "k", frames: frames, desktop: FakeDesktop(), sink: sink, log: nil,
                              onEvent: { events.add($0) }, reader: { request, _, first, line in
            let call = server.add(request)
            first()
            try await reply(call, line, server)
        })
        brain.start()
        return brain
    }

    func testAWaitThatEndedEarlyLeavesTheNextRequestAlone() async {
        let brain = start { call, line, server in
            if call == 1 { line("wait 5000") } else { try await server.hold(call, ms: 250); line("done") }
        }
        brain.submit("Close the warning")
        _ = await waitUntil { self.events.kinds().contains(.command) }
        try? await Task.sleep(nanoseconds: 30_000_000)
        // Ends the wait and starts the next request at once.
        frames.latest = makeFrame(id: 2, signature: Self.changed)
        _ = await waitUntil { self.events.saidDone() }
        XCTAssertEqual(server.inputs.count, 2)
        XCTAssertEqual(server.cancelled, [])
    }

    /// The change came while the reply was still arriving. Its click is judged by its own target, its key by the screen.
    func testAChangeDuringTheReplyCancelsNothingButStopsWhatItConcerns() async {
        for (changed, line, runs) in [(Self.changed, "click 100 60", true), ([UInt8](repeating: 200, count: 2560), "key return", false)] {
            let frames = frames, before = server.inputs.count, sent = sink.actions.count, ends = events.kinds().filter { $0 == .finished }.count
            frames.latest = makeFrame(id: 1, signature: Self.calm)
            let brain = start { call, reply, server in
                guard call == before + 1 else { return reply("done") }
                reply("click 20 20")
                try await server.hold(call, ms: 100)
                frames.latest = makeFrame(id: 2, signature: changed)
                reply(line)
            }
            brain.submit("Fill in the form")
            _ = await waitUntil { self.events.kinds().filter { $0 == .finished }.count > ends }
            XCTAssertEqual(server.cancelled, [], line)
            XCTAssertEqual(server.inputs.count, before + 2, line)
            XCTAssertEqual(sink.actions.count, sent + (runs ? 2 : 1), line)
            brain.shutdown()
        }
    }

    func testWhatRanBeforeALostConnectionIsToldNextTimeAndNotSentAgain() async {
        let brain = start { call, line, server in
            guard call == 1 else { return line("done") }
            line("click 100 60")
            try await server.hold(call, ms: 60)
            throw URLError(.networkConnectionLost)
        }
        brain.submit("Open the report")
        _ = await waitUntil { self.events.kinds().contains(.failed) && !brain.isTaskOpen }
        try? await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(server.inputs.count, 1, "nothing is sent again by itself")
        brain.submit("Go on")
        _ = await waitUntil { self.events.saidDone() }
        XCTAssertEqual(sink.actions.count, 1)
        XCTAssertTrue(server.inputs[1].contains("click 100 60"))
        XCTAssertTrue(server.inputs[1].contains("click: sent"))
        XCTAssertTrue(server.inputs[1].contains("connection was lost"))
    }

    func testWhatRanBeforeACorrectionIsTold() async {
        let brain = start { call, line, server in
            guard call == 1 else { return line("done") }
            line("click 100 60")
            try await server.hold(call, ms: 2000)
        }
        brain.submit("Open the report")
        _ = await waitUntil { self.sink.actions.count == 1 }
        brain.submit("No, the other one")
        _ = await waitUntil { self.events.saidDone() }
        XCTAssertTrue(server.inputs[1].contains("click: sent"))
        XCTAssertTrue(server.inputs[1].contains("New words from the user: No, the other one"))
    }

    func testNothingIsSentWhileAStopIsOnItsWay() async {
        let brain = start { _, line, _ in line("click 100 60") }
        brain.submit("Click it")
        _ = await waitUntil { self.sink.actions.count == 1 }
        // The monitor voids input from its own thread; the brain hears of it a little later.
        let ticket = brain.gate.advance(stop: true)
        try? await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(server.inputs.count, 1)
        brain.stopTask(.takeoverClick, advance: false, ticket: ticket)
        _ = await waitUntil { !brain.isTaskOpen }
        XCTAssertEqual(events.events.last?.reason, .takeoverClick)
        XCTAssertEqual(server.inputs.count, 1)
    }

    func testNothingIsSentWhenTheUserStartsSpeakingDuringTheSettleTime() async {
        let brain = start { call, line, _ in line(call == 1 ? "click 100 60" : "done") }
        brain.submit("Click it")
        _ = await waitUntil { self.sink.actions.count == 1 }
        let ticket = brain.gate.advance(held: true)
        brain.holdForSpeech(ticket: ticket)
        try? await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(server.inputs.count, 1)
        brain.hear(text: "And close it", ticket: brain.gate.advance())
        _ = await waitUntil { self.events.saidDone() }
        XCTAssertEqual(server.inputs.count, 2)
    }

    func testALateStopLeavesNewerWordsAloneButALostMonitorNeverWaits() async {
        for reason in [Rejection.takeoverClick, .listeningLost] {
            let brain = start { call, line, server in try await server.hold(call, ms: 200); line("done") }
            let before = events.events.count
            let stop = brain.gate.advance(stop: true)
            brain.submit("Open the report")
            brain.stopTask(reason, advance: false, ticket: stop)
            _ = await waitUntil { self.events.events.dropFirst(before).contains { [.finishedWithoutAction, .stopped].contains($0.kind) } }
            XCTAssertEqual(events.events.last?.kind, reason == .takeoverClick ? .finishedWithoutAction : .stopped)
            brain.shutdown()
        }
    }
}
