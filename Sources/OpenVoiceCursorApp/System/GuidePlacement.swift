import AppKit

/// Where the card goes, from window geometry alone, which can be read before any permission is given.
struct GuidePlacement {
    static let size = CGSize(width: 460, height: 96)
    /// The width of System Settings' sidebar on macOS 26 and 27.
    static let sidebar: CGFloat = 232

    /// Where the user dragged the card.
    var moved: CGRect?
    private var seen: CGRect?
    private var since: TimeInterval = 0
    private var hasSettled = false

    /// Nil until the window has held still for a moment: System Settings opens at one size and then changes it.
    mutating func frame(over window: CGRect, on screen: CGRect, now: TimeInterval) -> CGRect? {
        if !hasSettled {
            if seen != window { (seen, since) = (window, now) }
            guard now - since >= 0.5 else { return nil }
            hasSettled = true
        }
        return moved ?? Self.frame(over: window, on: screen)
    }

    /// At the bottom of the pane beside the sidebar, and always whole on the screen.
    static func frame(over window: CGRect, on screen: CGRect) -> CGRect {
        let x = min((window.minX + sidebar + window.maxX - size.width) / 2, window.maxX - 16 - size.width)
        return CGRect(x: min(max(x, screen.minX + 12), screen.maxX - size.width - 12),
                      y: min(max(window.minY + 16, screen.minY + 12), screen.maxY - size.height - 12),
                      width: size.width, height: size.height)
    }

    @MainActor static var settings: NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.systempreferences").first
    }

    @MainActor static func window(of process: pid_t) -> CGRect? {
        guard let top = NSScreen.screens.first?.frame.maxY,
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        else { return nil }
        return window(in: windows, of: process, top: top)
    }

    /// The main window in AppKit coordinates, or nil while a sheet or a file chooser is over it: the card would hide its
    /// buttons. `windows` go from front to back.
    static func window(in windows: [[String: Any]], of process: pid_t, top: CGFloat) -> CGRect? {
        let levels = 0...NSWindow.Level.modalPanel.rawValue
        let own = windows.compactMap { window -> (frame: CGRect, isMain: Bool)? in
            guard window[kCGWindowOwnerPID as String] as? pid_t == process,
                  let layer = window[kCGWindowLayer as String] as? Int, levels.contains(layer),
                  let bounds = window[kCGWindowBounds as String] as? [String: CGFloat],
                  let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                  // Smaller than any sheet: tooltips and strips.
                  frame.width >= 200, frame.height >= 100 else { return nil }
            return (frame, layer == 0 && frame.width >= 300 && frame.height >= 300)
        }
        guard let front = own.first, front.isMain, !own.dropFirst().contains(where: \.isMain) else { return nil }
        return CGRect(x: front.frame.minX, y: top - front.frame.maxY, width: front.frame.width, height: front.frame.height)
    }
}

extension CGRect {
    func overlap(_ other: CGRect) -> CGFloat {
        let shared = intersection(other)
        return shared.isNull ? 0 : shared.width * shared.height
    }
}
