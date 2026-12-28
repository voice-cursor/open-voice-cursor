/// The lifetime of sharing is separate from the lifetime of any model response.
public struct DesktopSessionPolicy: Sendable {
    /// Continuous sharing is reserved for an explicit desktop session.
    public enum Mode: Sendable {
        /// A user-started shared display.
        case continuous
        /// Legacy window and isolated test sessions.
        case bounded
    }

    /// Host events after filtering synthetic input and key repeats.
    public enum Input: String, Sendable {
        /// Cursor motion while listening.
        case pointer
        /// Cursor motion while an action can be posted.
        case movingDuringAction
        /// A physical key, click, drag or scroll.
        case manual
        /// A distinct press of Escape.
        case escape
        /// The foreground binding became stale.
        case focusChanged
        /// Explicit stop button or sharing shortcut.
        case hangUp
    }

    /// What the host should do in response.
    public enum Decision: Sendable, Equatable {
        /// Leave the session intact.
        case listen
        /// Revoke the turn without ending the session.
        case interrupt
        /// Stop the active task but retain the explicit display-sharing session.
        case stopTask
        /// Stop all capture and discard context.
        case end
    }

    private let mode: Mode
    private var escape: Duration?

    /// Start a fresh session with no pending escape sequence.
    public init(_ mode: Mode) { self.mode = mode }

    /// Use monotonic timestamps. Passive motion does not split a double Escape.
    public mutating func handle(_ input: Input, at time: Duration) -> Decision {
        guard mode == .continuous, input != .hangUp else { return .end }
        if input == .pointer { return .listen }
        if input == .escape {
            if let previous = escape, time >= previous, time - previous <= .seconds(1) {
                escape = nil
                return .stopTask
            }
            escape = time
        } else {
            escape = nil
        }
        return .interrupt
    }

    /// A continuous desktop is supervised by progress, cancellation and access checks, not task age.
    public func tick(elapsed: Duration, taskAge: Duration?) -> Decision {
        guard mode == .bounded else { return .listen }
        if elapsed >= .seconds(90) { return .end }
        if let taskAge, taskAge >= .seconds(45) { return .end }
        return .listen
    }
}
