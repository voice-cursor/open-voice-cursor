import Foundation

/// In-memory task state for one sharing session. Paused goals never retain executable commands.
public struct DesktopTask: Sendable {
    /// Only intent and evidence survive suspension. Each resume gets a new execution revision.
    public struct Goal: Sendable, Equatable {
        /// Stable logical identity, independent of wording.
        public let id: UUID
        /// Incremented on correction and resume.
        public fileprivate(set) var revision = 0
        /// The current instruction, kept only in memory.
        public fileprivate(set) var instruction: String
        /// A bounded checkpoint of earlier actions and observations.
        public fileprivate(set) var receipts: [String] = []
        /// Require inspection before resuming an interrupted dispatch.
        public fileprivate(set) var uncertain = false
    }

    /// The sole foreground task.
    public private(set) var current: Goal?
    /// Older tasks can be resumed explicitly by identity.
    public private(set) var queued: [Goal] = []
    /// The last settled task is represented by ID only.
    public private(set) var completed: UUID?
    /// The last explicitly cancelled task, without content.
    public private(set) var cancelled: UUID?
    /// The default resume target, only while idle.
    public var pausedGoal: String? { current == nil ? queued.last?.instruction : nil }
    /// A paused goal requires a fresh plan.
    public var canResume: Bool { pausedGoal != nil }

    /// Speech revises a current goal. Only a settled or explicitly paused goal starts a separate task.
    public enum Onset: Sendable {
        /// Begin a new task once an actionable proposal arrives.
        case fresh
        /// Retain the task and its effects while withdrawing the old executor.
        case steer
    }

    /// Only a live goal can be steered implicitly.
    public var onset: Onset { current == nil ? .fresh : .steer }

    /// Retire pending completions immediately, even before the new recognizer returns its first word.
    public mutating func beginRevision() {
        current?.revision += 1
    }

    /// Start a sharing session.
    public init() {}

    /// A fresh instruction never implicitly resumes an older one with the same text.
    public mutating func begin(_ instruction: String, id: UUID = UUID()) {
        if current != nil { pause() }
        current = Goal(id: id, instruction: instruction)
    }

    /// Preserve task identity when a draft is confirmed or corrected.
    public mutating func revise(_ instruction: String) {
        guard var goal = current, !goal.instruction.utf8.elementsEqual(instruction.utf8) else { return }
        goal.revision += 1
        goal.instruction = instruction
        current = goal
    }

    /// Suspend the current goal without serializing gestures, images or focus handles.
    public mutating func pause() { pause(receipts: [], uncertain: false) }

    /// Preserve the last action outcomes for a fresh plan when the user resumes.
    public mutating func pause(receipts: [String], uncertain: Bool) {
        guard var goal = current else { return }
        goal.receipts = Array((goal.receipts + receipts).suffix(16))
        goal.uncertain = goal.uncertain || uncertain
        queued.append(goal)
        current = nil
    }

    /// Resume the selected task. A stale UI selection is never redirected to another goal.
    @discardableResult
    public mutating func resume(id: UUID? = nil) -> Goal? {
        guard current == nil, let target = id ?? queued.last?.id,
              let index = queued.firstIndex(where: { $0.id == target }) else { return nil }
        var goal = queued.remove(at: index)
        goal.revision += 1
        current = goal
        return goal
    }

    /// A late reply cannot finish a newer revision.
    public mutating func finish(ifCurrent goal: Goal) -> Bool {
        guard current?.id == goal.id, current?.revision == goal.revision else { return false }
        finish()
        return true
    }

    /// Complete the foreground goal.
    public mutating func finish() {
        if let current { completed = current.id }
        current = nil
    }

    /// Explicit stop discards only the foreground or most recent suspended task.
    public mutating func cancel() {
        cancelled = current?.id ?? queued.popLast()?.id
        current = nil
    }

    /// Hangup releases all session state.
    public mutating func clear() { self = Self() }
}
