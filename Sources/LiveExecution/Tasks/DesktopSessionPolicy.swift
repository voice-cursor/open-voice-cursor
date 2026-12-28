/// The lifetime of sharing is separate from the lifetime of any model response.
public struct DesktopSessionPolicy: Sendable {
    /// Host events after filtering synthetic input and key repeats.
    public enum Input: String, Sendable {
        /// Cursor motion while listening.
        case pointer
        /// A physical key, click, drag or scroll.
        case manual
        /// A distinct press of Escape.
        case escape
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

    private var escape: Duration?

    /// Start a fresh session with no pending escape sequence.
    public init() {}

    /// Use monotonic timestamps. Passive motion does not split a double Escape.
    public mutating func handle(_ input: Input, at time: Duration) -> Decision {
        guard input != .hangUp else { return .end }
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
}
