import AppKit
import CodingAgents
import LiveExecution
import os

/// One session per sharing interval. A revision owns its socket reads and its authority to post input.
@MainActor
internal final class EngineDesktop {
    internal let lane = EngineCommandQueue()
    internal var submission: EngineSubmission?
    internal var draftID = UUID()
    internal var checkpoint: DesktopTask.Goal?
    internal var goals = DesktopTask() { didSet { onGoalsChanged(goals) } }
    /// The service will not go on, with the reason.
    internal var onRefused: @MainActor (String) -> Void = { _ in }
    internal var onGoalsChanged: @MainActor (DesktopTask) -> Void = { _ in }
    internal let keyboard = EngineKeyboard()
    internal lazy var plans = EnginePlans(desktop: self)
    internal var settledWords: String?
    internal let timeline = EngineTimeline()
    internal let held = EngineHeldInput()
    internal let live = EngineLiveSession()
    /// `aloud` is false when the user is already speaking the next instruction.
    /// `interrupted` carries why the task stopped, for the user.
    internal enum LiveOutput { case working, ready(String?, aloud: Bool), interrupted(String) }
    internal var onLiveOutput: @MainActor (LiveOutput) -> Void = { _ in }
    internal var execution: Task<Void, Error>?
    internal var previousFragment: String?
    internal var preferences: String?
    internal var modifiers: Set<String> { held.modifiers }
    internal let annotations = EngineAnnotations()
    internal let review = EngineReview()
    /// Round-trip time of the connection, last measured.
    internal var roundTrip: Double?
    internal var hangupRequested = false
    internal private(set) var channel: (any EngineLink)?
    /// The empty reply that already holds the instructions, on a connection that was opened ahead.
    internal private(set) var prepared: String?
    internal let memory = EngineSessionMemory()
    internal let provider: EngineProvider
    internal let window: EngineWindow
    internal let agents: any AgentDesk
    internal private(set) var revision = UUID()
    internal var tier: String?
    internal private(set) var notes: [String] = []
    internal var receipts: [String] = []
    internal var nextCapture = ContinuousClock.now
    internal var lastProgress: ContinuousClock.Instant?
    internal var request = ""
    internal var recovery = DesktopRecovery()
    internal var detail: DesktopStep.Point?
    internal var lastPost: UInt64?
    internal var running = false
    internal var clicks = 0
    /// When the user last used the mouse or keyboard themselves during a task.
    internal var userInputAt: ContinuousClock.Instant?
    /// When the user last moved the pointer during a task. Clicks and drags wait until it has been still.
    internal var pointerMovedAt: ContinuousClock.Instant?
    /// What the model said the user wants, in its own words.
    internal var understood: String?
    internal var inputs = 0
    /// Times the model ended this task unfinished and was sent back to try another way.
    internal var pushbacks = 0
    internal var began = ContinuousClock.now
    /// The model's own statement of the task, for the bar.
    internal var onTask: @MainActor (String) -> Void = { _ in }
    internal var answer: String?
    /// The task ended with a question for the user.
    internal var asking = false
    internal var settings: EngineSettings { didSet { apply(settings) } }
    internal var reminders: [EngineReminder] = []
    /// The microphone is on. Answers are only ever spoken then.
    internal var isVoiceOn = false
    internal var readsAloud: Bool { settings.readAloud && isVoiceOn }

    internal init(provider: EngineProvider, window: EngineWindow, settings: EngineSettings,
                  agents: any AgentDesk = CodingAgents()) {
        self.agents = agents
        self.settings = settings
        self.provider = provider
        self.window = window
        apply(settings)
        annotations.onDismissed = { [weak self] in self?.receipts.append("Dismissed annotation.") }
    }
    nonisolated deinit {}

    /// Everything here is read for the next request or the next input, so a change needs no new session.
    private func apply(_ settings: EngineSettings) {
        preferences = settings.instructions.isEmpty ? nil : settings.instructions
        tier = settings.fastTier ? "fast" : nil
        lane.interval = settings.pace.interval
        EngineKeyboard.ownShortcut = settings.ownShortcut
    }

    /// `ready` is a connection that was opened ahead of the session.
    internal func connect(ready: EngineReadyLine.Line? = nil) async throws {
        let token = revision
        let channel: any EngineLink = try ready?.channel ?? provider.open()
        prepared = ready?.response
        guard revision == token, !Task.isCancelled else {
            channel.close()
            throw CancellationError()
        }
        self.channel = channel
        await channel.serve(onUnread: { [weak self] in self?.receipts.append($0) }) { [weak self, weak channel] error in
            guard let self, let channel, self.channel === channel else { return }
            if error is EngineUsageLimit { return self.onRefused("The OpenAI account has reached its limit.") }
            if let refusal = error as? EngineServiceRefusal { return self.onRefused(refusal.message) }
            guard !self.running else { return }
            self.disconnect()
            self.reconnectPlans()
        }
    }

    /// Measures the connection's round trip with a ping, for the next message. Nothing waits for it.
    internal func measureRoundTrip() {
        guard let channel else { return }
        Task { [weak self] in
            if let elapsed = await channel.roundTrip() { self?.roundTrip = elapsed }
        }
    }

    internal func interrupt(keepingPlans: Bool = false) {
        if !keepingPlans { plans.close() }
        window.pointer.clear()
        interruptWork()
        execution?.cancel()
        execution = nil
        guard running else { return }
        remember("interrupted")
        invalidateTurn()
    }

    private func invalidateTurn() {
        live.reset()
        held.releaseAll()
        keyboard.clear()
        revision = UUID()
        running = false
        lastProgress = nil
        memory.forgetSelection()
    }

    internal func revoke() {
        checkpoint = nil
        previousFragment = nil
        draftID = UUID()
        interrupt()
        invalidateTurn()
    }

    internal func reset() {
        hangupRequested = false
        timeline.end()
        memory.clear()
        notes = []
        annotations.clear()
        goals.clear()
        revoke()
        disconnect()
    }

    /// The connection does not know the reply that held the instructions, so they are sent in full.
    internal func forgetPrepared() { prepared = nil }

    internal func disconnect() {
        held.releaseAll()
        prepared = nil
        channel?.close()
        channel = nil
    }

    internal func beginTurn(_ instruction: String) -> UUID {
        let continuing = goals.onset == .steer && checkpoint == nil
        interrupt(keepingPlans: true)
        openGoal(instruction)
        hangupRequested = false
        held.releaseAll()
        keyboard.clear()
        memory.begin()
        let token = UUID()
        revision = token
        running = true
        lastProgress = .now
        request = instruction
        answer = nil
        asking = false
        if !continuing {
            lastPost = nil
            receipts = []
            recovery = DesktopRecovery()
            clicks = 0
            understood = nil
            inputs = 0
            pushbacks = 0
            began = .now
        }
        detail = nil
        restoreCheckpoint()
        return token
    }
}

extension EngineDesktop {
    /// One batch: the commands of the leading plan, each released by the commit rule, on one screen.
    internal func generate(_ token: UUID) async throws -> Bool {
        guard channel != nil else { throw EngineProvider.Failure.unavailable }
        let lead = try await plans.next(token)
        try validate(token)
        request = lead.text
        let active = EngineSubmission(desktop: self, batch: lead.batch, token: token)
        submission = active
        defer { if submission === active { submission = nil } }
        let (batch, _) = try await active.consume(lead.responses)
        try validate(token)
        if batch.finished { return true }
        if batch.posted {
            try await sample(token: token)
        }
        try validate(token)
        plans.observed()
        return false
    }
}

extension EngineDesktop {
    internal func executePhysical(_ action: DesktopStep, batch: inout Batch, token: UUID) async throws {
        switch action {
        case .done:
            finish(&batch)
        case .answer(let text):
            acceptAnswer(text, batch: &batch)
        case .unfinished(let text):
            if sentBack() {
                (batch.closed, batch.closedBy) = (true, action.line)
            } else {
                acceptAnswer(text, batch: &batch)
            }
        case .ask(let text):
            answer = text
            asking = true
            batch.finished = true
        case .cancel:
            batch.finished = true
        case .confirm(let milliseconds, let point, let text):
            // Not a question: the user sees what is about to happen, at the point, and can stop it.
            receipts.append("\(action.line) shown")
            let index = receipts.count - 1
            let outcome = try await review.run(text, at: point, for: milliseconds, view: batch.view, window: window)
            try validate(token)
            receipts[index] = "\(action.line): \(outcome.rawValue)"
        case .agent(let command):
            try await consult(command, line: action.line)
            try validate(token)
        case .page, .pageClick, .pageFill, .delegate:
            // Parsed so that a model that remembers them from elsewhere reads a plain answer.
            refuse(action, "this command is not available here", batch: &batch)
        default:
            try await executeLocal(action, batch: &batch, token: token)
        }
    }

    /// The steps that keep, show or wait for something. Anything else is native input.
    private func executeLocal(_ action: DesktopStep, batch: inout Batch, token: UUID) async throws {
        if keep(action) { return }
        switch action {
        case .inspect(let pixel):
            detail = pixel
            receipts.append("inspect \(pixel.pixelX),\(pixel.pixelY)")
        case .recall, .historyPage:
            receipts.append(memory.select(action))
        case .display(let number):
            try await showDisplay(number, token: token)
        case .observe:
            recordRefresh()
        case .wait(let until):
            // Until a time on the monotonic clock. What the screen shows then is in the next picture.
            let remaining = until - EngineClock.now
            guard remaining <= 60 else {
                receipts.append("\(action.line) not done: the wait timestamp is too large. Wait at most 60 seconds "
                                + "past Monotonic time.")
                return
            }
            if remaining > 0 { try await Task.sleep(for: .milliseconds(Int(remaining * 1000))) }
            try validate(token)
            receipts.append("waited until \(EngineClock.text(until))")
            return
        default:
            try await dispatch(action, batch: &batch, token: token)
        }
    }

    /// The steps that only keep something for the next rounds. True when the step was one of them.
    private func keep(_ action: DesktopStep) -> Bool {
        switch action {
        case .task(let text):
            // Kept and shown back to the model each round. Not a step on the screen: the reply goes on.
            understood = text
            EngineTrace.record("task", ["text": text])
        case .title(let words):
            onTask(words)
        case .note(let fact):
            recordNote(fact)
        case .unnote(let number):
            guard notes.indices.contains(number - 1) else {
                receipts.append("\(action.line) not done: use a note index from 1 through \(notes.count).")
                return true
            }
            notes.remove(at: number - 1)
            receipts.append("note \(number) cleared")
        default:
            return false
        }
        return true
    }

    private func showDisplay(_ number: Int, token: UUID) async throws {
        let all = EngineWindow.displays()
        if let display = all.first(where: { $0.number == number }) {
            _ = try? await window.show(display: display.id)
            try validate(token)
            receipts.append(window.screenID == display.id ? "display \(number) shown" : "display \(number) not shown")
        } else {
            receipts.append("display \(number) not shown: there are \(all.count)")
        }
    }

    /// Task notes: a bounded number of bounded notes, which the model clears itself.
    internal static let noteLimit = 20
    internal static let noteBytes = 1024

    private func recordNote(_ fact: String) {
        guard fact.utf8.count <= Self.noteBytes else {
            receipts.append("note not stored: each note can hold at most \(Self.noteBytes) bytes.")
            return
        }
        guard notes.count < Self.noteLimit else {
            receipts.append("note not stored: clear a note before adding another. The session can hold "
                            + "\(Self.noteLimit) notes.")
            return
        }
        notes.append(fact)
        receipts.append("note \(notes.count) stored")
    }
}
