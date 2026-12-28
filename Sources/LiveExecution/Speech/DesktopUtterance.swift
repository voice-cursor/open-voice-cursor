import Foundation

/// What the user has said for the task in hand, as the recognizer delivers it. A pause inside an instruction
/// and a further instruction spoken while the task runs both continue it on a new line: what the later
/// words mean for the earlier ones is the model's to read.
public struct DesktopUtterance: Sendable {
    /// The words heard so far.
    public private(set) var hearing = DesktopHearing()
    /// Whole instructions said earlier in this task.
    private var said: String?
    private var resumed: Int?

    /// Nothing heard yet.
    public init() {}

    /// A typed instruction: whole and final.
    public init(typed text: String) { hearing.finish(text) }

    /// A revised decode of the instruction being spoken, pauses included: the recognizer delivers all of it
    /// each time. It follows the whole instructions said before it, on a new line.
    public mutating func decode(_ heard: String) {
        guard !hearing.confirmed else { return }
        hearing.decode(joined(heard))
    }

    /// The endpoint detector closed the utterance. Returns false when that cannot be the end: nothing
    /// was heard, or the user spoke on and none of those words has arrived yet.
    public mutating func end() -> Bool {
        guard !hearing.ended, !hearing.words.isEmpty else { return false }
        if let resumed, hearing.words.count <= resumed { return false }
        hearing.finish()
        return true
    }

    /// Speech started again. Before the transcript, the pause was inside the instruction. After it, the
    /// user is saying something further while the task runs. Returns false when nothing was heard before.
    public mutating func resume() -> Bool {
        let whole = hearing.confirmed
        let text = hearing.text
        guard !hearing.words.isEmpty, hearing.resume() else { return false }
        if whole { said = text }
        resumed = hearing.words.count
        return true
    }

    /// The final transcript of the open instruction.
    public mutating func confirm(_ final: String) {
        hearing.finish(joined(final))
        resumed = nil
    }

    /// The recognizer found no words in the speech that reopened the utterance: it was a noise.
    public mutating func forget() {
        guard let resumed, !hearing.ended, hearing.words.count <= resumed else { return }
        hearing.finish(hearing.text)
        self.resumed = nil
    }

    /// One line per whole instruction. The instruction being spoken is one line however many pauses it has.
    private func joined(_ text: String) -> String {
        guard let said else { return text.replacingOccurrences(of: "\n", with: " ") }
        if text == said { return text }
        let open = text.hasPrefix(said + "\n") ? String(text.dropFirst(said.count + 1)) : text
        return said + "\n" + open.replacingOccurrences(of: "\n", with: " ")
    }
}
