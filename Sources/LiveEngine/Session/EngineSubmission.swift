import Foundation
import LiveExecution
import os

/// One in-flight model response. The socket can keep reading while a native action settles.
@MainActor
internal final class EngineSubmission {
    internal enum Failure: Error {
        case changedScene
        /// No picture could be read for several seconds.
        case unreadable
    }
    private let ticket: DesktopSchedule.Ticket
    private let lane: EngineCommandQueue
    private let turn: UUID
    private weak var desktop: EngineDesktop?
    private var batch: EngineDesktop.Batch
    private var reader: Task<Void, Never>?
    private let result = AsyncThrowingStream<String, Error>.makeStream()
    private var finished = false
    private var receivingText: Int?

    internal init(desktop: EngineDesktop, batch: EngineDesktop.Batch, token: UUID) {
        self.desktop = desktop
        self.batch = batch
        turn = token
        lane = desktop.lane
        ticket = lane.bind(desktop.taskID, view: batch.view)
    }

    nonisolated deinit {}

    internal func consume(_ source: EngineDesktopSocket.Responses) async throws -> (EngineDesktop.Batch, String) {
        defer { close() }
        reader = Task { [weak self] in
            do {
                for try await output in source {
                    guard let self, !Task.isCancelled else { return }
                    guard self.lane.owns(self.ticket) else {
                        // The input lane went to someone else. Whoever waits for this reply must hear of
                        // it, or the loop would wait for a completion that can no longer be delivered.
                        EngineTrace.record("lane", ["at": "reader"])
                        self.close(Failure.changedScene)
                        return
                    }
                    if case .command(let step) = output, self.desktop != nil, !self.batch.closed {
                        if self.withdrawsTyping(step) {
                            self.close(EngineInputFailure.inputUnavailable)
                            return
                        }
                    }
                    self.enqueue(output)
                    if case .completed = output { return }
                }
                self?.endInOrder(EngineProvider.Failure.malformed)
            } catch {
                self?.endInOrder(error)
            }
        }
        for try await identifier in result.stream {
            try Task.checkCancellation()
            return (batch, identifier)
        }
        throw CancellationError()
    }

    private func enqueue(_ output: EngineDesktopSocket.Output) {
        let received = ContinuousClock.now
        lane.enqueue(ticket, output: output) { [weak self] in
            if case .command(let step) = output {
                self?.desktop?.live.metrics.duration("queue_" + step.name, since: received)
            }
            await self?.execute(output)
        }
    }

    // A withdrawal preempts queued fragments; it must not sit behind the text it cancels.
    private func withdrawsTyping(_ step: DesktopStep) -> Bool {
        switch step {
        case .begin(let id) where receivingText == nil: receivingText = id
        case .ready(let id) where receivingText == id: receivingText = nil
        case .cancelled(let id): return receivingText == id
        default: break
        }
        return false
    }

    private func endInOrder(_ error: Error) {
        // Keep wire ordering even if the network fails after a text fragment was received.
        lane.enqueue(ticket) { [weak self] in self?.close(error) }
    }

    internal func close(_ error: Error = CancellationError()) {
        guard !finished else { return }
        finished = true
        reader?.cancel()
        reader = nil
        if lane.owns(ticket) { lane.invalidate() }
        result.continuation.finish(throwing: error)
    }

    private func execute(_ output: EngineDesktopSocket.Output) async {
        guard let desktop, !finished else { return }
        do {
            try desktop.validate(turn)
            guard desktop.taskID == ticket.task, lane.owns(ticket) else { throw CancellationError() }
            switch output {
            case .command(let step):
                if step.isInput, !lane.isCurrent(ticket) {
                    // The user clicked, scrolled or typed after the picture this reply was written for, perhaps while
                    // the request was on its way. Nothing of it goes out; the task goes on from a new picture.
                    EngineTrace.record("did", ["step": step.name, "sent": "no", "stale": "user"])
                    desktop.receipts.append("\(String(step.line.prefix(240))) not sent: the user clicked, scrolled or "
                                            + "typed after the picture it was based on. The rest of that reply was skipped.")
                    throw EngineInputFailure.userActive
                }
                // Don't hold an inout access across suspension while new observations arrive.
                var next = batch
                let history = desktop.timeline.history
                let source = EngineEventHistory.Source(ticket: ticket, revision: desktop.goals.current?.revision ?? 0,
                                                      frame: batch.view.picture?.displayTime)
                let sequence = history.begin(step, source: source)
                var interrupted = true
                defer { history.finish(sequence, interrupted: interrupted) }
                let round = desktop.plans.current, told = desktop.receipts.count
                EngineTrace.record("do", ["id": round, "step": String(describing: step), "line": step.line])
                try await desktop.consume(step, batch: &next, token: turn)
                interrupted = false
                EngineTrace.record("did", ["id": round, "step": step.name,
                                           "sent": next.skipped || next.refused ? "no" : "yes",
                                           "receipt": desktop.receipts.dropFirst(told).joined(separator: "\n")])
                try desktop.validate(turn)
                batch = next
                let sent = !next.skipped && !next.refused
                desktop.plans.acknowledge(sent: sent, closed: next.closed, finished: next.finished)
            case .completed(let identifier):
                EngineTrace.record("did", ["step": "reply end"])
                guard !batch.typing.active else { throw EngineProvider.Failure.malformed }
                result.continuation.yield(identifier)
                result.continuation.finish()
            }
        } catch {
            EngineTrace.record("did", ["error": String(String(describing: error).prefix(80))])
            close(error)
        }
    }
}

extension EngineDesktop {
    internal func consume(_ step: DesktopStep, batch: inout Batch, token: UUID) async throws {
        try validate(token)
        guard batch.accepts(step, instruction: request) else {
            if batch.closed, !batch.finished { noteSkipped(step, batch: &batch) }
            return
        }
        if !batch.typing.active, !batch.posted, !batch.view.isCurrent(on: window) {
            // The picture moved to another display: these coordinates were for the old one.
            EngineTrace.record("scene", ["at": "consume"])
            throw EngineSubmission.Failure.changedScene
        }
        guard try await admit(step, batch: &batch, token: token) else { return }
        try validate(token)
        if try await handleEvent(step, batch: &batch, token: token) { return }
        try await executePhysical(step.physical, batch: &batch, token: token)
        if batch.finished { batch.closed = true }
        // What these return can only be seen in the next message. The next picture comes when
        // the reply ends, so the reply ends here and the rest, written without it,
        // is not carried out.
        if step.closesReply {
            batch.closed = true
            batch.closedBy = step.line
        }
    }

    /// The model goes on writing after a command whose result only the next message brings.
    /// Without that picture what it writes there is a guess, often that
    /// the task failed. It is told plainly that none of it happened and that a task it ended there is still open.
    private func noteSkipped(_ step: DesktopStep, batch: inout Batch) {
        if !batch.skipNoted {
            batch.skipNoted = true
            receipts.append("What you wrote after \(batch.closedBy ?? "that") was written before this picture existed "
                            + "and was not carried out.")
        }
        if EnginePlans.ends(step) {
            receipts.append("\(String(step.line.prefix(160))) was not carried out, so the task is still open.")
        }
    }
}

extension DesktopStep {
    /// Its result comes only with the next message, so the reply is over with it.
    nonisolated internal var closesReply: Bool {
        switch self {
        case .observe, .inspect, .page, .apps, .agent, .recall, .historyPage: return true
        default: return false
        }
    }
}
