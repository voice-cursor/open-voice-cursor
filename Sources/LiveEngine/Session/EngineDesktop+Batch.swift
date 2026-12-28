import LiveExecution
import Foundation
import Providers
import Darwin
import os

extension EngineDesktop {
    internal struct DispatchReceipt {
        internal let result: LiveDispatch
        internal let receipt: String
    }

    internal func dispatchInput(_ step: DesktopStep, view: EngineDesktopInput) async throws
        -> DispatchReceipt {
        let result: LiveDispatch
        let reason: String
        do {
            keyboard.modifiers = modifiers
            result = try await view.perform(step, on: window, using: keyboard)
            reason = result == .refused ? "" : result.rawValue
        } catch let failure as EngineInputFailure {
            // The user's own hands hold the task; it goes on when they are still.
            if failure == .userActive { throw failure }
            result = .refused
            reason = failure.reason
        } catch let refusal as EngineRefusal {
            result = .refused
            reason = refusal.description
        }
        let event = "action=\(step.name) status=\(result.rawValue) reason=\(reason)"
        EngineLog.log.notice("Desktop input \(event, privacy: .public)")
        EngineTrace.record("input", ["step": String(describing: step), "result": event])
        // The model reads this back as its own history: the command as it wrote it, and whether the host
        // delivered it.
        let sent = String(step.line.prefix(240))
        let receipt: String
        switch result {
        case .posted: receipt = "\(sent) sent"
        case .uncertain: receipt = "\(sent) was interrupted; part of it may have been delivered"
        default: receipt = reason.isEmpty ? "\(sent) not sent" : "\(sent) not sent: \(reason)"
        }
        return DispatchReceipt(result: result, receipt: receipt)
    }

    internal func post(_ step: DesktopStep, batch: inout Batch, token: UUID) async throws {
        EngineTrace.record("stage", ["at": "post", "step": step.name])
        try await lane.pace()
        try validate(token)
        try await awaitStillPointer(before: step, token: token)
        if let words = batch.sequenceWords, !words.utf8.elementsEqual(request.utf8) {
            throw CancellationError()
        }
        try await settleBefore(step, batch: &batch, token: token)
        EngineTrace.record("stage", ["at": "ready", "step": step.name])
        let index = receipts.count
        receipts.append("\(step.line) pending")
        timeline.history.attempt()
        recovery.beginInput()
        let started = ContinuousClock.now
        let dispatch = try await deliver(step, view: batch.view, index: index)
        live.metrics.duration("native_" + step.name, since: started)
        try validate(token)
        guard resolve(dispatch, step: step, index: index, batch: &batch) else { return }
        markPosted(step, in: &batch)
        inputs += 1
        if let receipt = try await refreshAfterInput(step, batch: &batch, token: token) {
            receipts[index] += "; " + receipt
        }
        if case .pointer(.move, _) = step { noteDisplayChange(batch: &batch) }
        if case .glide = step { noteDisplayChange(batch: &batch) }
    }

    private func settleBefore(_ step: DesktopStep, batch: inout Batch, token: UUID) async throws {
        if batch.posted, !step.usesCoordinates {
            // The model sees the screen only between replies. The input
            // before this one may still be taking effect: an application coming to the front, a menu closing,
            // a field opening for a rename. Wait for the screen to be readable again, and for text until a
            // field has the keyboard, then go on wherever the keyboard is.
            let deadline = ContinuousClock.now + .milliseconds(700)
            var typing = false
            if case .write = step { typing = true }
            while ContinuousClock.now < deadline {
                if let fresh = try? EngineDesktopInput(window), fresh.isCurrent(on: window) {
                    batch.view = fresh
                    if !typing { break }
                    if let field = fresh.focus, EngineKeyboard.editable(field) { break }
                }
                try await Task.sleep(for: .milliseconds(40))
            }
            try validate(token)
        }
    }

    /// A click or the start of a drag waits until the user's pointer has been
    /// still for half a second.
    internal func awaitStillPointer(before step: DesktopStep, token: UUID) async throws {
        switch step {
        case .pointer(.click, _), .pointer(.double, _), .pointer(.context, _), .pointer(.select, _), .drag, .anchor,
             .button: break
        default: return
        }
        while let moved = pointerMovedAt, moved.duration(to: .now) < .milliseconds(500) {
            try await Task.sleep(for: .milliseconds(50))
            try validate(token)
        }
    }

    private func deliver(_ step: DesktopStep, view: EngineDesktopInput, index: Int) async throws
        -> DispatchReceipt {
        do {
            return try await dispatchInput(step, view: view)
        } catch {
            // Nothing was delivered when the user's hands were in the way. Anything else is unknown.
            if let failure = error as? EngineInputFailure, failure == .userActive {
                recovery.resolve(.refused, action: step)
                receipts[index] = "\(step.line) not sent: blocked or interrupted by user input"
            } else {
                receipts[index] = "\(step.line) may not have been sent"
            }
            throw error
        }
    }

    /// What became of the input, for the model and for recovery. False when it was not sent.
    private func resolve(_ dispatch: DispatchReceipt, step: DesktopStep, index: Int, batch: inout Batch)
        -> Bool {
        let result = dispatch.result
        if result == .posted { recordEarlyInput(step) }
        recovery.resolve(result, action: step)
        if result == .refused || result == .applicationUnavailable { timeline.history.refuse() }
        receipts[index] = dispatch.receipt
        guard result == .posted else {
            // Not sent, or cut short: the model has the receipt and gets a new picture.
            if result == .uncertain { recovery.acknowledge() }
            batch.refused = true
            batch.closed = true
            return false
        }
        return true
    }

    private func markPosted(_ step: DesktopStep, in batch: inout Batch) {
        lastProgress = .now
        batch.posted = true
        batch.settled = false
        let stamp = mach_absolute_time()
        lastPost = stamp
        timeline.history.posted(stamp)
        live.issued(step)
        if case .pointer(.click, _) = step { clicks += 1 }
    }

    internal func dispatch(_ step: DesktopStep, batch: inout Batch, token: UUID) async throws {
        if case .apps = step {
            receipts.append(runningApplications())
            return
        }
        switch step {
        case .keys(let keys):
            try await postSequence(keys, batch: &batch, token: token)
            return
        default: break
        }
        try await post(step, batch: &batch, token: token)
    }

    /// The keys of one sequence go out one after another, wherever the keyboard is.
    private func postSequence(_ keys: [String], batch: inout Batch, token: UUID) async throws {
        batch.sequenceWords = request
        defer { batch.sequenceWords = nil }
        for chord in keys {
            try await post(.key(chord), batch: &batch, token: token)
            guard !batch.closed, !batch.refused else { return }
        }
    }

    internal func finish(_ batch: inout Batch) {
        // A model stop is terminal. A small UI change outside the click patch is not a failed dispatch.
        let outcome = recovery.completion
        batch.finished = true
        answer = nil
        EngineLog.log.notice("Desktop completion status=\(outcome.rawValue, privacy: .public)")
    }

    /// What the model says at the end is said, whatever else its reply did.
    internal func acceptAnswer(_ text: String, batch: inout Batch) {
        answer = text
        batch.finished = true
    }

    internal static let maxPushbacks = 2

    /// The model gives up on a hard task early, also when it has seen only one way fail. It is sent back to try
    /// another one, thinking one step harder from then on. False when it has been sent back often enough.
    internal func sentBack() -> Bool {
        guard pushbacks < Self.maxPushbacks else { return false }
        pushbacks += 1
        EngineTrace.record("pushback", ["count": "\(pushbacks)", "effort": effort])
        receipts.append((pushbacks == Self.maxPushbacks ? "This is the last chance. " : "") + Self.goOn)
        return true
    }

    internal static let goOn = "You wrote unfinished, but the user still wants all of it done, and there is time. Try a "
        + "clearly different way: another setting, another tool or app, the menu bar, a keyboard shortcut or Terminal, or do "
        + "it step by step where one step was not enough. If only the user can do what is left, such as giving a password or "
        + "a permission, ask them. Write unfinished again only when no different way is left."

    /// The user's setting, one step higher for each time the model was sent back.
    internal var effort: String {
        Self.effort(settings.effort, raised: pushbacks, within: ModelChoice.efforts(for: settings.model, of: provider.service))
    }

    internal static func effort(_ chosen: String, raised steps: Int, within offered: [ReasoningEffort]) -> String {
        guard steps > 0, chosen != ReasoningEffort.automatic.rawValue,
              let index = offered.firstIndex(where: { $0.rawValue == chosen }) else { return chosen }
        return offered[min(index + steps, offered.count - 1)].rawValue
    }

    internal struct Batch {
        internal var view: EngineDesktopInput
        internal var motion: DesktopStep?
        internal var typing = DesktopTyping()
        internal var emitted = ""
        internal var proposedText = ""
        internal var lease: EngineDesktopInput?
        internal var sequenceWords: String?
        internal var posted = false
        internal var settled = false
        internal var closed = false
        /// The command that ended the reply, as the model wrote it.
        internal var closedBy: String?
        internal var skipped = false
        internal var skipNoted = false
        internal var refused = false
        internal var finished = false
        internal var requiresNewCoordinates = false

        internal mutating func accepts(_ step: DesktopStep, instruction: String) -> Bool {
            guard !finished else { skipped = true; return false }
            if closed { skipped = true }
            return !closed
        }
    }
}
