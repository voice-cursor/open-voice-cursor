/// Bound the number of wire stream IDs per socket, independently of the number of utterances.
/// An abandoned response still owns its ID until its last event arrives.
public struct DesktopStreams: Sendable {
    /// The host must never send a second request on a busy or retired lane.
    public enum Failure: Error {
        /// An overlapping request tried to reuse its own active lane.
        case busy
        /// No idle lane remains. Reconnect before the next committed request.
        case exhausted
    }

    /// Speculative screen and speech work must yield capacity to task execution.
    public enum Purpose: Sendable {
        /// A selected action, continuation or required safety decision.
        case execution
        /// An optional request that can be dropped under contention.
        case prediction
    }

    /// Maximum distinct wire names per connection, including those retired after malformed replies.
    public static let capacity = 32

    private struct Lane: Sendable {
        internal let wire = ResponseBranch()
        internal var owner: ResponseBranch?
        internal var isBusy = false
        internal var purpose = Purpose.execution
    }

    private var lanes = (0..<Self.capacity).map { _ in Lane() }

    /// Allocate one pool per connection.
    public init() {}

    /// Preserve a continuing response chain when possible. Never steal a live stream.
    public mutating func acquire(for owner: ResponseBranch, purpose: Purpose = .execution) throws -> ResponseBranch {
        if purpose == .prediction {
            let occupied = lanes.filter { $0.isBusy && $0.purpose == .prediction }
            guard occupied.count < 3, lanes.lazy.filter({ !$0.isBusy }).prefix(3).count == 3 else {
                throw Failure.exhausted
            }
        }
        // A side request must not overwrite the last response on the just-completed
        // action stream. Rotate a small working set before borrowing spare capacity.
        let existing = lanes.firstIndex { $0.owner == owner }
        guard let index = existing ?? lanes.firstIndex(where: { !$0.isBusy }) else { throw Failure.exhausted }
        guard !lanes[index].isBusy else { throw Failure.busy }
        lanes[index].owner = owner
        lanes[index].purpose = purpose
        lanes[index].isBusy = true
        return lanes[index].wire
    }

    /// Only a validated response.completed releases an ID for another conversation.
    public mutating func complete(_ wire: ResponseBranch) {
        guard let index = lanes.firstIndex(where: { $0.wire == wire }) else { return }
        var finished = lanes.remove(at: index)
        finished.isBusy = false
        lanes.insert(finished, at: min(7, lanes.count))
    }

    /// A malformed or truncated stream may still have events in transit.
    public mutating func retire(_ wire: ResponseBranch) {
        lanes.removeAll { $0.wire == wire }
    }
}
