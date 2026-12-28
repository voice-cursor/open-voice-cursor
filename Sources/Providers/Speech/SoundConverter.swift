import AVFoundation
import Foundation

/// 24 kHz mono 16-bit samples at another rate. Pieces have to come in order.
final class SoundConverter: @unchecked Sendable {
    private let from = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 24_000, channels: 1, interleaved: true)!
    private let to: AVAudioFormat
    private let converter: AVAudioConverter?

    convenience init(rate: Double) { self.init(to: AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: rate, channels: 1, interleaved: true)!) }
    init(to: AVAudioFormat) {
        self.to = to
        converter = AVAudioConverter(from: from, to: to)
    }

    func buffer(_ samples: Data) -> AVAudioPCMBuffer? {
        let count = samples.count / 2
        guard count > 0, let converter, let input = AVAudioPCMBuffer(pcmFormat: from, frameCapacity: AVAudioFrameCount(count)), let target = input.int16ChannelData?[0],
              let output = AVAudioPCMBuffer(pcmFormat: to, frameCapacity: AVAudioFrameCount(Double(count) * to.sampleRate / from.sampleRate) + 64) else { return nil }
        input.frameLength = AVAudioFrameCount(count)
        _ = samples.withUnsafeBytes { memcpy(target, $0.baseAddress!, count * 2) }
        var isUsed = false
        converter.convert(to: output, error: nil) { _, status in
            status.pointee = isUsed ? .noDataNow : .haveData
            defer { isUsed = true }
            return isUsed ? nil : input
        }
        return output.frameLength > 0 ? output : nil
    }

    func convert(_ samples: Data) -> Data? {
        guard let output = buffer(samples), let data = output.int16ChannelData?[0] else { return nil }
        return Data(bytes: data, count: Int(output.frameLength) * 2)
    }
}
