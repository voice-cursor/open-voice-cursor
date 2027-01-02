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
        /// When the host read that picture for the request, on the same clock. The screen may have looked the same
        /// for long before, so this and not the capture time tells whether the user acted after the model's look.
        public let seen: UInt64?
    }

    /// The only submission that may enqueue or claim new commands.
    public private(set) var current: Ticket?
    private var executing: Ticket?
    /// When the user last clicked, scrolled or pressed a key themselves, on the clock of the pictures.
    public private(set) var userInput: UInt64?

    /// Start without permission to post any input.
    public init() {}

    /// A new response or a changed instruction revokes all earlier, unstarted commands.
    @discardableResult
    public mutating func bind(task: UUID, frame: UInt64?, seen: UInt64? = nil) -> Ticket {
        let ticket = Ticket(task: task, submission: UUID(), frame: frame, seen: seen)
        current = ticket
        return ticket
    }

    /// Call only on a verified scene change. Never supersede an input halfway through its dispatch.
    public mutating func replaceIfNewer(_ frame: UInt64) -> Bool {
        guard let current, executing == nil, current.frame.map({ frame > $0 }) ?? true else { return false }
        invalidate()
        return true
    }

    /// The user's own click, scroll or key. Times arrive in any order; the latest counts.
    public mutating func userActed(at time: UInt64) {
        userInput = max(userInput ?? 0, time)
    }

    /// Whether input planned on the ticket's picture may still go out: not when the user's own input came after the
    /// picture was read, since the reply was written for a screen the user has since changed. A reply with no
    /// picture is left alone.
    public func isCurrent(_ ticket: Ticket) -> Bool {
        guard let userInput, let seen = ticket.seen else { return true }
        return seen > userInput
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
