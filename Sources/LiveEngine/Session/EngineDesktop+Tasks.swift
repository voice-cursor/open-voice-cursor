import AppKit
import LiveExecution
import os

extension EngineDesktop {
    internal func remember(_ outcome: String) {
        let exchange = ([request] + (understood.map { ["task: " + $0] } ?? []) + receipts + [outcome])
            .joined(separator: "\n")
        memory.remember(exchange, at: timeline.history.snapshot(frame: nil).nowMs)
    }

    /// Keep a picture of the screen now and then for the session's history.
    internal func sample() {
        guard .now >= nextCapture, let view = try? EngineDesktopInput(window) else { return }
        nextCapture = .now + .milliseconds(400)
        memory.record(view, timeline: timeline)
    }

    /// Where the pointer is on the picture, when it is on the display the picture shows.
    private func pointer(on view: EngineDesktopInput) -> [Int]? {
        let bounds = window.bounds
        guard let size = view.picture?.scene?.size,
              let point = CGEvent(source: nil)?.location, bounds.contains(point), !bounds.isEmpty else { return nil }
        let pixelX = Int((point.x - bounds.minX) * size.width / bounds.width)
        let pixelY = Int((point.y - bounds.minY) * size.height / bounds.height)
        guard pixelX >= 0, pixelY >= 0, Double(pixelX) < size.width, Double(pixelY) < size.height else { return nil }
        return [pixelX, pixelY]
    }

    /// What the model reads besides the picture. Task notes come with every message.
    internal func context(for view: EngineDesktopInput, continuingFrom offset: Int? = nil)
        -> EngineDesktopRequest.Context {
        let size = view.picture?.scene?.size ?? .zero
        // A session started over gets the latest results of the task; one that continues has the rest.
        let recent = offset.map { Array(receipts.dropFirst($0)) } ?? Array(receipts.suffix(300))
        var context = EngineDesktopRequest.Context(
            request: "", prior: offset == nil ? memory.recent : [], results: recent, notes: notes,
            width: Int(size.width), height: Int(size.height), previousFragment: previousFragment,
            preferences: preferences
        )
        context.languages = settings.languages
        context.saveFolder = settings.saveFolder
        if settings.codingAgents { context.reminders = reminders }
        context.held = held.summary
        context.pointer = pointer(on: view)
        context.focus = view.focusDescription
        context.selection = view.selectedText
        context.frameTime = view.picture.map { EngineClock.seconds($0.displayTime) }
        context.roundTrip = roundTrip
        context.paused = goals.queued.map(\.instruction)
        context.recall = memory.index.map { $0.latest.map(\.id) } ?? []
        return context
    }

    internal var taskID: UUID { goals.current?.id ?? draftID }

    internal func openGoal(_ text: String) {
        if goals.current == nil {
            goals.begin(text, id: draftID)
            receipts = []
            recovery = DesktopRecovery()
            draftID = UUID()
        } else {
            goals.revise(text)
        }
    }

    internal func pauseGoal() {
        guard goals.current != nil else { return }
        let incomplete = recovery.isUncertain || recovery.needsInspection
        goals.pause(receipts: receipts, uncertain: incomplete)
    }

    internal func resumeGoal(_ id: UUID) -> String? {
        guard let goal = goals.resume(id: id) else { return nil }
        // Resume starts a new submission. Never rehydrate previous coordinates or command IDs.
        checkpoint = goal
        return goal.instruction
    }

    internal func restoreCheckpoint() {
        guard let saved = checkpoint, saved.id == taskID else { return }
        checkpoint = nil
        receipts.append(contentsOf: saved.receipts)
        receipts.append("The task was paused and is resumed now; the screen may have changed meanwhile.")
        if saved.uncertain {
            receipts.append("The input under way when the task was paused may or may not have landed.")
        }
    }

    internal func abandonGoal() {
        goals.cancel()
        checkpoint = nil
    }

    /// The user moved the pointer, clicked or typed while a task runs.
    internal func userStepped() {
        let note = "Blocked or interrupted by user input. The rest of the affected reply was skipped. "
            + "All held keys, modifiers, and mouse buttons were released."
        if receipts.last != note { receipts.append(note) }
        userInputAt = .now
        // On the clock of the pictures, so that a reply asked before this input, still on its way, is not carried out.
        lane.userActed(at: mach_absolute_time())
        held.releaseAll()
        submission?.close(EngineSubmission.Failure.changedScene)
    }

    internal func interruptWork() {
        held.releaseAll()
        submission?.close()
        submission = nil
        lane.invalidate()
    }

}
