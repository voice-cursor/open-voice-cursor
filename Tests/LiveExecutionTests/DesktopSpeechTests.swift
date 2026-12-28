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
        #expect(!speech.isComplete)
        speech.append(sound(1_600))
        #expect(speech.hasStarted)
        speech.append(Data(count: 9_598))
        #expect(!speech.isComplete)
        speech.append(Data(count: 2))
        #expect(speech.isComplete)
    }

    @Test internal func resumedVoiceInSameChunkWinsOverPause() {
        var speech = DesktopSpeech()
        speech.append(sound(2_560))
        speech.append(Data(count: 9_600) + sound(640))
        #expect(!speech.isComplete)
        speech.append(Data(count: 9_600))
        #expect(speech.isComplete)
    }

    @Test internal func ignoresTransientAndKeepsPartialFrames() {
        var speech = DesktopSpeech()
        speech.append(sound(320))
        speech.append(Data(count: 12_800))
        #expect(!speech.hasStarted)
        #expect(!speech.isComplete)
        let packet = sound(1_600)
        speech.append(packet.prefix(99))
        speech.append(packet.dropFirst(99))
        #expect(speech.hasStarted)
    }

    @Test internal func shortPauseOnlyFinishesLocalPrediction() {
        var speech = DesktopSpeech()
        speech.append(sound(1_920))
        speech.append(Data(count: 3_838))
        #expect(!speech.canPredictEnd)
        speech.append(Data(count: 2))
        #expect(speech.canPredictEnd)
        #expect(!speech.isComplete)
        speech.append(sound(640))
        #expect(!speech.canPredictEnd)
        speech.append(Data(count: 9_600))
        #expect(speech.isComplete)
    }

    @Test internal func bothRecognizersMustAgreeOnAllWords() {
        #expect(DesktopSpeech.agrees("Open Finder.", with: "open Finder"))
        #expect(!DesktopSpeech.agrees("   ", with: ""))
        #expect(!DesktopSpeech.agrees("返回", with: "不要返回"))
        #expect(!DesktopSpeech.agrees("type 2.3", with: "type 23"))
        #expect(!DesktopSpeech.agrees("open", with: "open it"))
        #expect(!DesktopSpeech.agrees("open it", with: "open"))
    }
}
