import AVFoundation
import Foundation
import XCTest
@testable import Providers

/// Hands-free against the real transcription service, with speech made by `/usr/bin/say` in a temporary folder: a pause in
/// the middle of a phrase must not cut it in two. Prints the words and the time from the end of speech to the transcript.
/// Nobody speaks and nothing touches the Mac. Skipped unless OVC_LIVE_OPENAI=1 and OPENAI_API_KEY are set.
final class LiveHandsFreeTests: XCTestCase {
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

    func testAPauseInTheMiddleOfAPhraseKeepsOneSentence() async throws {
        try await measure("English", "Open YouTube Music in Chrome and [[slnc 800]] play my liked songs", "Samantha")
        try await measure("Chinese", "打开微信，给 [[slnc 800]] 文件传输助手发一句你好", "Tingting")
    }

    private func measure(_ name: String, _ text: String, _ voice: String) async throws {
        let sound = try speech(text, voice)
        print("LIVE \(name) | longest pause inside the phrase \(Int(longestPause(sound) * 1000)) ms")
        let results = try await withThrowingTaskGroup(of: (Int, Double, String).self) { group in
            for _ in 0..<Self.runs { group.addTask { try await self.listen(sound) } }
            return try await group.reduce(into: []) { $0.append($1) }
        }
        for (count, ms, words) in results { print("LIVE \(name) | sentences \(count) | end of speech to final \(Int(ms)) ms | \(words)") }
        let all = results.map(\.1).sorted()
        print("LIVE \(name) | end of speech to final: median \(Int(all[all.count / 2])), min \(Int(all[0])), max \(Int(all[all.count - 1])) ms")
        XCTAssertTrue(results.allSatisfy { $0.0 == 1 }, "\(name): one sentence each time")
    }

    /// How many sentences came back, the time from the end of speech to the first transcript, and its words.
    private func listen(_ sound: Data) async throws -> (Int, Double, String) {
        var options = VoiceOptions()
        options.languages = ["en", "zh"]
        let key = key, audio = FileAudio(sound), finals = Finals()
        let voice = VoiceInput(target: RecordingTarget(), options: options, audio: audio,
                               connect: { try OpenAITranscriptionSocket(apiKey: key) }, onStatus: { _ in },
                               onEvent: { if case .final(let text, _) = $0 { finals.add(text) } })
        try await voice.start(continuous: true)
        let deadline = ContinuousClock.now + .seconds(30)
        while finals.first == nil, ContinuousClock.now < deadline { try await Task.sleep(nanoseconds: 10_000_000) }
        let first = try XCTUnwrap(finals.first, "no transcript")
        // Long enough for a second sentence, had the pause cut the phrase in two.
        try await Task.sleep(nanoseconds: 4_000_000_000)
        await voice.abort()
        let spokenUntil = try XCTUnwrap(audio.spokenUntil)
        return (finals.all.count, spokenUntil.duration(to: first.at) / .milliseconds(1), finals.all.joined(separator: " | "))
    }

    private func longestPause(_ sound: Data) -> Double {
        var longest = 0, run = 0
        sound.withUnsafeBytes { raw in
            for sample in raw.bindMemory(to: Int16.self) {
                run = abs(Int(sample)) > 300 ? 0 : run + 1
                longest = max(longest, run)
            }
        }
        return Double(longest) / 24_000
    }

    /// 24 kHz mono 16-bit, without the quiet at its end.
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

/// Half a second of quiet, the recording at the pace of a microphone, then quiet until it is closed.
private final class FileAudio: AudioSource, @unchecked Sendable {
    private let sound: Data, lock = NSLock()
    private var player: Task<Void, Never>?, ended: ContinuousClock.Instant?
    init(_ sound: Data) { self.sound = Data(count: 24_000) + sound }
    var spokenUntil: ContinuousClock.Instant? { lock.withLock { ended } }

    func start() throws -> AsyncStream<Data> {
        let (stream, out) = AsyncStream<Data>.makeStream()
        let sound = sound
        player = Task { [weak self] in
            // 50 ms each.
            let size = 2400, start = ContinuousClock.now
            var sent = 0
            while !Task.isCancelled {
                let piece = sound.dropFirst(sent).prefix(size)
                sent += size
                try? await Task.sleep(until: start + .seconds(Double(sent) / VoiceOptions.bytesPerSecond))
                out.yield(piece + Data(count: size - piece.count))
                if sent >= sound.count, let self { self.lock.withLock { if self.ended == nil { self.ended = start + .seconds(Double(sound.count) / VoiceOptions.bytesPerSecond) } } }
            }
            out.finish()
        }
        return stream
    }

    func stop() { player?.cancel() }
}

private final class Finals: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [(String, ContinuousClock.Instant)] = []
    func add(_ text: String) { lock.withLock { list.append((text, .now)) } }
    var first: (text: String, at: ContinuousClock.Instant)? { lock.withLock { list.first.map { ($0.0, $0.1) } } }
    var all: [String] { lock.withLock { list.map(\.0) } }
}
