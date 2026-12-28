import Foundation
import Darwin
import LiveExecution

/// A bounded ledger for one shared display. No command arguments, audio or screenshots are retained here.
@MainActor
internal final class EngineEventHistory {
    nonisolated internal struct Snapshot: Encodable, Sendable {
        internal let nowMs: UInt64
        internal let capturedMs: UInt64?
        internal let commands: [Command]
    }

    nonisolated internal enum State: String, Encodable, Sendable {
        case received, attempted, posted, refused, interrupted, processed
    }

    nonisolated internal struct Command: Encodable, Sendable {

        internal let sequence: UInt64
        internal let task: UUID
        internal let revision: Int
        internal let submission: UUID
        internal let kind: String
        internal let capturedMs: UInt64?
        internal let startedMs: UInt64
        internal var textID: Int?
        internal var sentBytes: Int?
        internal var state = State.received
        internal var postedMs: UInt64?
    }

    private let origin = mach_absolute_time()
    private let scale: Double = {
        var ratio = mach_timebase_info_data_t()
        mach_timebase_info(&ratio)
        return Double(ratio.numer) / Double(ratio.denom) / 1_000_000
    }()
    private var sequence: UInt64 = 0
    private var events = [Command]()
    private var now: UInt64 { milliseconds(mach_absolute_time()) }

    nonisolated deinit {}

    private func milliseconds(_ stamp: UInt64) -> UInt64 {
        stamp > origin ? UInt64(Double(stamp - origin) * scale) : 0
    }

    internal func snapshot(frame: UInt64?) -> Snapshot {
        Snapshot(nowMs: now, capturedMs: frame.map(milliseconds), commands: events)
    }

    internal struct Source {
        internal let ticket: DesktopSchedule.Ticket
        internal let revision: Int
        internal let frame: UInt64?
    }

    internal func begin(_ step: DesktopStep, source: Source) -> UInt64 {
        sequence &+= 1
        // Retain complete batches while they run. Keep the preceding batch as context across a replan.
        if let latest = events.last, latest.submission != source.ticket.submission {
            events.removeAll { $0.submission != latest.submission }
        }
        events.append(Command(sequence: sequence, task: source.ticket.task, revision: source.revision,
                              submission: source.ticket.submission, kind: step.name,
                              capturedMs: source.frame.map(milliseconds), startedMs: now))
        switch step {
        case .begin(let id), .delta(let id, _), .ready(let id), .cancelled(let id):
            events[events.count - 1].textID = id
        default: break
        }
        return sequence
    }

    internal func written(totalBytes: Int) {
        guard let last = events.indices.last, events[last].textID != nil else { return }
        events[last].sentBytes = totalBytes
    }

    internal func attempt() { mark(.attempted) }
    internal func refuse() { mark(.refused) }

    private func mark(_ state: State) {
        guard let last = events.indices.last else { return }
        events[last].state = state
    }

    internal func posted(_ stamp: UInt64) {
        guard let last = events.indices.last else { return }
        events[last].state = .posted
        events[last].postedMs = milliseconds(stamp)
    }

    internal func finish(_ id: UInt64, interrupted: Bool) {
        guard let event = events.last, event.sequence == id, event.state == .received else { return }
        mark(interrupted ? .interrupted : .processed)
    }

    internal func clear() {
        events.removeAll()
    }
}
