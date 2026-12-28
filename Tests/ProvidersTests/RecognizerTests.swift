import XCTest
@testable import Providers

/// The recognizers of the voice services, against a scripted connection.
final class RecognizerTests: XCTestCase {
    private let sound = Data(count: 4_800)

    private func heard(_ recognizer: any Recognizer, until isDone: @escaping ([RecognizerEvent]) -> Bool) async throws -> [RecognizerEvent] {
        try await withThrowingTaskGroup(of: [RecognizerEvent].self) { group in
            group.addTask {
                var all: [RecognizerEvent] = []
                while !isDone(all) { all += try await recognizer.news() }
                return all
            }
            group.addTask {
                try await Task.sleep(for: .seconds(8))
                throw ProviderError.timeout
            }
            defer { group.cancelAll() }
            return try await group.next()!
        }
    }

    func testGeminiMarksTheUtteranceAndReplacesWhatItGuessed() async throws {
        let desk = WireDesk { sent in sent.contains("\"setup\"") ? [#"{"setupComplete":{}}"#] : [] }
        let ear = RemoteRecognizer(GeminiDialect(key: "k", model: "gemini-transcribe-live-1", hints: .init()), connect: desk.connect)
        try await ear.hear(sound)
        let wire = desk.wires[0]
        wire.say(#"{"serverContent":{"interimInputTranscription":{"text":"Open the rep"}}}"#)
        wire.say(#"{"serverContent":{"interimInputTranscription":{"text":"Open the report"}}}"#)
        try await ear.endUtterance()
        wire.say(#"{"serverContent":{"inputTranscription":{"text":"Open the report."}}}"#)
        wire.say(#"{"serverContent":{"turnComplete":true}}"#)
        let all = try await heard(ear) { $0.contains { if case .final = $0 { return true }; return false } }
        XCTAssertEqual(all, [.soFar("", of: "1"), .soFar("Open the rep", of: "1"), .soFar("Open the report", of: "1"), .soFar("Open the report.", of: "1"),
                             .final("Open the report.", of: "1")])
        XCTAssertTrue(wire.sent.contains { $0.contains("activityStart") })
        XCTAssertTrue(wire.sent.contains { $0.contains("rate=16000") })
        XCTAssertTrue(wire.sent.last?.contains("activityEnd") == true)
        ear.close()
    }

    func testAWordWithoutAnEndMarkIsStillFinal() async throws {
        let desk = WireDesk { sent in sent.contains("\"setup\"") ? [#"{"setupComplete":{}}"#] : [] }
        let ear = RemoteRecognizer(GeminiDialect(key: "k", model: "m", hints: .init()), connect: desk.connect)
        try await ear.hear(sound)
        try await ear.endUtterance()
        desk.wires[0].say(#"{"serverContent":{"inputTranscription":{"text":"打开"}}}"#)
        desk.wires[0].say(#"{"serverContent":{"inputTranscription":{"text":"报告"}}}"#)
        let all = try await heard(ear) { $0.contains(.final("打开报告", of: "1")) }
        XCTAssertEqual(all.last, .final("打开报告", of: "1"))
        ear.close()
    }

    func testDeepgramWordsGoToTheUtteranceTheyWereSaidIn() async throws {
        let desk = WireDesk { _ in [] }
        let ear = RemoteRecognizer(DeepgramDialect(key: "k", model: "nova-3", hints: .init()), connect: desk.connect)
        func result(_ text: String, _ start: Double, final: Bool, finalize: Bool = false) -> String {
            #"{"type":"Results","start":\#(start),"duration":0.1,"is_final":\#(final),"from_finalize":\#(finalize),"channel":{"alternatives":[{"transcript":"\#(text)"}]}}"#
        }
        // Each is a tenth of a second.
        try await ear.hear(sound)
        try await ear.endUtterance()
        try await ear.hear(sound)
        let wire = desk.wires[0]
        wire.say(result("print it", 0.1, final: false))
        wire.say(result("Open the report", 0, final: true, finalize: true))
        try await ear.endUtterance()
        wire.say(result("Print it", 0.1, final: true, finalize: true))
        let all = try await heard(ear) { $0.contains(.final("Print it", of: "2")) }
        XCTAssertEqual(all.filter { if case .final = $0 { return true }; return false }, [.final("Open the report", of: "1"), .final("Print it", of: "2")])
        XCTAssertEqual(wire.sent.filter { $0.contains("Finalize") }.count, 2)
        ear.close()
    }

    func testElevenLabsCommitsAndAnswersWithTheWhole() async throws {
        let desk = WireDesk(greeting: [#"{"message_type":"session_started"}"#]) { _ in [] }
        let ear = RemoteRecognizer(ElevenLabsDialect(key: "k", model: "scribe_v3_live", hints: .init()), connect: desk.connect)
        try await ear.hear(sound)
        try await ear.endUtterance()
        desk.wires[0].say(#"{"message_type":"partial_transcript","text":"open"}"#)
        desk.wires[0].say(#"{"message_type":"committed_transcript","text":"Open Notes"}"#)
        let all = try await heard(ear) { $0.contains(.final("Open Notes", of: "1")) }
        XCTAssertEqual(all.last, .final("Open Notes", of: "1"))
        XCTAssertTrue(desk.wires[0].sent.last?.contains("\"commit\":true") == true)
        ear.close()
    }

    func testAConnectionLostInSilenceIsReplacedWithTheNextWords() async throws {
        let desk = WireDesk(greeting: [#"{"message_type":"session_started"}"#]) { _ in [] }
        let ear = RemoteRecognizer(ElevenLabsDialect(key: "k", model: "m", hints: .init()), connect: desk.connect)
        try await ear.open()
        desk.wires[0].drop()
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(desk.wires.count, 1, "silence opens nothing")
        try await ear.hear(sound)
        XCTAssertEqual(desk.wires.count, 2)
        // Now words are on their way, so a loss counts.
        desk.wires[1].drop()
        do {
            _ = try await heard(ear) { _ in false }
            XCTFail("the loss went unnoticed")
        } catch { XCTAssertNotEqual(error as? ProviderError, .timeout) }
    }

    func testARefusedKeyIsReportedAtOnce() async throws {
        let desk = WireDesk(greeting: [#"{"message_type":"auth_error","error":"no"}"#]) { _ in [] }
        let ear = RemoteRecognizer(ElevenLabsDialect(key: "k", model: "m", hints: .init()), connect: desk.connect)
        do {
            try await ear.open()
            XCTFail("the key was taken")
        } catch { XCTAssertEqual(error as? ProviderError, .unauthorized) }
        ear.close()
    }

    func testRequestsCarryTheKeyWhereTheServiceWantsIt() throws {
        let hints = RecognizerHints(languages: ["zh", "en"], names: ["C++ Lab"])
        let deepgram = try DeepgramDialect(key: " k ", model: "nova-3", hints: hints).request()
        XCTAssertEqual(deepgram.value(forHTTPHeaderField: "Authorization"), "Token k")
        XCTAssertTrue(deepgram.url!.absoluteString.contains("language=multi"))
        XCTAssertTrue(deepgram.url!.absoluteString.contains("keyterm=C%2B%2B%20Lab"))
        let eleven = try ElevenLabsDialect(key: "k", model: "scribe_v3_live", hints: hints).request()
        XCTAssertEqual(eleven.value(forHTTPHeaderField: "xi-api-key"), "k")
        XCTAssertTrue(eleven.url!.absoluteString.contains("commit_strategy=manual"))
        XCTAssertThrowsError(try GeminiDialect(key: " ", model: "m", hints: hints).request())
    }

    func testStretchesAreJoinedTheWayTheyAreWritten() {
        XCTAssertEqual(joined("Open the", "report"), "Open the report")
        XCTAssertEqual(joined("打开", "报告"), "打开报告")
        XCTAssertEqual(joined("打开", "Safari"), "打开 Safari")
        XCTAssertEqual(joined("", " a "), "a")
    }

    func testOpenAIEvents() {
        XCTAssertEqual(OpenAIRecognizer.read(#"{"type":"conversation.item.input_audio_transcription.delta","item_id":"a","delta":"Open"}"#), [.more("Open", of: "a")])
        XCTAssertEqual(OpenAIRecognizer.read(#"{"type":"conversation.item.input_audio_transcription.failed","item_id":"a"}"#), [.cutOff(of: "a")])
        XCTAssertEqual(OpenAIRecognizer.read(#"{"type":"session.updated"}"#), [])
    }
}

/// Hands out scripted connections.
private final class WireDesk: @unchecked Sendable {
    private let lock = NSLock()
    private var all: [FakeWire] = []
    private let greeting: [String]
    private let answer: @Sendable (String) -> [String]
    var wires: [FakeWire] { lock.withLock { all } }

    init(greeting: [String] = [], answer: @escaping @Sendable (String) -> [String]) { (self.greeting, self.answer) = (greeting, answer) }

    var connect: @Sendable (URLRequest) -> any VoiceWire {
        { [self] _ in
            let wire = FakeWire(answer)
            greeting.forEach(wire.say)
            lock.withLock { all.append(wire) }
            return wire
        }
    }
}

private final class FakeWire: VoiceWire, @unchecked Sendable {
    private let lock = NSLock()
    private var frames: [String] = []
    private let incoming = AsyncThrowingStream<String, Error>.makeStream()
    private let answer: @Sendable (String) -> [String]
    var sent: [String] { lock.withLock { frames } }

    init(_ answer: @escaping @Sendable (String) -> [String]) { self.answer = answer }

    func send(_ frame: VoiceFrame) async throws {
        guard case .text(let text) = frame else { return }
        lock.withLock { frames.append(text) }
        answer(text).forEach(say)
    }
    func receive() async throws -> String {
        for try await text in incoming.stream { return text }
        throw ProviderError.streamEnded
    }
    func reach() async throws {}
    func say(_ text: String) { incoming.continuation.yield(text) }
    func drop() { incoming.continuation.finish(throwing: ProviderError.streamEnded) }
    func close() { incoming.continuation.finish() }
}

final class TranscriptionAddressTests: XCTestCase {
    func testOnlySecureRemoteAddressesAreTaken() {
        XCTAssertEqual(OpenAITranscriptionSocket.endpoint.absoluteString, "wss://api.openai.com/v1/realtime?intent=transcription")
        for address in ["ws://192.168.1.20/v1", "ws://127.example.com/v1", "ws://localhost.example.com/v1",
                        "https://api.openai.com/v1", "wss://user:pass@api.openai.com/v1"] {
            XCTAssertThrowsError(try OpenAITranscriptionSocket.validate(URL(string: address)!), address)
        }
        for address in ["wss://api.openai.com/v1", "ws://localhost:8000/v1", "ws://[::1]:8000/v1"] {
            XCTAssertNoThrow(try OpenAITranscriptionSocket.validate(URL(string: address)!), address)
        }
    }
}
