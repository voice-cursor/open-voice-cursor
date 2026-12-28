import AppKit

/// The picture the model works on leaves this app's windows out, so a point it chooses can lie under one of
/// them: a tab behind the floating panel looks free to click. The input is meant for what the picture shows
/// there. A window of this app that covers the point lets the pointer through for the moment of the input
/// and takes the mouse again right after, so the user can still use it by hand.
@MainActor
internal enum EngineOwnWindows {
    private static var aside: [(window: NSWindow, until: ContinuousClock.Instant)] = []
    private static var restoring: Task<Void, Never>?
    /// A window was just set to let the pointer through, and WindowServer has not applied it yet.
    private static var pending = false
    /// How long WindowServer takes to stop routing clicks to a window that now ignores the mouse. Measured on
    /// a Mac: a click posted 10 ms after the change still reached the window, 20 ms after it
    /// passed through.
    private static let applied = Swift.Duration.milliseconds(40)

    /// Lets a window that was just set aside actually stop taking the pointer before the input is posted.
    internal static func settle() async {
        guard pending else { return }
        pending = false
        try? await Task.sleep(for: applied)
    }

    internal static func yield(at point: CGPoint) {
        let spot = CGPoint(x: point.x, y: CGDisplayBounds(CGMainDisplayID()).height - point.y)
        let until = ContinuousClock.now + .milliseconds(400)
        for window in NSApp.windows where window.isVisible && window.frame.contains(spot) {
            if let index = aside.firstIndex(where: { $0.window === window }) {
                aside[index].until = until
            } else if !window.ignoresMouseEvents {
                window.ignoresMouseEvents = true
                pending = true
                aside.append((window, until))
                EngineTrace.record("aside", ["frame": "\(Int(window.frame.minX)),\(Int(window.frame.minY)),"
                    + "\(Int(window.frame.width)),\(Int(window.frame.height))"])
            }
        }
        guard restoring == nil, !aside.isEmpty else { return }
        restoring = Task { @MainActor in
            while !aside.isEmpty {
                try? await Task.sleep(for: .milliseconds(100))
                let now = ContinuousClock.now
                for entry in aside where entry.until <= now { entry.window.ignoresMouseEvents = false }
                aside.removeAll { $0.until <= now }
            }
            restoring = nil
        }
    }
}
