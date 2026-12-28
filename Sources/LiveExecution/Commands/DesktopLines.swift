import Foundation

/// Reads commands out of a stream of text, one on each line, and hands each over as soon as its line is whole.
public struct DesktopLines: Sendable {
    private var buffer = ""
    private var remainingBytes = DesktopReply.maximumResponseBytes
    private var unread: [String] = []
    private var isThinking = false
    /// The lines of a tool call that has begun.
    private var call: String?
    /// Some models put a code fence around the commands or think aloud between <think> marks. Neither is a command.
    private let skipsWrapping: Bool

    public init(skipsWrapping: Bool = false) { self.skipsWrapping = skipsWrapping }

    /// Nothing is left that has not been read as a whole line.
    public var isEmpty: Bool { buffer.isEmpty }

    /// Takes bytes off what a reply may hold in memory. False when they do not fit.
    public mutating func spend(_ bytes: Int) -> Bool {
        guard bytes <= remainingBytes else { return false }
        remainingBytes -= bytes
        return true
    }

    /// Lines the host could not read, handed over once.
    public mutating func takeUnread() -> [String] {
        defer { unread = [] }
        return unread
    }

    public mutating func read(_ text: String) throws -> [DesktopStep] {
        buffer.append(text)
        guard buffer.utf8.count <= DesktopReply.maximumResponseBytes else { throw DesktopReply.Failure.invalid }
        var steps: [DesktopStep] = []
        while let end = buffer.firstIndex(where: \.isNewline) {
            var line = buffer[..<end].trimmingCharacters(in: .whitespaces)
            buffer.removeSubrange(...end)
            if skipsWrapping { line = unwrapped(line) }
            if skipsWrapping, call != nil || line.contains("<tool_call>") {
                let whole = [call, line].compactMap { $0 }.joined(separator: "\n")
                guard whole.utf8.count <= DesktopReply.maximumCommandBytes else { throw DesktopReply.Failure.invalid }
                guard whole.contains("</tool_call>") else {
                    call = whole
                    continue
                }
                call = nil
                line = whole
            }
            if line.isEmpty { continue }
            guard line.utf8.count <= DesktopReply.maximumCommandBytes, spend(line.utf8.count + 256) else { throw DesktopReply.Failure.invalid }
            // One line the host cannot read does not void the reply: it is set aside, nothing is sent for
            // it, and the model is told.
            if let step = try? JSONDecoder().decode(DesktopStep.self, from: Data(line.utf8)) {
                steps.append(step)
            } else if skipsWrapping, let step = translated(line) {
                steps.append(step)
            } else if skipsWrapping, let several = DesktopToolCall.several(line) {
                steps += several
            } else {
                unread.append(String(line.prefix(300)))
            }
        }
        return steps
    }

    /// A line that holds exactly one tool call and nothing else, or a command with brackets around its point.
    private func translated(_ line: String) -> DesktopStep? {
        guard line.hasPrefix("<tool_call>") else { return DesktopToolCall.flat(line) }
        guard line.hasSuffix("</tool_call>"), line.components(separatedBy: "<tool_call>").count == 2 else { return nil }
        return DesktopToolCall.step(in: String(line.dropFirst("<tool_call>".count).dropLast("</tool_call>".count)))
    }

    private mutating func unwrapped(_ line: String) -> String {
        if isThinking || line.hasPrefix("<think>") {
            guard let end = line.range(of: "</think>") else {
                isThinking = true
                return ""
            }
            isThinking = false
            return line[end.upperBound...].trimmingCharacters(in: .whitespaces)
        }
        return line.hasPrefix("```") ? "" : line
    }
}
