import Foundation

/// Groups ordered cloud finals that overlap the next voice onset. The recorder serializes finalization.
/// A missing segment invalidates every draft until the group is resolved.
public struct DesktopConversation: Sendable {
    /// Result of resolving the last segment in a group.
    public enum Resolution: Equatable, Sendable {
        /// All segments arrived in order.
        case submit(String)
        /// Silence with no pending words.
        case idle
        /// A correction may have been lost. Ask for a fresh instruction.
        case incomplete
    }

    private var pending: [String] = []
    private var missingSegment = false

    /// Start an empty group for one microphone session.
    public init() {}

    /// A newer utterance has already begun. Keep the older final only as context.
    /// Returns false if the group must be discarded because a segment is missing.
    @discardableResult
    public mutating func hold(_ final: String?) -> Bool {
        guard !missingSegment, pending.count < 8, let final,
              !final.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            missingSegment = true
            return false
        }
        pending.append(final)
        return true
    }

    /// Earlier overlapping audio for a model that receives the new burst independently.
    public var context: String? {
        guard !missingSegment, !pending.isEmpty else { return nil }
        return pending.joined(separator: "\n")
    }

    /// Temporary text for speculative work. This grants no input permission.
    public func preview(_ text: String) -> String {
        guard !missingSegment, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return "" }
        return (pending + [text]).joined(separator: "\n")
    }

    /// Consume the group once, including on a missing or empty final.
    public mutating func finish(_ final: String?) -> Resolution {
        defer { clear() }
        guard !missingSegment else { return .incomplete }
        guard let final, !final.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return pending.isEmpty ? .idle : .incomplete
        }
        return .submit(preview(final))
    }

    /// Takeover and hangup invalidate every deferred instruction.
    public mutating func clear() {
        pending.removeAll()
        missingSegment = false
    }
}
