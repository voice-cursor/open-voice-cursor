import Foundation
import LiveExecution

/// One physical lane per sharing session. Cancelling a job never frees the lane until it unwinds.
@MainActor
internal final class EngineCommandQueue {
    internal typealias Ticket = DesktopSchedule.Ticket
    internal typealias Operation = @MainActor () async -> Void

    private enum Kind: CaseIterable { case action, write, typing, deferred, barrier }

    private struct Entry {
        internal let number: UInt64
        internal let ticket: Ticket
        internal let operation: Operation
    }

    private var schedule = DesktopSchedule()
    private var pending: [Kind: [Entry]] = [:]
    private var sequence: UInt64 = 0
    private var delaying: Ticket?
    internal var interval: Swift.Duration = .milliseconds(90)
    private var lastInput: ContinuousClock.Instant?

    internal func pace() async throws {
        if let lastInput, interval > .zero {
            try await Task.sleep(until: lastInput + interval, clock: .continuous)
        }
        try Task.checkCancellation()
        lastInput = .now
    }
    private var worker: Task<Void, Never>?

    nonisolated deinit {}

    internal func bind(_ task: UUID, view: EngineDesktopInput) -> Ticket {
        invalidate()
        return schedule.bind(task: task, frame: view.picture?.displayTime, seen: view.seenAt)
    }

    internal func owns(_ ticket: Ticket) -> Bool { schedule.current == ticket }

    /// The user's own click, scroll or key, at a time on the clock of the pictures.
    internal func userActed(at time: UInt64) { schedule.userActed(at: time) }

    /// False when the user's own input came after the picture the ticket's reply was written for.
    internal func isCurrent(_ ticket: Ticket) -> Bool { schedule.isCurrent(ticket) }

    /// Where the lane stands, for the trace when the loop stops moving.
    internal var state: String {
        "busy=\(worker != nil) queued=\(pending.values.reduce(0) { $0 + $1.count }) bound=\(schedule.current != nil)"
    }

    internal func enqueue(_ ticket: Ticket, output: EngineDesktopSocket.Output? = nil,
                          operation: @escaping Operation) {
        guard owns(ticket) else { return }
        let kind: Kind
        switch output {
        case .command(.write): kind = .write
        case .command(.begin), .command(.delta), .command(.ready), .command(.cancelled): kind = .typing
        case .command(.sleep), .command(.wait): kind = .deferred
        case .command: kind = .action
        default: kind = .barrier
        }
        sequence += 1
        pending[kind, default: []].append(Entry(number: sequence, ticket: ticket, operation: operation))
        drain()
    }

    internal func invalidate() {
        schedule.invalidate()
        pending.removeAll()
        worker?.cancel()
    }

    internal func expire(_ ticket: Ticket, at frame: UInt64) -> Bool {
        guard owns(ticket) else { return false }
        // A wait has no physical side effect. A fresh view can interrupt it without waiting out the timer.
        if delaying == ticket, ticket.frame.map({ frame > $0 }) ?? true {
            invalidate()
            return true
        }
        guard schedule.replaceIfNewer(frame) else { return false }
        pending.removeAll()
        return true
    }

    private func drain() {
        // A completion or transport failure must never overtake a partial write.
        guard worker == nil else { return }
        let heads = Kind.allCases.compactMap { kind in pending[kind]?.first.map { (kind, $0.number) } }
        guard let kind = heads.min(by: { $0.1 < $1.1 })?.0,
              let next = pending[kind]?.removeFirst() else { return }
        guard schedule.claim(next.ticket) else { return }
        if kind == .deferred { delaying = next.ticket }
        worker = Task { [weak self] in
            if self?.owns(next.ticket) == true, !Task.isCancelled { await next.operation() }
            self?.complete(next.ticket)
        }
    }

    private func complete(_ ticket: Ticket) {
        if delaying == ticket { delaying = nil }
        schedule.release(ticket)
        worker = nil
        drain()
    }
}
