import Foundation

/// Desktop-only endpoint over mono signed PCM in 20 ms frames, 16 kHz unless told otherwise. Advance on received audio, never on a delayed UI tick.
public struct DesktopSpeech: Sendable {
    private var remainder = Data()
    private var voicedFrames = 0
    private var quietFrames = 0

    /// A burst shorter than 100 ms cannot start a turn by itself.
    public private(set) var hasStarted = false

    /// Six quiet frames can close a speculative local pass without closing the microphone or cloud turn.
    public var canPredictEnd: Bool { hasStarted && quietFrames >= 6 }

    /// Fifteen complete 20 ms frames of silence after a voice onset.
    public var isComplete: Bool { hasStarted && quietFrames >= 15 }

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

    /// Allow sentence capitalization and an automatically added full stop. Never accept just a prefix.
    public static func agrees(_ final: String, with preview: String) -> Bool {
        let first = comparable(final)
        return !first.isEmpty && first == comparable(preview)
    }

    /// Preserve number and word boundaries across incremental recognition in different scripts.
    internal static func extends(_ words: String, fragment: String) -> Bool {
        let head = comparable(compact(fragment))
        let tail = comparable(compact(words))
        guard let last = head.last, tail.hasPrefix(head) else { return false }
        guard let next = tail.dropFirst(head.count).first else { return true }
        return isIdeograph(last) || next.isWhitespace || next.isPunctuation
    }

    private static func comparable(_ text: String) -> String {
        var value = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if value.last == "." || value.last == "。" { value.removeLast() }
        return value
    }

    /// A pause between scripts can surface as an ASR space. Keep Latin word and number boundaries intact.
    public static func sameSelection(_ words: String, with other: String) -> Bool {
        DesktopSpeech.agrees(compact(words), with: compact(other))
    }

    /// Permit an unfinished reference to a label, never an arbitrary new clause or digit.
    internal static func completesLabel(_ words: String, with spoken: String, label: String) -> Bool {
        let head = comparable(compact(words))
        let full = comparable(compact(spoken))
        guard !head.isEmpty, full.hasPrefix(head), let last = head.last else { return false }
        let tail = full.dropFirst(head.count)
        guard tail.first == " " || isIdeograph(last) else { return false }
        let word = tail.drop(while: \.isWhitespace)
        guard !word.isEmpty, word.allSatisfy(\.isLetter) else { return false }
        let target = comparable(compact(label))
        if isIdeograph(last) { return target.contains(word) }
        return target.split(whereSeparator: { !$0.isLetter }).contains(word)
    }

    /// The host has two model selections for this exact control. Require a reference shared
    /// by the instruction, the draft and the actual control. This never chooses a target.
    internal static func retainsReference(_ draft: String, in spoken: String, label: String) -> Bool {
        let head = terms(draft)
        let full = terms(spoken)
        guard head.count > 1, full.starts(with: head),
              !full.dropFirst(head.count).contains(where: { $0.contains(where: \.isNumber) }) else { return false }
        let title = terms(label)
        return zip(head, head.dropFirst()).contains { pair in
            zip(title, title.dropFirst()).contains { $0 == pair }
        }
    }

    /// Match only an existing proposal. A shared pair of adjacent words cannot identify a control.
    /// Later distinctive references supersede earlier ones after a spoken correction.
    internal static func reference(in words: String, labels: [String]) -> Int? {
        var owners: [String: Set<Int>] = [:]
        for (position, label) in labels.enumerated() {
            for pair in pairs(label) { owners[pair, default: []].insert(position) }
        }
        for pair in pairs(words).reversed() {
            guard let matches = owners[pair], matches.count == 1 else { continue }
            return matches.first
        }
        return nil
    }

    private static func pairs(_ text: String) -> [String] {
        let tokens = terms(text)
        return zip(tokens, tokens.dropFirst()).map { "\($0) \($1)" }
    }

    /// Spoken quantities can be rendered as words or digits. Never use this for literal input.
    public static func sameMotion(_ first: String, with second: String) -> Bool {
        let lhs = motionTerms(first)
        return !lhs.isEmpty && lhs == motionTerms(second)
    }

    internal static func motionTerms(_ text: String) -> [String] {
        let formatter = NumberFormatter()
        formatter.numberStyle = .spellOut
        let words = terms(text)
        return words.map { word in
            let value = String(word)
            guard word.allSatisfy(\.isLetter), let number = formatter.number(from: value),
                  formatter.string(from: number)?.lowercased() == value else { return value }
            return number.stringValue
        }
    }

    private static func terms(_ text: String) -> [Substring] {
        var result = ""
        for character in text.lowercased() {
            if isIdeograph(character) {
                result += " \(character) "
            } else {
                result.append(character)
            }
        }
        return result.split { !$0.isLetter && !$0.isNumber }
    }

    private static func compact(_ text: String) -> String {
        var result = ""
        var pending = false
        for character in text {
            if character == " " {
                pending = true
                continue
            }
            if pending, let previous = result.last, !isIdeograph(previous), !isIdeograph(character) {
                result.append(" ")
            }
            pending = false
            result.append(character)
        }
        return result
    }

    private static func isIdeograph(_ character: Character) -> Bool {
        character.unicodeScalars.first?.properties.isIdeographic == true
    }
}
