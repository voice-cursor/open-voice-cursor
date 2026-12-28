import Foundation

/// Assemble ordered text deltas within one response. Keep one grapheme for the next combining scalar.
public struct DesktopTyping: Sendable {
    private var current: Int?
    private var seen = Set<Int>()
    private var tail = ""
    private var bytes = 0

    /// Begin a response with no outstanding editor lease.
    public init() {}

    /// Other actions must not interleave with an unfinished write.
    public var active: Bool { current != nil }

    /// Check a cancellation against the currently leased command.
    public func owns(_ id: Int) -> Bool { current == id }

    /// Claim a unique command ID in this response.
    public mutating func begin(_ id: Int) throws {
        guard !active, (0...65535).contains(id), seen.insert(id).inserted else { throw DesktopReply.Failure.invalid }
        current = id
        bytes = 0
    }

    /// Return only the new stable prefix, without repeating any earlier fragment.
    public mutating func append(_ value: String, id: Int) throws -> String {
        guard current == id, !value.isEmpty, bytes + value.utf8.count <= DesktopReply.maximumResponseBytes,
              value.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil else {
            throw DesktopReply.Failure.invalid
        }
        bytes += value.utf8.count
        let text = tail + value
        tail = String(text.suffix(1))
        return String(text.dropLast())
    }

    /// Release the final grapheme exactly once.
    public mutating func finish(_ id: Int) throws -> String {
        guard current == id, !tail.isEmpty else { throw DesktopReply.Failure.invalid }
        current = nil
        defer { tail = "" }
        return tail
    }
}
