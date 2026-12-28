import AVFoundation
import NaturalLanguage

/// The voice of this Mac. It needs no key, and nothing leaves the Mac.
enum MacVoice {
    /// The words as 24 kHz mono 16-bit speech, in the language they are written in.
    static func speech(_ text: String) -> AsyncThrowingStream<Data, Error> {
        let utterance = AVSpeechUtterance(string: String(text.prefix(2_000)))
        if let language = NLLanguageRecognizer.dominantLanguage(for: text)?.rawValue { utterance.voice = voice(language) }
        return AsyncThrowingStream { sound in
            let source = Source()
            sound.onTermination = { _ in source.stop() }
            source.start(utterance) { piece in if let piece { sound.yield(piece) } else { sound.finish() } }
        }
    }

    /// The recognizer says `zh-Hans`, the voices are named by region.
    static func voice(_ language: String) -> AVSpeechSynthesisVoice? {
        let named = ["zh-Hans": "zh-CN", "zh-Hant": "zh-TW"][language] ?? language
        return AVSpeechSynthesisVoice(language: named)
    }

    /// Keeps the synthesizer for as long as it speaks.
    private nonisolated final class Source: @unchecked Sendable {
        private let synthesizer = AVSpeechSynthesizer()
        private var converter: AVAudioConverter?
        private let to = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 24_000, channels: 1, interleaved: true)!

        func start(_ utterance: AVSpeechUtterance, _ take: @escaping @Sendable (Data?) -> Void) {
            synthesizer.write(utterance) { [self] buffer in
                // An empty piece is the end.
                guard let buffer = buffer as? AVAudioPCMBuffer, buffer.frameLength > 0 else { return take(nil) }
                if let data = convert(buffer) { take(data) }
            }
        }

        func stop() { synthesizer.stopSpeaking(at: .immediate) }

        private func convert(_ buffer: AVAudioPCMBuffer) -> Data? {
            if converter?.inputFormat != buffer.format { converter = AVAudioConverter(from: buffer.format, to: to) }
            let room = AVAudioFrameCount(Double(buffer.frameLength) * to.sampleRate / buffer.format.sampleRate) + 64
            guard let converter, let output = AVAudioPCMBuffer(pcmFormat: to, frameCapacity: room) else { return nil }
            var isUsed = false
            converter.convert(to: output, error: nil) { _, status in
                status.pointee = isUsed ? .noDataNow : .haveData
                defer { isUsed = true }
                return isUsed ? nil : buffer
            }
            guard output.frameLength > 0, let samples = output.int16ChannelData?[0] else { return nil }
            return Data(bytes: samples, count: Int(output.frameLength) * 2)
        }
    }
}
