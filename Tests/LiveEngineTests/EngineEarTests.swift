import Foundation
import Testing
import Providers
@testable import LiveEngine

/// Scripted microphone and recognizer: no sound device and no network.
struct EngineEarTests {
    @Test func wordsReachTheModelWhileTheUserIsStillSpeaking() async throws {
        let desk = try EarDesk()
        desk.ear.consume(EarDesk.voice)
        #expect(desk.log == ["speech"])
        desk.delta("a", "Open the ")
        desk.delta("a", "report")
        #expect(desk.log == ["speech", "preview Open the", "preview Open the report"])
    }

    @Test func aRecognizerMayChangeItsMind() async throws {
        let desk = try EarDesk()
        desk.ear.consume(EarDesk.voice)
        desk.ear.receive(.soFar("", of: "a"))
        desk.ear.receive(.soFar("Open the rep", of: "a"))
        desk.ear.receive(.soFar("Open the report", of: "a"))
        #expect(desk.log == ["speech", "preview Open the rep", "preview Open the report"], "a name without words is no preview")
    }

    @Test func silenceCommitsAndTheTranscriptEndsTheUtterance() async throws {
        let desk = try EarDesk()
        desk.ear.consume(EarDesk.voice)
        desk.ear.consume(EarDesk.silence)
        #expect(desk.log == ["speech", "ending"])
        desk.final("a", "Open the report")
        #expect(desk.log.last == "command Open the report")
        await desk.until { desk.socket.sent.contains { $0.contains("input_audio_buffer.commit") } }
    }

    @Test func speechAfterAPauseContinuesTheSameUtterance() async throws {
        let desk = try EarDesk()
        desk.ear.consume(EarDesk.voice)
        desk.ear.consume(EarDesk.silence)
        desk.ear.consume(EarDesk.voice)
        desk.final("a", "Open the report")
        #expect(!desk.log.contains { $0.hasPrefix("command") }, "the user is speaking again")
        desk.ear.consume(EarDesk.silence)
        desk.final("b", "and print it")
        #expect(desk.log.last == "command Open the report\nand print it")
    }

    @Test func soundWithoutWordsIsNoInstruction() async throws {
        let desk = try EarDesk()
        desk.ear.consume(EarDesk.voice)
        desk.ear.consume(EarDesk.silence)
        desk.final("a", "  ")
        #expect(desk.log.last == "incomplete")
    }

    @Test func lettingGoOfTheKeyDeliversWhatWasSaid() async throws {
        let desk = try EarDesk()
        desk.ear.consume(EarDesk.voice)
        let done = Task { await desk.ear.finish() }
        await desk.until { desk.source.stopped }
        desk.final("a", "Open the report")
        await done.value
        #expect(desk.log.last == "command Open the report")
        #expect(desk.socket.closed)
    }

    @Test func aHoldWithNothingSaidClosesAtOnce() async throws {
        let desk = try EarDesk()
        await desk.ear.finish()
        #expect(desk.log.isEmpty)
        #expect(desk.socket.closed)
    }

    @Test func wordsBeforeATakeoverAreDropped() async throws {
        let desk = try EarDesk()
        desk.ear.consume(EarDesk.voice)
        desk.ear.consume(EarDesk.silence)
        desk.ear.discard()
        desk.final("a", "Delete it")
        #expect(!desk.log.contains { $0.hasPrefix("command") })
    }

    @Test func theSessionsOwnVoiceIsNoRequest() async throws {
        let desk = try EarDesk()
        desk.ear.sounding = "The report has three pages."
        desk.ear.consume(EarDesk.voice)
        desk.ear.consume(EarDesk.silence)
        desk.delta("a", "the report has")
        desk.final("a", "The report has three pages")
        #expect(desk.log.isEmpty)
    }

    @Test func talkingOverTheReplyStopsItAndCounts() async throws {
        let desk = try EarDesk()
        desk.ear.sounding = "The report has three pages."
        desk.ear.consume(EarDesk.voice)
        desk.delta("a", "Wait, open Safari")
        #expect(desk.log == ["barge", "speech", "preview Wait, open Safari"])
        desk.ear.consume(EarDesk.silence)
        desk.final("a", "Wait, open Safari")
        #expect(desk.log.last == "command Wait, open Safari")
    }

    @Test func aLostConnectionIsReportedOnce() async throws {
        let desk = try EarDesk()
        desk.socket.drop()
        await desk.until { desk.log.contains("failure") }
        #expect(desk.log.filter { $0 == "failure" }.count == 1)
        #expect(desk.source.stopped)
    }

    @Test func aKeyRefusedAfterConnectingIsNamed() async throws {
        let desk = try EarDesk()
        desk.socket.say(#"{"type":"error","error":{"code":"invalid_api_key"}}"#)
        await desk.until { desk.log.contains("failure") }
        #expect(desk.reason == .unauthorized)
        #expect(!desk.hadAnswered)
    }
}

final class EarDesk {
    static let voice = tone(seconds: 0.2, 1400), silence = tone(seconds: 0.4, 0)
    let source = FakeSource(), socket = FakeSocket()
    private(set) var log: [String] = []
    private(set) var reason: ProviderError?
    private(set) var hadAnswered = false
    let ear: EngineEar

    init() throws {
        let (source, socket) = (source, socket)
        ear = EngineEar(source: source, connect: { OpenAIRecognizer(socket: socket) })
        ear.onSpeech = { [unowned self] in log.append("speech") }
        ear.onPreview = { [unowned self] in log.append("preview " + $0) }
        ear.onEnding = { [unowned self] in log.append("ending") }
        ear.onCommand = { [unowned self] in log.append("command " + $0) }
        ear.onBargeIn = { [unowned self] in log.append("barge") }
        ear.onIncomplete = { [unowned self] in log.append("incomplete") }
        ear.onFailure = { [unowned self] in (reason, hadAnswered) = ($0, $1); log.append("failure") }
        try ear.start()
    }

    func delta(_ item: String, _ text: String) { ear.receive(.more(text, of: item)) }
    func final(_ item: String, _ text: String) { ear.receive(.final(text, of: item)) }
    func until(_ done: () -> Bool) async {
        for _ in 0..<200 where !done() { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(done())
    }

    private static func tone(seconds: Double, _ level: Int16) -> Data {
        [Int16](repeating: level, count: Int(24_000 * seconds)).withUnsafeBytes { Data($0) }
    }
}

nonisolated final class FakeSource: AudioSource, @unchecked Sendable {
    private let lock = NSLock()
    private var ended = false
    private let stream = AsyncStream<Data>.makeStream()
    var stopped: Bool { lock.withLock { ended } }
    func start() throws -> AsyncStream<Data> { stream.stream }
    func stop() {
        lock.withLock { ended = true }
        stream.continuation.finish()
    }
}

nonisolated final class FakeSocket: TranscriptionSocket, @unchecked Sendable {
    private let lock = NSLock()
    private var messages: [String] = [], over = false
    private let incoming = AsyncThrowingStream<String, Error>.makeStream()
    var sent: [String] { lock.withLock { messages } }
    var closed: Bool { lock.withLock { over } }
    func send(_ text: String) async throws { lock.withLock { messages.append(text) } }
    func receive() async throws -> String {
        for try await text in incoming.stream { return text }
        throw URLError(.networkConnectionLost)
    }
    func say(_ text: String) { incoming.continuation.yield(text) }
    func drop() { incoming.continuation.finish(throwing: URLError(.networkConnectionLost)) }
    func close() {
        lock.withLock { over = true }
        incoming.continuation.finish()
    }
}
