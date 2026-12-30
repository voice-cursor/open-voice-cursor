import AppKit

/// It takes the keyboard only while the user types into it, and never brings the app to the front.
class HUDPanel: NSPanel {
    var allowsKey = false
    var place: ((CGSize) -> CGRect)?
    private var returning: Task<Void, Never>?

    override var canBecomeKey: Bool { allowsKey }
    override var canBecomeMain: Bool { false }

    // Every resize, including those the hosting controller makes as content grows, keeps the panel in its corner.
    override func setFrame(_ frameRect: NSRect, display flag: Bool) {
        super.setFrame(place?(frameRect.size) ?? frameRect, display: flag)
    }

    override func setFrame(_ frameRect: NSRect, display displayFlag: Bool, animate animateFlag: Bool) {
        super.setFrame(place?(frameRect.size) ?? frameRect, display: displayFlag, animate: animateFlag)
    }

    /// When a full-screen space closes while the panel is hidden, macOS can take the panel out of every space. AppKit does not
    /// notice: the panel counts as visible from then on, but is never drawn. Setting its behavior anew puts it back, and only
    /// when macOS sees both changes, so they are made one after the other.
    func returnToSpaces() {
        guard returning == nil else { return }
        returning = Task { [weak self] in
            defer { self?.returning = nil }
            // A panel that was just shown is not on its space at once.
            try? await Task.sleep(for: .milliseconds(100))
            guard let self, isVisible, !isOnActiveSpace else { return }
            let behavior = collectionBehavior
            collectionBehavior = []
            try? await Task.sleep(for: .milliseconds(100))
            collectionBehavior = behavior
        }
    }
}
