import Foundation

/// The words of one utterance as successive decodes arrive. It answers two questions for the planner:
/// which words have stopped changing, and whether the user is done. What the words mean, where one
/// instruction ends and whether the user took something back are the model's to judge.
public struct DesktopHearing: Sendable {
    /// Whether an instruction could end at a position.
    public enum Boundary: Sendable {
        /// A new clause begins here, or the utterance ended here.
        case closed
        /// More words are needed to tell.
        case pending
        /// The clause continues past this position.
        case open
    }

    /// The newest decode, as received.
    public private(set) var text = ""
    /// Comparable words: lower case, no punctuation, one ideograph per word.
    public private(set) var words: [String] = []
    /// How many leading words two consecutive decodes agreed on. All of them once the utterance ended.
    public private(set) var stable = 0
    /// The endpoint detector or a final transcript closed the utterance.
    public private(set) var ended = false
    /// The words are final: the recognizer delivered its transcript, or the instruction was typed.
    public private(set) var confirmed = false

    private var ends: [Int] = []
    /// Leading words a transcript already made final. Speech that continues the utterance leaves them settled.
    public private(set) var whole = 0

    /// Start an utterance with nothing heard.
    public init() {}

    /// A revised decode of the same utterance. Words that changed lose their stability.
    public mutating func decode(_ next: String) {
        guard !confirmed else { return }
        let previous = words
        read(next)
        if ended {
            stable = words.count
        } else {
            stable = zip(previous, words).prefix { $0 == $1 }.count
        }
    }

    /// The utterance is over. A final transcript, when there is one, replaces the last decode. The endpoint
    /// detector alone ends it on the last decode, which can still lack a word.
    public mutating func finish(_ final: String? = nil) {
        if let final {
            read(final)
            confirmed = true
        }
        ended = true
        stable = words.count
    }

    /// The user spoke again after the utterance ended. What was heard stays, and the utterance is open
    /// again until the next words arrive and end.
    @discardableResult
    public mutating func resume() -> Bool {
        guard ended else { return false }
        if confirmed { whole = words.count }
        ended = false
        confirmed = false
        return true
    }

    /// The raw text covering the first `count` words, with its original spelling and punctuation.
    public func text(upTo count: Int) -> String {
        guard count > 0 else { return "" }
        guard count < words.count else { return text.trimmingCharacters(in: .whitespacesAndNewlines) }
        return String(text.prefix(ends[count - 1])).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The raw text of words `start..<count`, as the recognizer spelled it: the separator before the
    /// first word is dropped, and a new line between two segments reads as a space.
    public func text(from start: Int, upTo count: Int) -> String {
        guard start >= 0, start < count, count <= words.count else { return "" }
        let lower = start == 0 ? 0 : ends[start - 1]
        let upper = count == words.count ? text.count : ends[count - 1]
        guard lower < upper else { return "" }
        let slice = String(text.dropFirst(lower).prefix(upper - lower)).replacingOccurrences(of: "\n", with: " ")
        return count == words.count ? slice.trimmingCharacters(in: .newlines) : slice
    }

    /// The longest prefix of the utterance that can no longer grow: all of it once it has ended.
    /// Where an instruction ends inside a sentence is for the model to read, not for a word list.
    public var committed: Int { ended ? words.count : 0 }

    /// Whether the first `count` words are settled. A word is settled once two decodes agree on it and a
    /// later word follows it, so half a word is never acted on. The last word is settled when the utterance
    /// ends. The later word itself can still change: a recognizer that revises in phrases a second apart
    /// would otherwise hold every command back by one more phrase.
    public func boundary(at count: Int) -> Boundary {
        guard count > 0, count <= words.count else { return .open }
        if count <= whole { return .closed }
        if count == words.count { return ended ? .closed : .pending }
        return count <= stable ? .closed : .pending
    }

    private mutating func read(_ next: String) {
        text = next
        words = []
        ends = []
        var current = ""
        var offset = 0
        func flush(_ words: inout [String], _ ends: inout [Int], _ current: inout String, at end: Int) {
            guard !current.isEmpty else { return }
            words.append(current)
            ends.append(end)
            current = ""
        }
        for character in next {
            if Self.isIdeograph(character) {
                flush(&words, &ends, &current, at: offset)
                words.append(String(character))
                ends.append(offset + 1)
            } else if character.isLetter || character.isNumber {
                current += character.lowercased()
            } else if character == "'" || character == "’", !current.isEmpty {
                current.append("'")
            } else {
                flush(&words, &ends, &current, at: offset)
            }
            offset += 1
        }
        flush(&words, &ends, &current, at: offset)
    }

    internal static func isIdeograph(_ character: Character) -> Bool {
        character.unicodeScalars.first?.properties.isIdeographic == true
    }

    internal static func isIdeograph(_ word: String) -> Bool {
        word.first.map(isIdeograph) == true
    }
}

extension DesktopHearing {
    /// How long silence must last before the utterance is treated as over. A pause the user makes inside
    /// an instruction is not a mistake to guard against here: speech that resumes before the transcript
    /// continues the same utterance.
    public var silenceNeeded: Duration { .milliseconds(450) }
}
