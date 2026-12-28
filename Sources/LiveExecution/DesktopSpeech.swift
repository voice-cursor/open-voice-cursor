import Foundation

/// Desktop-only endpoint over mono signed PCM in 20 ms frames, 16 kHz unless told otherwise. Advance on received audio, never on a delayed UI tick.
public struct DesktopSpeech: Sendable {
    private var remainder = Data()
    private var voicedFrames = 0
    private var quietFrames = 0

    /// A burst shorter than 100 ms cannot start a turn by itself.
    public private(set) var hasStarted = false

    /// The speaker has been silent for this many 20 ms frames after a voice onset.
    public func isQuiet(for frames: Int) -> Bool { hasStarted && quietFrames >= frames }

    private let frame: Int

    /// Create one detector per recognition turn.
    public init(sampleRate: Int = 16_000) { frame = sampleRate / 50 * 2 }

    /// Inspect all complete frames before making a decision, including resumed speech at the end of a packet.
    public mutating func append(_ packet: Data) {
        remainder.append(packet)
        while remainder.count >= frame {
            let energy = remainder.prefix(frame).withUnsafeBytes { bytes -> Double in
                var sum = 0.0
                for offset in stride(from: 0, to: frame, by: 2) {
                    let sample = Double(bytes.loadUnaligned(fromByteOffset: offset, as: Int16.self))
                    sum += sample * sample
                }
                return sum / Double(frame / 2)
            }
            remainder.removeFirst(frame)
            // Same normalized threshold as the AUHAL meter (4 * RMS > 0.055).
            if energy > 450.56 * 450.56 {
                quietFrames = 0
                voicedFrames += 1
                if voicedFrames >= 5 { hasStarted = true }
            } else {
                quietFrames += 1
                if quietFrames >= 3 { voicedFrames = 0 }
            }
        }
    }
}
