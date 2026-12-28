import CoreGraphics
import CoreVideo
import Foundation
import OpenVoiceCursorCore
import XCTest
@testable import LiveBrain

/// Local opt-in session recording and build revision tagging. Everything stays in a temp folder; ~/Library/Logs is never touched.
@MainActor final class RecordingTests: XCTestCase {
    private var root = ""
    private var traces = ""
    private var recordings = ""

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("recording-\(UUID().uuidString)").path
        traces = root + "/traces"
        recordings = root + "/recordings"
        try FileManager.default.createDirectory(atPath: traces, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        // Restore permissions in case a failure test made a folder read-only.
        _ = chmod(recordings, 0o700)
        try? FileManager.default.removeItem(atPath: root)
    }

    private func readJSONLines(_ path: String) throws -> [[String: Any]] {
        let text = try String(contentsOfFile: path, encoding: .utf8)
        return try text.split(separator: "\n").map { line in
            let object = try JSONSerialization.jsonObject(with: Data(line.utf8))
            return try XCTUnwrap(object as? [String: Any])
        }
    }

    private func mode(of path: String) throws -> Int {
        try XCTUnwrap(FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int)
    }

    private func customFrame(id: Int, jpeg: Data) -> LiveFrame {
        let width = 200, height = 120
        let pixels = [UInt8](repeating: 120, count: width * height * 4)
        let geometry = LiveGeometry(display: CGRect(x: 0, y: 0, width: width, height: height),
                                    pixels: CGSize(width: width, height: height))
        return LiveFrame(id: id, jpeg: jpeg, geometry: geometry, capturedAt: Double(id),
                         pixels: pixels, width: width, height: height)
    }

    func testSwitchOffWritesNothingWhileTraceStillLogsBuild() async throws {
        let toggle = RecordingSwitch()
        XCTAssertFalse(toggle.isOn)
        let log = try LiveRunLog(folder: traces)
        let recorder = SessionRecorder(toggle: toggle, folder: recordings, trace: log.path, build: "a1b2c3d", model: "gpt-6.1-terra")
        let events = Collector(), sink = RecordingSink()
        let brain = LiveBrain(options: LiveOptions(), key: "sk-test-secret", frames: FakeFrames(makeFrame(id: 1)),
                              desktop: FakeDesktop(), sink: sink, log: log, onEvent: { events.add($0) },
                              reader: { _, log, first, line in
            log?.write("request_sent")
            first()
            line("answer The secret result")
            log?.write("response_done")
        }, recorder: recorder)
        brain.start()
        brain.hear(text: "Check the secret file", sent: Sent(at: nowMs(), waitMs: 5, focusReady: true))
        _ = await waitUntil { !brain.isTaskOpen && events.kinds().contains(.answered) }
        brain.shutdown()

        XCTAssertNil(recorder.path)
        XCTAssertFalse(FileManager.default.fileExists(atPath: recordings))

        let traceLines = try readJSONLines(log.path)
        let started = try XCTUnwrap(traceLines.first { $0["event"] as? String == "session_started" })
        XCTAssertEqual(started["build"] as? String, BuildInfo.revision)
        let rawTrace = try String(contentsOfFile: log.path, encoding: .utf8)
        XCTAssertFalse(rawTrace.contains("secret"))
    }

    func testSwitchChangesOnlyAffectSubsequentTasksAndOffStopsMidTask() async throws {
        let toggle = RecordingSwitch()
        let log = try LiveRunLog(folder: traces)
        let recorder = SessionRecorder(toggle: toggle, folder: recordings, trace: log.path, build: "a1b2c3d", model: "gpt-6.1-terra")
        let events = Collector(), sink = RecordingSink()
        let calls = Counter()
        let brain = LiveBrain(options: LiveOptions(), key: "sk-test", frames: FakeFrames(makeFrame(id: 1)),
                              desktop: FakeDesktop(), sink: sink, log: log, onEvent: { events.add($0) },
                              reader: { _, log, first, line in
            let call = calls.next()
            log?.write("request_sent")
            first()
            switch call {
            case 1:
                // Turn on during Task 1: Task 1 must stay unrecorded.
                toggle.isOn = true
                line("done Task 1")
            case 2:
                // Task 2 starts with switch on: recorded in full.
                line("done Task 2")
            case 3:
                // Task 3 starts with switch on, then turns off and back on mid-task: must stop writing immediately.
                toggle.isOn = false
                toggle.isOn = true
                line("click 20 20")
                line("done Task 3")
            default:
                // Task 4 starts with switch on: recorded again.
                line("done Task 4")
            }
            log?.write("response_done")
        }, recorder: recorder)
        brain.start()

        for (index, prompt) in ["First off", "Second on", "Third stopped mid-task", "Fourth on"].enumerated() {
            brain.hear(text: prompt, sent: Sent(at: nowMs(), waitMs: 1, focusReady: true))
            _ = await waitUntil { !brain.isTaskOpen && events.events.filter { [.finished, .finishedWithoutAction].contains($0.kind) }.count == index + 1 }
        }
        brain.shutdown()

        let dir = try XCTUnwrap(recorder.path)
        let recorded = try readJSONLines(dir + "/events.jsonl")
        let tasks = Set(recorded.compactMap { $0["task"] as? Int })
        XCTAssertEqual(tasks, [2, 3, 4], "Task 1 started while off so nothing was written for it")

        let task2 = recorded.filter { $0["task"] as? Int == 2 }.compactMap { $0["event"] as? String }
        XCTAssertEqual(task2, ["task_started", "request_sent", "command", "model_reply", "task_ended"])

        let task3 = recorded.filter { $0["task"] as? Int == 3 }.compactMap { $0["event"] as? String }
        XCTAssertTrue(task3.contains("task_started"))
        XCTAssertFalse(task3.contains("command"), "turning off mid-task stops recording even if turned back on during the same task")
        XCTAssertFalse(task3.contains("model_reply"))
        XCTAssertFalse(task3.contains("task_ended"))

        let task4 = recorded.filter { $0["task"] as? Int == 4 }.compactMap { $0["event"] as? String }
        XCTAssertEqual(task4, ["task_started", "request_sent", "command", "model_reply", "task_ended"])
    }

    func testRecordingCapturesEventsImagesPermissionsAndKeepsTraceClean() async throws {
        let toggle = RecordingSwitch()
        toggle.isOn = true
        let log = try LiveRunLog(folder: traces)
        let recorder = SessionRecorder(toggle: toggle, folder: recordings, trace: log.path, build: "deadbeef-dirty", model: "gpt-6.1-terra")
        let jpegBytes = Data([0xFF, 0xD8, 0xCA, 0xFE, 0xBA, 0xBE, 0xFF, 0xD9])
        let frames = FakeFrames(customFrame(id: 1, jpeg: jpegBytes))
        let desktop = FakeDesktop()
        desktop.targets = [desktop.focused]
        let sink = RecordingSink(), events = Collector()
        let calls = Counter()
        let (holdStream, holdFinish) = AsyncStream<Void>.makeStream()

        let brain = LiveBrain(options: LiveOptions(), key: "sk-live-super-secret-key", frames: frames,
                              desktop: desktop, sink: sink, log: log, onEvent: { events.add($0) },
                              reader: { _, log, first, line in
            let call = calls.next()
            log?.write("request_sent")
            first()
            switch call {
            case 1:
                line("Thinking out loud secret-prose-line")
                line("click 20 20")
                line("type secret-typed-text")
                line("key cmd+s")
                line("note secret-note-text")
                line("notes_rewrite secret-rewritten-text")
                for await _ in holdStream { break }
            case 2:
                line("key cmd+shift+q")
            case 3:
                line("click 20 20")
                line("done secret-done-remark")
            case 4:
                line("done secret-done-remark")
            case 5:
                line("ask_user secret-question-text?")
            default:
                line("answer 20 30 secret-answer-line1\\nsecret-answer-line2")
            }
            log?.write("response_done")
        }, recorder: recorder)
        brain.start()

        // Task 1: typed instruction, then mid-task voice correction while request 1 is open.
        brain.hear(text: "secret-typed-instruction", sent: Sent(at: nowMs(), waitMs: 5, focusReady: true))
        _ = await waitUntil { sink.actions.contains { if case .key = $0 { return true } else { return false } } }
        // Give the note line right after key cmd+s a moment to run before mid-task correction cancels turn 1.
        try await Task.sleep(nanoseconds: 20_000_000)
        brain.hear(text: "secret-voice-correction", ticket: brain.gate.advance())
        holdFinish.finish()
        _ = await waitUntil { !brain.isTaskOpen && events.saidDone() }

        // Task 2: voice instruction -> ask_user.
        brain.hear(text: "secret-voice-instruction", ticket: brain.gate.advance())
        _ = await waitUntil { !brain.isTaskOpen && events.kinds().contains(.asked) }

        // Task 3: typed answer to ask_user -> answer.
        brain.hear(text: "secret-user-answer", sent: Sent(at: nowMs(), waitMs: 3, focusReady: true))
        _ = await waitUntil { !brain.isTaskOpen && events.kinds().contains(.answered) }
        brain.shutdown()

        let dir = try XCTUnwrap(recorder.path)
        let traceName = (log.path as NSString).lastPathComponent
        XCTAssertEqual((dir as NSString).lastPathComponent, String(traceName.dropLast(6)))

        // Permissions: directories 0700, files 0600.
        XCTAssertEqual(try mode(of: recordings), 0o700)
        XCTAssertEqual(try mode(of: dir), 0o700)
        XCTAssertEqual(try mode(of: dir + "/meta.json"), 0o600)
        XCTAssertEqual(try mode(of: dir + "/events.jsonl"), 0o600)

        // Metadata links back to the trace basename and build revision, without secrets or user paths.
        let metaData = try Data(contentsOf: URL(fileURLWithPath: dir + "/meta.json"))
        let meta = try XCTUnwrap(JSONSerialization.jsonObject(with: metaData) as? [String: Any])
        XCTAssertEqual(meta["format"] as? Int, 1)
        XCTAssertEqual(meta["build"] as? String, "deadbeef-dirty")
        XCTAssertEqual(meta["trace"] as? String, traceName)
        XCTAssertEqual(meta["model"] as? String, "gpt-6.1-terra")
        XCTAssertNotNil(meta["recording_started"] as? String)
        let metaText = String(decoding: metaData, as: UTF8.self)
        XCTAssertFalse(metaText.contains(root))
        XCTAssertFalse(metaText.contains("sk-live-super-secret-key"))

        let recorded = try readJSONLines(dir + "/events.jsonl")

        // Task 1 start & mid-task voice addition.
        let t1Start = try XCTUnwrap(recorded.first { $0["event"] as? String == "task_started" && $0["task"] as? Int == 1 })
        XCTAssertEqual(t1Start["text"] as? String, "secret-typed-instruction")
        XCTAssertEqual(t1Start["source"] as? String, "typed")

        let t1Added = try XCTUnwrap(recorded.first { $0["event"] as? String == "words_added" && $0["task"] as? Int == 1 })
        XCTAssertEqual(t1Added["text"] as? String, "secret-voice-correction")
        XCTAssertEqual(t1Added["source"] as? String, "voice")

        // Requests save exact JPEG bytes with 0600 permissions and match trace request numbers.
        let reqs = recorded.filter { $0["event"] as? String == "request_sent" }
        XCTAssertEqual(reqs.compactMap { $0["request"] as? Int }, [1, 2, 3, 4, 5, 6])
        for req in reqs {
            let imageName = try XCTUnwrap(req["image"] as? String)
            let imagePath = dir + "/" + imageName
            XCTAssertEqual(try mode(of: imagePath), 0o600)
            XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: imagePath)), jpegBytes)
            XCTAssertNotNil(req["t_ms"] as? Double)
            XCTAssertNotNil(req["wall"] as? String)
        }

        // Parser-rejected line and raw reply text.
        let rejected = try XCTUnwrap(recorded.first { $0["event"] as? String == "line_rejected" })
        XCTAssertEqual(rejected["text"] as? String, "Thinking out loud secret-prose-line")
        XCTAssertEqual(rejected["reason"] as? String, CommandError.notACommand)

        let reply1 = try XCTUnwrap(recorded.first { $0["event"] as? String == "model_reply" && $0["request"] as? Int == 1 })
        let reply1Lines = try XCTUnwrap(reply1["lines"] as? [String])
        XCTAssertTrue(reply1Lines.contains("Thinking out loud secret-prose-line"))
        XCTAssertTrue(reply1Lines.contains("note secret-note-text"))
        XCTAssertEqual(reply1["processed_lines"] as? Int, 6)
        XCTAssertEqual(reply1["stream_complete"] as? Bool, false)
        XCTAssertEqual(reply1["cancelled"] as? Bool, true)

        // Commands: arguments and outcomes (sent, refused with reason, note, ask_user, answer).
        let commands = recorded.filter { $0["event"] as? String == "command" }
        let clickCmd = try XCTUnwrap(commands.first { $0["name"] as? String == "click" })
        XCTAssertEqual((clickCmd["args"] as? [String: Any])?["x"] as? Double, 20)
        XCTAssertEqual((clickCmd["args"] as? [String: Any])?["y"] as? Double, 20)
        XCTAssertEqual(clickCmd["result"] as? String, "sent")

        let typeCmd = try XCTUnwrap(commands.first { $0["name"] as? String == "type" })
        XCTAssertEqual((typeCmd["args"] as? [String: Any])?["text"] as? String, "secret-typed-text")
        XCTAssertEqual(typeCmd["result"] as? String, "sent")

        let refusedKey = try XCTUnwrap(commands.first { $0["name"] as? String == "key" && $0["result"] as? String == "refused" })
        XCTAssertEqual((refusedKey["args"] as? [String: Any])?["keys"] as? String, "cmd+shift+q")
        XCTAssertEqual(refusedKey["reason"] as? String, "blocked_key")
        XCTAssertNotNil(refusedKey["message"] as? String)

        let noteCmd = try XCTUnwrap(commands.first { $0["name"] as? String == "note" })
        XCTAssertEqual((noteCmd["args"] as? [String: Any])?["text"] as? String, "secret-note-text")
        XCTAssertEqual(noteCmd["result"] as? String, "kept")
        let rewriteCmd = try XCTUnwrap(commands.first { $0["name"] as? String == "notes_rewrite" })
        XCTAssertEqual((rewriteCmd["args"] as? [String: Any])?["text"] as? String, "secret-rewritten-text")
        XCTAssertEqual(rewriteCmd["result"] as? String, "kept")

        let askCmd = try XCTUnwrap(commands.first { $0["name"] as? String == "ask_user" })
        XCTAssertEqual((askCmd["args"] as? [String: Any])?["question"] as? String, "secret-question-text?")
        XCTAssertEqual(askCmd["result"] as? String, "asked")

        let answerCmd = try XCTUnwrap(commands.first { $0["name"] as? String == "answer" })
        XCTAssertEqual((answerCmd["args"] as? [String: Any])?["text"] as? String, "secret-answer-line1\nsecret-answer-line2")
        XCTAssertEqual((answerCmd["args"] as? [String: Any])?["x"] as? Double, 20)
        XCTAssertEqual((answerCmd["args"] as? [String: Any])?["y"] as? Double, 30)
        XCTAssertEqual(answerCmd["result"] as? String, "answered")

        // Task 2 voice start, Task 3 user answer linking back to ask_user question, and task_ended outcomes.
        let t2Start = try XCTUnwrap(recorded.first { $0["event"] as? String == "task_started" && $0["task"] as? Int == 2 })
        XCTAssertEqual(t2Start["source"] as? String, "voice")
        XCTAssertEqual(t2Start["text"] as? String, "secret-voice-instruction")

        let t3Start = try XCTUnwrap(recorded.first { $0["event"] as? String == "task_started" && $0["task"] as? Int == 3 })
        XCTAssertEqual(t3Start["source"] as? String, "typed")
        XCTAssertEqual(t3Start["text"] as? String, "secret-user-answer")
        XCTAssertEqual(t3Start["answering_question"] as? String, "secret-question-text?")

        let ended = recorded.filter { $0["event"] as? String == "task_ended" }
        XCTAssertEqual(ended.compactMap { $0["outcome"] as? String }, ["finished", "asked", "finished"])
        XCTAssertEqual(ended.last?["message"] as? String, "secret-answer-line1\nsecret-answer-line2")

        // Trace file must share task/request numbering and contain ZERO task content or API keys.
        let traceLines = try readJSONLines(log.path)
        let traceRequests = traceLines.filter { $0["event"] as? String == "request_sent" }.compactMap { $0["request"] as? Int }
        XCTAssertEqual(traceRequests, [1, 2, 3, 4, 5, 6])
        let rawTrace = try String(contentsOfFile: log.path, encoding: .utf8)
        for forbidden in [
            "secret-typed-instruction", "secret-voice-correction", "secret-prose-line", "secret-typed-text",
            "secret-note-text", "secret-rewritten-text", "secret-done-remark", "secret-voice-instruction", "secret-question-text",
            "secret-user-answer", "secret-answer-line1", "sk-live-super-secret-key",
        ] {
            XCTAssertFalse(rawTrace.contains(forbidden), "trace leaked \(forbidden)")
        }
        let rawEvents = try String(contentsOfFile: dir + "/events.jsonl", encoding: .utf8)
        XCTAssertFalse(rawEvents.contains("sk-live-super-secret-key"))
    }

    func testDetailImageSavedWithExactUploadedBytes() async throws {
        var buffer: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(nil, 400, 240, kCVPixelFormatType_32BGRA, nil, &buffer), kCVReturnSuccess)
        let unwrapped = try XCTUnwrap(buffer)
        let geometry = LiveGeometry(display: CGRect(x: 0, y: 0, width: 200, height: 120),
                                    pixels: CGSize(width: 200, height: 120))
        let scaled = try XCTUnwrap(FrameScaler().frame(id: 1, from: unwrapped, geometry: geometry, capturedAt: 1))
        let toggle = RecordingSwitch()
        toggle.isOn = true
        let log = try LiveRunLog(folder: traces)
        let recorder = SessionRecorder(toggle: toggle, folder: recordings, trace: log.path)
        let events = Collector(), calls = Counter()
        let uploadedDetail = DataBox()

        let brain = LiveBrain(options: LiveOptions(), key: "k", frames: FakeFrames(scaled), desktop: FakeDesktop(),
                              sink: RecordingSink(), log: log, onEvent: { events.add($0) },
                              reader: { request, log, first, line in
            let call = calls.next()
            log?.write("request_sent")
            if call == 2, let body = request.httpBody,
               let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
               let input = json["input"] as? [[String: Any]] {
                for message in input {
                    if let content = message["content"] as? [[String: Any]] {
                        let urls = content.compactMap { $0["image_url"] as? String }
                        if urls.count >= 2, let comma = urls[1].firstIndex(of: ",") {
                            uploadedDetail.set(Data(base64Encoded: String(urls[1][urls[1].index(after: comma)...])))
                        }
                    }
                }
            }
            first()
            line(call == 1 ? "inspect 20 20 60 40" : "done")
            log?.write("response_done")
        }, recorder: recorder)
        brain.start()
        brain.submit("Read the small label")
        _ = await waitUntil { !brain.isTaskOpen && events.saidDone() }
        brain.shutdown()

        let dir = try XCTUnwrap(recorder.path)
        let recorded = try readJSONLines(dir + "/events.jsonl")
        let secondReq = try XCTUnwrap(recorded.first { $0["event"] as? String == "request_sent" && $0["request"] as? Int == 2 })
        let detailName = try XCTUnwrap(secondReq["detail_image"] as? String)
        let detailPath = dir + "/" + detailName
        XCTAssertEqual(try mode(of: detailPath), 0o600)
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: detailPath)), try XCTUnwrap(uploadedDetail.get()))
        XCTAssertNotNil(secondReq["detail_region"] as? [String: Any])
    }

    func testWriteFailureDoesNotAffectTask() async throws {
        // Place a regular file where the recordings folder should be so mkdir/createDirectory fails.
        try Data("blocker".utf8).write(to: URL(fileURLWithPath: recordings))
        let toggle = RecordingSwitch()
        toggle.isOn = true
        let log = try LiveRunLog(folder: traces)
        let recorder = SessionRecorder(toggle: toggle, folder: recordings, trace: log.path)
        let events = Collector(), sink = RecordingSink(), calls = Counter()
        let brain = LiveBrain(options: LiveOptions(), key: "k", frames: FakeFrames(makeFrame(id: 1)),
                              desktop: FakeDesktop(), sink: sink, log: log, onEvent: { events.add($0) },
                              reader: { _, log, first, line in
            let call = calls.next()
            log?.write("request_sent")
            first()
            line(call == 1 ? "click 20 20" : "done")
            log?.write("response_done")
        }, recorder: recorder)
        brain.start()
        brain.submit("Click the button")
        _ = await waitUntil { !brain.isTaskOpen && events.saidDone() }
        brain.shutdown()

        XCTAssertEqual(sink.actions.count, 1)
        XCTAssertNil(recorder.path)
        let tasks = TraceHistory.load(folder: traces)
        XCTAssertEqual(tasks.map(\.outcome), [.finished])
    }

    func testBuildInfoValidationAndTraceSanitization() throws {
        XCTAssertEqual(BuildInfo.read("a1b2c3d"), "a1b2c3d")
        XCTAssertEqual(BuildInfo.read("a1b2c3d-dirty"), "a1b2c3d-dirty")
        XCTAssertEqual(BuildInfo.read("unknown"), "unknown")
        XCTAssertEqual(BuildInfo.read(nil), "unknown")
        XCTAssertEqual(BuildInfo.read("abc"), "unknown")
        XCTAssertEqual(BuildInfo.read("ABCDEF0"), "unknown")
        XCTAssertEqual(BuildInfo.read("a1b2c3d-extra"), "unknown")
        XCTAssertEqual(BuildInfo.read("/Users/me/secret"), "unknown")

        let log = try LiveRunLog(folder: traces)
        log.write("session_started", ["build": "1a2b3c4-dirty"])
        log.write("session_started", ["build": "sk-secret /Users/me"])
        let lines = try readJSONLines(log.path)
        XCTAssertEqual(lines.map { $0["build"] as? String }, ["1a2b3c4-dirty", "other"])
        XCTAssertEqual(TraceHistory.load(folder: traces), [], "session_started alone is not a task")
    }

    func testModelReplyKeepsAllReceivedLinesWhenCommandIsRefused() async throws {
        let toggle = RecordingSwitch()
        toggle.isOn = true
        let log = try LiveRunLog(folder: traces)
        let recorder = SessionRecorder(toggle: toggle, folder: recordings, trace: log.path)
        let events = Collector(), calls = Counter()
        let fullReply = ["key cmd+shift+q", "click 20 20", "note after", "done"]
        let brain = LiveBrain(options: LiveOptions(), key: "k", frames: FakeFrames(makeFrame(id: 1)),
                              desktop: FakeDesktop(), sink: RecordingSink(), log: log, onEvent: { events.add($0) },
                              reader: { _, log, first, line in
            let call = calls.next()
            log?.write("request_sent")
            first()
            for text in call == 1 ? fullReply : ["done"] { line(text) }
            log?.write("response_done")
        }, recorder: recorder)
        brain.start()
        brain.submit("Do the steps")
        _ = await waitUntil { !brain.isTaskOpen && events.kinds().contains(.failed) }
        brain.shutdown()

        let dir = try XCTUnwrap(recorder.path)
        let recorded = try readJSONLines(dir + "/events.jsonl")
        let reply = try XCTUnwrap(recorded.first { $0["event"] as? String == "model_reply" && $0["request"] as? Int == 1 })
        XCTAssertEqual(reply["lines"] as? [String], fullReply)
        XCTAssertEqual(reply["text"] as? String, fullReply.joined(separator: "\n"))
        XCTAssertEqual(reply["processed_lines"] as? Int, 1)
        XCTAssertEqual(reply["stream_complete"] as? Bool, true)
        XCTAssertNil(reply["cancelled"])
    }

    func testModelReplyKeepsAllReceivedLinesAndMarksCancelledOnTakeoverAfterStreamFinished() async throws {
        let toggle = RecordingSwitch()
        toggle.isOn = true
        let log = try LiveRunLog(folder: traces)
        let recorder = SessionRecorder(toggle: toggle, folder: recordings, trace: log.path)
        let events = Collector()
        let fullReply = ["wait 800", "click 20 20", "done"]
        let streamFinished = Flag()
        let brain = LiveBrain(options: LiveOptions(), key: "k", frames: FakeFrames(makeFrame(id: 1)),
                              desktop: FakeDesktop(), sink: RecordingSink(), log: log, onEvent: { events.add($0) },
                              reader: { _, log, first, line in
            log?.write("request_sent")
            first()
            for text in fullReply { line(text) }
            log?.write("response_done")
            streamFinished.set()
        }, recorder: recorder)
        brain.start()
        brain.submit("Wait then click")
        _ = await waitUntil { streamFinished.isSet && events.kinds().contains(.command) }
        brain.stopTask(.takeoverClick)
        _ = await waitUntil { !brain.isTaskOpen }
        brain.shutdown()

        let dir = try XCTUnwrap(recorder.path)
        let recorded = try readJSONLines(dir + "/events.jsonl")
        let reply = try XCTUnwrap(recorded.first { $0["event"] as? String == "model_reply" && $0["request"] as? Int == 1 })
        XCTAssertEqual(reply["lines"] as? [String], fullReply)
        XCTAssertEqual(reply["text"] as? String, fullReply.joined(separator: "\n"))
        XCTAssertEqual(reply["processed_lines"] as? Int, 1)
        XCTAssertEqual(reply["stream_complete"] as? Bool, true)
        XCTAssertEqual(reply["cancelled"] as? Bool, true)
    }

    func testMidTaskWordsStoppedBeforeNextRequestAreRecordedWithoutDuplicates() async throws {
        let toggle = RecordingSwitch()
        toggle.isOn = true
        let log = try LiveRunLog(folder: traces)
        let recorder = SessionRecorder(toggle: toggle, folder: recordings, trace: log.path)
        let events = Collector(), calls = Counter()
        let brain = LiveBrain(options: LiveOptions(), key: "k", frames: FakeFrames(makeFrame(id: 1)),
                              desktop: FakeDesktop(), sink: RecordingSink(), log: log, onEvent: { events.add($0) },
                              reader: { _, log, first, line in
            let call = calls.next()
            log?.write("request_sent")
            first()
            line(call == 1 ? "wait 800" : "done")
            log?.write("response_done")
        }, recorder: recorder)
        brain.start()

        // Task 1 starts, wait runs, mid-task words arrive and takeover happens before a second request can consume them.
        brain.hear(text: "Initial task", sent: Sent(at: nowMs(), waitMs: 1, focusReady: true))
        _ = await waitUntil { events.kinds().contains(.command) }
        brain.hear(text: "Also check totals", sent: Sent(at: nowMs(), waitMs: 1, focusReady: true))
        brain.stopTask(.takeoverClick)
        _ = await waitUntil { !brain.isTaskOpen }

        // Continue runs Task 2 with the kept ledger.
        brain.continueTask()
        _ = await waitUntil { !brain.isTaskOpen && events.saidDone() }

        // Task 3 is stopped immediately before takeWords(first: true) runs: initial instruction must not duplicate in words_added.
        brain.hear(text: "Stopped before turn", sent: Sent(at: nowMs(), waitMs: 1, focusReady: true))
        brain.stopTask(.takeoverClick)
        _ = await waitUntil { !brain.isTaskOpen }
        brain.shutdown()

        let dir = try XCTUnwrap(recorder.path)
        let recorded = try readJSONLines(dir + "/events.jsonl")
        let t1Added = recorded.filter { $0["event"] as? String == "words_added" && $0["task"] as? Int == 1 }
        XCTAssertEqual(t1Added.count, 1)
        XCTAssertEqual(t1Added.first?["text"] as? String, "Also check totals")
        XCTAssertEqual(t1Added.first?["source"] as? String, "typed")

        let t3Added = recorded.filter { $0["event"] as? String == "words_added" && $0["task"] as? Int == 3 }
        XCTAssertEqual(t3Added.count, 0, "initial task_started words must not duplicate as words_added on early stop")
    }
}

private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    func set() { lock.withLock { value = true } }
    var isSet: Bool { lock.withLock { value } }
}

private final class DataBox: @unchecked Sendable {
    private let lock = NSLock()
    private var data: Data?
    func set(_ value: Data?) { lock.withLock { data = value } }
    func get() -> Data? { lock.withLock { data } }
}
