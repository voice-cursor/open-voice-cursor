import AVFoundation
import Foundation
import XCTest
@testable import Providers

/// The talk key path against the real transcription service, with speech made by `/usr/bin/say` in a temporary folder.
/// Prints what comes back and how long after the release. Nobody speaks and nothing touches the Mac.
/// Skipped unless OVC_LIVE_OPENAI=1 and OPENAI_API_KEY are set.
final class LiveTalkKeyTests: XCTestCase {
    private static let runs = 5
    private var key = "", folder: URL!

    override func setUpWithError() throws {
        let env = ProcessInfo.processInfo.environment
        guard env["OVC_LIVE_OPENAI"] == "1", let key = env["OPENAI_API_KEY"], !key.isEmpty else {
            throw XCTSkip("Set OVC_LIVE_OPENAI=1 and OPENAI_API_KEY to run")
        }
        self.key = key
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("open-voice-cursor-live-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { if let folder { try? FileManager.default.removeItem(at: folder) } }

    func testCommands() async throws {
        try await measure("English command", "Open YouTube Music in Chrome and play my liked songs", "Samantha")
        try await measure("Chinese command", "打开微信，给文件传输助手发一句你好", "Tingting")
    }

    func testShortChineseWithAndWithoutLanguages() async throws {
        for text in ["好了", "打开"] {
            try await measure("Short \(text), no languages", text, "Tingting")
            try await measure("Short \(text), languages en zh", text, "Tingting", languages: ["en", "zh"])
        }
    }

    func testALanguageThatIsNotListed() async throws {
        try await measure("Chinese, languages en only", "打开微信，给文件传输助手发一句你好", "Tingting", languages: ["en"])
        try await measure("English, languages zh only", "Open YouTube Music in Chrome and play my liked songs", "Samantha", languages: ["zh"])
    }

    func testAnAppNameWithAndWithoutKeywords() async throws {
        try await measure("App name, no keywords", "Open T3 Code", "Samantha")
        try await measure("App name, keywords", "Open T3 Code", "Samantha", keywords: Self.apps)
    }

    /// Names that are only hints must not be heard in sound without words, which must not pause a task.
    func testKeywordsInventNoWords() async throws {
        var noise = Data()
        for _ in 0..<48_000 { withUnsafeBytes(of: Int16.random(in: -900...900).littleEndian) { noise.append(contentsOf: $0) } }
        try await measure("Noise, no hints", sound: noise)
        try await measure("Noise, hints", sound: noise, languages: ["en", "zh"], keywords: Self.apps)
        try await measure("Short 好了, hints", "好了", "Tingting", languages: ["en", "zh"], keywords: Self.apps)
    }

    /// As in a session: connected before the first hold, then three minutes without one, then a connection that is lost.
    func testAConnectionKeptReady() async throws {
        for (name, text, voice) in [("Short 打开", "打开", "Tingting"),
                                    ("English command", "Open YouTube Music in Chrome and play my liked songs", "Samantha")] {
            let sound = try speech(text, voice)
            let runs = try await withThrowingTaskGroup(of: [(String, Double)].self) { group in
                for _ in 0..<Self.runs { group.addTask { try await self.keptReady(sound) } }
                return try await group.reduce(into: []) { $0.append($1) }
            }
            for (i, hold) in ["first", "after 3 minutes", "after a loss"].enumerated() {
                runs.forEach { print("LIVE \(name) | \(hold) | \(Int($0[i].1)) ms | \($0[i].0)") }
                report("\(name) | \(hold)", runs.map { $0[i].1 })
            }
        }
    }

    private func keptReady(_ sound: Data) async throws -> [(String, Double)] {
        let sent = Sent(), names = Names(), key = key, audio = FileAudio(sound), events = AsyncStream<VoiceEvent>.makeStream()
        var options = VoiceOptions()
        options.languages = ["en", "zh"]
        options.keywords = { names.next() }
        let voice = VoiceInput(target: RecordingTarget(), options: options, audio: audio, connect: {
            sent.wrap(try OpenAITranscriptionSocket(apiKey: key))
        }, onStatus: { _ in }, onEvent: { events.continuation.yield($0) })
        await voice.keepReady(if: { true })
        for await event in events.stream where event == .connected { break }
        var results = [try await hold(voice, audio, events.stream)]
        try await Task.sleep(nanoseconds: 180_000_000_000)
        results.append(try await hold(voice, audio, events.stream))
        XCTAssertEqual([sent.connections, sent.updates], [1, 3], "one connection, and hints with each hold")
        sent.drop()
        try await Task.sleep(nanoseconds: 100_000_000)
        results.append(try await hold(voice, audio, events.stream))
        await voice.abort()
        XCTAssertEqual([sent.connections, sent.errors], [2, 0])
        return results
    }

    private static let apps = ["Finder", "Google Chrome", "T3 Code", "Notes", "Slack", "微信"]

    // MARK: One press

    private func measure(_ name: String, _ text: String, _ voice: String, languages: [String] = [], keywords: [String] = []) async throws {
        try await measure(name, sound: try speech(text, voice), languages: languages, keywords: keywords)
    }

    private func measure(_ name: String, sound: Data, languages: [String] = [], keywords: [String] = []) async throws {
        var times: [[Double]] = [[], []]
        for _ in 0..<Self.runs {
            for (i, (words, ms)) in try await pressTwice(sound, languages, keywords).enumerated() {
                times[i].append(ms)
                print("LIVE \(name) | press \(i + 1) | \(Int(ms)) ms | \(words)")
            }
        }
        for (i, all) in times.enumerated() { report("\(name) | press \(i + 1)", all) }
    }

    private func report(_ name: String, _ times: [Double]) {
        let all = times.sorted()
        print("LIVE \(name) | release to final: median \(Int(all[all.count / 2])), min \(Int(all[0])), max \(Int(all[all.count - 1])) ms")
    }

    /// The first press opens the connection, as when none could be kept ready. The second one reuses it.
    private func pressTwice(_ sound: Data, _ languages: [String], _ keywords: [String]) async throws -> [(String, Double)] {
        var options = VoiceOptions()
        options.languages = languages
        options.keywords = { keywords }
        let sent = Sent(), key = key
        let audio = FileAudio(sound), events = AsyncStream<VoiceEvent>.makeStream()
        let voice = VoiceInput(target: RecordingTarget(), options: options, audio: audio, connect: {
            sent.wrap(try OpenAITranscriptionSocket(apiKey: key))
        }, onStatus: { _ in }, onEvent: { events.continuation.yield($0) })
        var results: [(String, Double)] = []
        for _ in 0..<2 { results.append(try await hold(voice, audio, events.stream)) }
        await voice.abort()
        XCTAssertEqual([sent.connections, sent.updates, sent.errors], [1, languages.isEmpty && keywords.isEmpty ? 1 : 2, 0],
                       "one connection, and the service took the hints")
        return results
    }

    /// The words, and the time from the release until they are here.
    private func hold(_ voice: VoiceInput, _ audio: FileAudio, _ events: AsyncStream<VoiceEvent>) async throws -> (String, Double) {
        try await voice.start(continuous: false)
        await audio.waitForEnd()
        let released = ContinuousClock.now
        await voice.finishSpeaking()
        var words = ""
        loop: for await event in events {
            switch event {
            case .final(let text, _): words = text; break loop
            case .empty: words = "(no words)"; break loop
            case .failed(let error): XCTFail("\(error)"); words = "(failed)"; break loop
            default: continue
            }
        }
        return (words, released.duration(to: .now) / .milliseconds(1))
    }

    /// 24 kHz mono 16-bit, without the quiet at its end, so the key is let go with the last word.
    private func speech(_ text: String, _ voice: String) throws -> Data {
        let url = folder.appendingPathComponent("\(UUID().uuidString).wav")
        let say = Process()
        say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        say.arguments = ["-v", voice, "-o", url.path, "--file-format=WAVE", "--data-format=LEI16@24000", text]
        try say.run()
        say.waitUntilExit()
        XCTAssertEqual(say.terminationStatus, 0)
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatInt16, interleaved: true)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: buffer)
        let samples = UnsafeBufferPointer(start: try XCTUnwrap(buffer.int16ChannelData)[0], count: Int(buffer.frameLength))
        let end = try XCTUnwrap(samples.lastIndex { abs(Int($0)) > 300 }, "say made no sound")
        return Data(buffer: UnsafeBufferPointer(rebasing: samples[...end]))
    }
}

/// Plays a recording at the pace of a microphone each time it is opened, then quiet until it is closed.
private final class FileAudio: AudioSource, @unchecked Sendable {
    private let sound: Data
    private var ended = AsyncStream<Void>.makeStream()
    private var player: Task<Void, Never>?
    init(_ sound: Data) { self.sound = sound }

    func start() throws -> AsyncStream<Data> {
        let (stream, out) = AsyncStream<Data>.makeStream()
        ended = AsyncStream<Void>.makeStream()
        let (sound, ended) = (sound, ended.continuation)
        player = Task {
            // 50 ms each.
            let size = 2400, start = ContinuousClock.now
            var sent = 0
            while !Task.isCancelled {
                let piece = sound.dropFirst(sent).prefix(size)
                sent += size
                try? await Task.sleep(until: start + .seconds(Double(sent) / VoiceOptions.bytesPerSecond))
                out.yield(piece + Data(count: size - piece.count))
                if sent >= sound.count { ended.finish() }
            }
            out.finish()
        }
        return stream
    }

    func stop() { player?.cancel() }
    func waitForEnd() async { for await _ in ended.stream {} }
}

/// Other app names each time.
private final class Names: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func next() -> [String] {
        lock.withLock {
            count += 1
            return ["Notes", "App \(count)"]
        }
    }
}

/// Counts the connections, the session updates and the errors of the service, such as refused hints.
private final class Sent: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0, refusals = 0, sockets: [any TranscriptionSocket] = []
    var updates: Int { lock.withLock { count } }
    var errors: Int { lock.withLock { refusals } }
    var connections: Int { lock.withLock { sockets.count } }
    func drop() { lock.withLock { sockets.last }?.close() }
    func wrap(_ socket: any TranscriptionSocket) -> any TranscriptionSocket {
        lock.withLock { sockets.append(socket) }
        return Counted(socket: socket, sent: self)
    }

    private struct Counted: TranscriptionSocket {
        let socket: any TranscriptionSocket, sent: Sent
        func send(_ text: String) async throws {
            if text.contains("\"session.update\"") { sent.lock.withLock { sent.count += 1 } }
            try await socket.send(text)
        }
        func receive() async throws -> String {
            let text = try await socket.receive()
            if text.contains(#""type":"error""#) {
                sent.lock.withLock { sent.refusals += 1 }
                print("LIVE error event: \(text)")
            }
            return text
        }
        func ping(_ pong: @escaping @Sendable (Error?) -> Void) { socket.ping(pong) }
        func close() { socket.close() }
    }
}
