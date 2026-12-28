import AVFoundation
import XCTest
@testable import Providers

/// The recognizers against the real thing, with speech made by `/usr/bin/say`, sent at the pace it is spoken. Nobody speaks.
/// OVC_LIVE_VOICE names them, such as `mac` or `openai,deepgram`; each service takes its key from the environment.
final class LiveRecognizerTests: XCTestCase {
    func testTwoCommandsInARow() async throws {
        let env = ProcessInfo.processInfo.environment
        let names = (env["OVC_LIVE_VOICE"] ?? "").split(separator: ",").map(String.init)
        guard !names.isEmpty else { throw XCTSkip("Set OVC_LIVE_VOICE to run") }
        for name in names {
            let service = try XCTUnwrap(VoiceService.find(name))
            let key = service.account?.keyName.flatMap { env[$0] } ?? ""
            let hearing = Hearing(service: service, key: key, language: "zh-CN")
            let clock = ContinuousClock(), start = clock.now
            try await hearing.check()
            print("[\(name)] checked in \(clock.now - start)")
            let ear = try hearing.recognizer(RecognizerHints(languages: ["zh", "en"], names: ["Safari", "Finder"]))
            let sounds = [try speech("打开备忘录，新建一条明天开会的笔记", "Tingting"), try speech("然后打开设置", "Tingting")]
            let ends = Ends()
            let reader = Task {
                var finals: [String] = [], first: [String: ContinuousClock.Instant] = [:]
                while finals.count < sounds.count {
                    for event in try await ear.news() {
                        switch event {
                        case .more(let text, let id), .soFar(let text, let id): if !text.isEmpty, first[id] == nil { first[id] = clock.now }
                        case .final(let text, let id):
                            let ended = ends.at(finals.count)
                            finals.append(text)
                            print("[\(name)] \(text) | first words \(first[id].map { "\($0 - ended.begun)" } ?? "none"), final after the end \(clock.now - ended.ended)")
                        case .cutOff: finals.append("")
                        }
                    }
                }
                return finals
            }
            for sound in sounds {
                let begun = clock.now
                for at in stride(from: 0, to: sound.count, by: 4_800) {
                    try await ear.hear(sound[at..<min(at + 4_800, sound.count)])
                    try await Task.sleep(for: .milliseconds(100))
                }
                ends.add(begun, clock.now)
                try await ear.endUtterance()
                try await Task.sleep(for: .milliseconds(400))
            }
            let limit = Task { try await Task.sleep(for: .seconds(10)); ear.close() }
            let finals = try await reader.value
            limit.cancel()
            ear.close()
            XCTAssertTrue(finals[0].contains("备忘录"), finals[0])
            XCTAssertTrue(finals[1].contains("设置"), finals[1])
        }
    }

    func testARefusedKey() async throws {
        let names = (ProcessInfo.processInfo.environment["OVC_LIVE_VOICE"] ?? "").split(separator: ",").compactMap { VoiceService.find(String($0)) }
        guard !names.isEmpty else { throw XCTSkip("Set OVC_LIVE_VOICE to run") }
        // Costs nothing and needs no account, so every service is asked.
        for service in VoiceService.vendors {
            do {
                try await Hearing(service: service, key: "not-a-key").check()
                XCTFail("\(service.name) took a wrong key")
            } catch { print("[\(service.id)] a wrong key: \(error)") }
        }
    }

    private func speech(_ text: String, _ voice: String) throws -> Data {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("ovc-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: file) }
        let say = Process()
        say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        say.arguments = ["-v", voice, "-o", file.path, "--file-format=WAVE", "--data-format=LEI16@24000", text]
        try say.run()
        say.waitUntilExit()
        let audio = try AVAudioFile(forReading: file, commonFormat: .pcmFormatInt16, interleaved: true)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: AVAudioFrameCount(audio.length)))
        try audio.read(into: buffer)
        return Data(bytes: buffer.int16ChannelData![0], count: Int(buffer.frameLength) * 2)
    }

    private final class Ends: @unchecked Sendable {
        private let lock = NSLock()
        private var all: [(begun: ContinuousClock.Instant, ended: ContinuousClock.Instant)] = []
        func add(_ begun: ContinuousClock.Instant, _ ended: ContinuousClock.Instant) { lock.withLock { all.append((begun, ended)) } }
        func at(_ index: Int) -> (begun: ContinuousClock.Instant, ended: ContinuousClock.Instant) {
            lock.withLock { index < all.count ? all[index] : (.now, .now) }
        }
    }
}
