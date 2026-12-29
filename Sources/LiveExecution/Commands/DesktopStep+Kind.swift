extension DesktopStep {
    /// A position read from a picture. It is worthless once any input has changed the screen.
    public var usesCoordinates: Bool {
        switch self {
        case .pointer, .glide, .drag, .scroll, .wheel, .anchor, .button, .inspect, .mark, .drawing, .confirm:
            return true
        default: return false
        }
    }

    /// Native input, as opposed to reading the screen or talking to the user.
    public var isInput: Bool {
        switch self {
        case .pointer(.move, _), .sleep, .observe, .wait, .inspect, .recall, .historyPage, .apps, .display,
             .note, .task, .title, .page, .delegate, .agent,
             .done, .answer, .unfinished, .ask, .cancel, .confirm, .hangup, .unnote,
             .mark, .drawing, .clearAnnotations: return false
        default: return true
        }
    }
}
