import Foundation
import Testing
@testable import LiveExecution

internal struct DesktopSpeechTests {
    private func sound(_ samples: Int) -> Data {
        Array(repeating: Int16(1400), count: samples).withUnsafeBytes { Data($0) }
    }

    @Test internal func usesSamplesInsteadOfWaitingForNetworkTextOrTimers() {
        var speech = DesktopSpeech()
        speech.append(Data(count: 16_000))
        #expect(!speech.hasStarted)
        #expect(!speech.isQuiet(for: 15))
        speech.append(sound(1_600))
        #expect(speech.hasStarted)
        speech.append(Data(count: 9_598))
        #expect(!speech.isQuiet(for: 15))
        speech.append(Data(count: 2))
        #expect(speech.isQuiet(for: 15))
    }

    @Test internal func resumedVoiceInSameChunkWinsOverPause() {
        var speech = DesktopSpeech()
        speech.append(sound(2_560))
        speech.append(Data(count: 9_600) + sound(640))
        #expect(!speech.isQuiet(for: 15))
        speech.append(Data(count: 9_600))
        #expect(speech.isQuiet(for: 15))
    }

    @Test internal func ignoresTransientAndKeepsPartialFrames() {
        var speech = DesktopSpeech()
        speech.append(sound(320))
        speech.append(Data(count: 12_800))
        #expect(!speech.hasStarted)
        #expect(!speech.isQuiet(for: 15))
        let packet = sound(1_600)
        speech.append(packet.prefix(99))
        speech.append(packet.dropFirst(99))
        #expect(speech.hasStarted)
    }
}
