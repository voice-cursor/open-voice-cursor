/// Separate budgets for replanning, read-only inspection and lost connections. No failure authorizes replay:
/// every new plan starts from the current screen and the receipts of what was sent.
public struct DesktopRecovery: Sendable {
    /// Distinguish a recoverable observation from a denial of input authority.
    public enum Failure: String, Sendable {
        /// The connection or its bounded pool could not handle the request.
        case transport
        /// No usable command response arrived.
        case response
        /// The observed frame or native focus expired. Never reuse its coordinates.
        case scene
        /// The target, permission or execution guard failed.
        case blocked
    }

    /// The maximum authority available to the next turn.
    public enum Decision: String, Sendable {
        /// No input has reached the system.
        case replan
        /// Only read the new screen and report the outcome.
        case verify
        /// Await an explicit instruction.
        case pause
    }

    /// Model completion is independent of a visible pixel change. Delivery alone is not success.
    public enum Completion: String, Sendable {
        /// An input may have been partially posted. Never retry automatically.
        case uncertain
        /// The OS accepted the input. Do not claim its result or require a second inference.
        case delivered
        /// No unconfirmed dispatch remains.
        case settled
    }

    /// Used only when the model explicitly ends its task. Recovery from an error is separate.
    public var completion: Completion {
        if unresolved { return .uncertain }
        return needsInspection ? .delivered : .settled
    }

    private var unresolved = false
    /// Successful delivery whose intended effect has not yet been independently verified.
    public private(set) var needsInspection = false
    /// A verified native activation can resolve this dispatch even if speech changed mid-switch.
    public private(set) var awaitingActivation = false
    private var reconnects = 0

    /// How many lost connections in a row a task survives. A network that drops for a quarter of a minute
    /// is ordinary; the task waits it out instead of stopping.
    public static let reconnectLimit = 12

    /// Reset only for a new instruction.
    public init() {}

    /// Input which might already have been delivered must be inspected before resuming.
    public var isUncertain: Bool { unresolved }

    /// Record uncertainty before calling the native executor, including throwing calls.
    public mutating func beginInput() {
        awaitingActivation = false
        unresolved = true
    }

    /// A refusal of a later step says nothing about an earlier dispatch.
    public mutating func resolve(_ result: LiveDispatch, action: DesktopStep? = nil) {
        if case .open = action, result == .posted, !needsInspection { awaitingActivation = true }
        unresolved = result == .uncertain
        needsInspection = needsInspection || result == .posted
        if result == .posted {
            reconnects = 0
        }
    }

    /// A verified foreground or exact local readback advances the recovery boundary.
    /// A changing screenshot alone cannot establish this.
    public mutating func confirmedEffect() {
        guard !unresolved else { return }
        needsInspection = false
        awaitingActivation = false
    }

    /// The model has been told that the outcome of the last input is unknown. It is the model's to look.
    public mutating func acknowledge() { unresolved = false }

    /// The host ends a task only when it cannot go on at all: a permission is gone or the session may not
    /// run (`blocked`), or the connection stays lost. Everything else is reported to the model, which looks
    /// at the screen again and decides.
    public mutating func next(_ failure: Failure) -> Decision {
        switch failure {
        case .blocked:
            return .pause
        case .transport:
            guard reconnects < Self.reconnectLimit else { return .pause }
            reconnects += 1
            return .replan
        case .scene, .response:
            return .replan
        }
    }
}
