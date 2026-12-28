import Foundation

/// Versioned ownership of the one native input lane, independent of transport stream IDs.
public struct DesktopSchedule: Sendable {
    /// An immutable binding between one logical goal, one response and its source picture.
    public struct Ticket: Sendable, Equatable {
        /// Stable identity across replans and explicit resume.
        public let task: UUID
        /// Unique even for two responses to identical words on the same picture.
        public let submission: UUID
        /// Monotonic capture time, absent when no application is visible.
        public let frame: UInt64?
    }

    /// The only submission that may enqueue or claim new commands.
    public private(set) var current: Ticket?
    private var executing: Ticket?

    /// Start without permission to post any input.
    public init() {}

    /// A new response or a changed instruction revokes all earlier, unstarted commands.
    @discardableResult
    public mutating func bind(task: UUID, frame: UInt64?) -> Ticket {
        let ticket = Ticket(task: task, submission: UUID(), frame: frame)
        current = ticket
        return ticket
    }

    /// Call only on a verified scene change. Never supersede an input halfway through its dispatch.
    public mutating func replaceIfNewer(_ frame: UInt64) -> Bool {
        guard let current, executing == nil, current.frame.map({ frame > $0 }) ?? true else { return false }
        invalidate()
        return true
    }

    /// Old work can finish unwinding, but it cannot post again.
    public mutating func invalidate() { current = nil }

    /// Acquire exactly one execution slot, including for speculative pointer moves.
    public mutating func claim(_ ticket: Ticket) -> Bool {
        guard current == ticket, executing == nil else { return false }
        executing = ticket
        return true
    }

    /// A delayed completion cannot free a different submission's slot.
    public mutating func release(_ ticket: Ticket) {
        if executing == ticket { executing = nil }
    }
}
