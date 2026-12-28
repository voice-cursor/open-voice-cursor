import CoreGraphics
import Foundation
import Testing
@testable import LiveEngine

/// No sound and no network.
struct EngineReplyVoiceTests {
    private func until(_ done: () -> Bool) async {
        for _ in 0..<400 where !done() { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(done())
    }

    @Test func aReplyIsKnownWhileItSoundsAndForgottenAfterwards() async {
        let speaker = FakeSpeaker()
        let voice = EngineReplyVoice(fetch: { _ in FakeSpeaker.sound(pieces: 3) }, makeSpeaker: { speaker })
        var told: [String?] = []
        voice.onWords = { told.append($0) }
        voice.say(" Three pages. ")
        #expect(voice.words == "Three pages.")
        await until { voice.words == nil }
        #expect(told == ["Three pages.", nil])
        #expect(await speaker.played == 3)
    }

    @Test func aNewReplyTakesThePlaceOfTheLast() async {
        var speakers: [FakeSpeaker] = []
        let voice = EngineReplyVoice(fetch: { _ in FakeSpeaker.sound(pieces: nil) }, makeSpeaker: {
            speakers.append(FakeSpeaker())
            return speakers.last!
        })
        voice.say("One")
        voice.say("Two")
        #expect(voice.words == "Two")
        while await !speakers[0].stopped { await Task.yield() }
        #expect(await !speakers[1].stopped)
        voice.stop()
        #expect(voice.words == nil)
    }

    @Test func aReplyThatCannotBeFetchedLeavesNothingBehind() async {
        let voice = EngineReplyVoice(fetch: { _ in AsyncThrowingStream { $0.finish(throwing: URLError(.timedOut)) } },
                                     makeSpeaker: { FakeSpeaker() })
        voice.say("One")
        await until { voice.words == nil }
    }

    @Test func theRequestAsksForPlainSamplesAndIsBounded() throws {
        let request = EngineProvider.speechRequest(String(repeating: "好", count: 3_000), key: "test")
        let body = try JSONDecoder().decode([String: String].self, from: #require(request.httpBody))
        #expect(request.url?.absoluteString == "https://api.openai.com/v1/audio/speech")
        #expect(body["input"]?.count == 2_000)
        #expect(body["response_format"] == "pcm")
    }

    @Test func theModelCannotPressTheAppsOwnShortcut() {
        defer { EngineKeyboard.ownShortcut = nil }
        EngineKeyboard.ownShortcut = .init(code: 49, flags: .maskControl)
        #expect(EngineKeyboard.isOwnShortcut(49, .maskControl))
        #expect(!EngineKeyboard.isOwnShortcut(49, .maskCommand))
        #expect(!EngineKeyboard.isOwnShortcut(50, .maskControl))
    }
}

private actor FakeSpeaker: EngineSpeaker {
    private(set) var played = 0, stopped = false
    func play(_ samples: Data) { played += 1 }
    func drain() {}
    func stop() { stopped = true }

    /// Without a number of pieces it never ends.
    nonisolated static func sound(pieces: Int?) -> AsyncThrowingStream<Data, Error> {
        AsyncThrowingStream { sound in
            guard let pieces else { return }
            for _ in 0..<pieces { sound.yield(Data(count: 4_800)) }
            sound.finish()
        }
    }
}
