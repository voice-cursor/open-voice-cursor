import AppKit

/// Tells the session's own events from the user's.
nonisolated enum SyntheticEvent {
    private static let marker = Int64.random(in: 1...Int64.max)

    static func mark(_ event: CGEvent) { event.setIntegerValueField(.eventSourceUserData, value: marker) }
    static func isMarked(_ event: NSEvent) -> Bool {
        event.cgEvent?.getIntegerValueField(.eventSourceUserData) == marker
    }
}
