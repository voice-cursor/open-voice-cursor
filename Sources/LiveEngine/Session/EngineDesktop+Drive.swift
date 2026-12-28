import Darwin
import AppKit
import LiveExecution
import os

extension EngineDesktop {
    internal func drive(_ token: UUID) async throws {
        defer {
            if revision == token {
                live.reset()
                held.releaseAll()
                keyboard.clear()
                remember(answer ?? "done")
                running = false
                memory.forgetSelection()
            }
        }
        while true {
            do {
                try validate(token)
                if channel?.isOpen != true {
                    try await connect()
                }
                try validate(token)
                if try await generate(token) { return }
            } catch DesktopReply.Failure.tier where tier != nil {
                try validate(token)
                tier = nil
                plans.recovered()
            } catch {
                try await resume(after: error, token: token)
            }
        }
    }

    /// Something went wrong in a round. The task goes on unless recovery says to stop.
    private func resume(after error: Error, token: UUID) async throws {
        try Task.checkCancellation()
        guard revision == token, running else { throw CancellationError() }
        if usersHand(error) {
            try await awaitQuietHands(token)
            return
        }
        try recover(error)
        if Self.fault(error) == .scene {
            // The next round reads whatever the screen shows a moment from now.
            live.metrics.record(.scene)
            memory.forgetSelection()
            try await Task.sleep(for: .milliseconds(250))
        }
        if Self.fault(error) == .transport {
            // Give a dropped network a moment before the next connection.
            try await Task.sleep(for: .milliseconds(1500))
        }
    }

    private func usersHand(_ error: Error) -> Bool {
        if let failure = error as? EngineInputFailure, failure == .userActive { return true }
        if case EngineSubmission.Failure.changedScene = error { return userInputAt != nil }
        return false
    }

    /// The user is doing something themselves. That is neither a fault nor a reason to stop: nothing is
    /// sent while their hand is on the mouse or a key is down, and the task goes on from a new picture
    /// once they have been still for a moment.
    private func awaitQuietHands(_ token: UUID) async throws {
        EngineTrace.record("hold", ["for": "user"])
        let began = ContinuousClock.now
        var described = false
        while true {
            try Task.checkCancellation()
            guard revision == token, running else { throw CancellationError() }
            let still = userInputAt.map { $0.duration(to: .now) >= .milliseconds(700) } ?? true
            if still, EngineDesktopInput.handsOff { break }
            if !described, began.duration(to: .now) >= .seconds(3) {
                // A long hold says what is keeping it, so a trace can tell the user's hands from a stale state.
                described = true
                EngineTrace.record("hold_cause", [
                    "recent_input": "\(!still)", "buttons": "\(NSEvent.pressedMouseButtons)",
                    "flags": "\(NSEvent.modifierFlags.intersection(.deviceIndependentFlagsMask).rawValue)",
                    "own": "\(EngineHeldInput.own.rawValue)"
                ])
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        userInputAt = nil
        detail = nil
        answer = nil
        let note = "Earlier commands may already have taken effect. Use this picture to decide what to do next. "
            + "Do not repeat those actions blindly."
        if receipts.last != note { receipts.append(note) }
        recovery.acknowledge()
        plans.recovered()
    }

    private static func frontChanged(_ error: Error) -> Bool {
        if case EngineSubmission.Failure.changedScene = error { return true }
        return false
    }

    private func report(_ note: String) {
        if receipts.last != note { receipts.append(note) }
    }

    private func recover(_ error: Error) throws {
        let fault = Self.fault(error)
        let reason = (error as? EngineWindow.Failure)?.code ?? (error as? EngineInputFailure)?.rawValue
        let cause = reason ?? String(describing: type(of: error))
        EngineLog.log.notice("Desktop recovery cause=\(cause, privacy: .public)")
        EngineTrace.record("fault", ["cause": cause, "error": String(String(describing: error).prefix(200)),
                                    "receipts": receipts.suffix(4).joined(separator: " | ")])
        let decision = recovery.next(fault)
        let summary = "stage=\(fault.rawValue) next=\(decision.rawValue) steps=\(receipts.count)"
        EngineLog.log.notice("Desktop recovery \(summary, privacy: .public)")
        guard decision != .pause else { throw error }
        if fault == .transport { disconnect() }
        detail = nil
        plans.recovered()
        answer = nil
        // The model reads what happened as a fact and decides what to do about it.
        var notes = [String]()
        if recovery.isUncertain {
            notes.append("The input under way may or may not have been delivered.")
            recovery.acknowledge()
        }
        switch fault {
        case .response:
            notes.append("A reply could not be read. Inputs listed here as sent were sent; nothing else was. "
                         + "Start each command on its own line.")
        case .scene where error is EngineInputFailure:
            let reason = (error as? EngineInputFailure)?.reason ?? cause
            notes.append("An input was not sent: \(reason). The rest of that reply was skipped.")
        case .scene where Self.frontChanged(error):
            notes.append("Continue the unfinished tasks silently using the new picture. The display changed, and "
                         + "earlier actions may already have taken effect. Verify their effects before repeating "
                         + "an action and use only current coordinates.")
        case .scene where !(error is EngineSubmission.Failure):
            notes.append("The host could not carry on from the last picture: \(cause).")
        default: break
        }
        for note in notes where receipts.last != note { receipts.append(note) }
    }
}
