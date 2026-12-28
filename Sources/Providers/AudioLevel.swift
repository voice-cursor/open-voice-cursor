import Foundation

/// How loud 16-bit little-endian mono PCM is, for the level meter. Decides nothing about speech.
package enum AudioLevel {
    /// RMS level, 0...1.
    package static func rms(_ pcm: Data) -> Double {
        let n = pcm.count / 2
        guard n > 0 else { return 0 }
        let sum = pcm.withUnsafeBytes { raw -> Double in
            var acc = 0.0
            for i in 0..<n {
                let s = Double(Int16(littleEndian: raw.loadUnaligned(fromByteOffset: i * 2, as: Int16.self))) / 32768
                acc += s * s
            }
            return acc
        }
        return (sum / Double(n)).squareRoot()
    }
}
