import AppKit

/// Only these noninteractive surfaces may be skipped when testing a desktop target.
@MainActor
internal final class EngineDrawingPanel: NSPanel {
    nonisolated deinit {}

    internal static func surface(_ bounds: CGRect) -> EngineDrawingPanel {
        var rect = bounds
        rect.origin.y = CGDisplayBounds(CGMainDisplayID()).height - bounds.maxY
        let surface = EngineDrawingPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel],
                                        backing: .buffered, defer: false)
        surface.isOpaque = false
        surface.hasShadow = false
        surface.backgroundColor = .clear
        surface.level = .floating
        // The app hides its own windows while the session works; what the model draws stays.
        surface.canHide = false
        surface.ignoresMouseEvents = true
        surface.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        surface.contentView?.wantsLayer = true
        return surface
    }
}

/// A visible trace of posted input. Predictions and physical user events never draw a pointer.
@MainActor
internal final class EngineActionPointer {
    private var surface: EngineDrawingPanel?
    private let ring = CAShapeLayer()

    nonisolated deinit {}

    internal func observe(_ event: CGEvent, in display: CGRect) {
        let pressed: Bool
        switch event.type {
        case .mouseMoved, .scrollWheel, .leftMouseUp, .rightMouseUp, .otherMouseUp: pressed = false
        case .leftMouseDown, .rightMouseDown, .otherMouseDown,
             .leftMouseDragged, .rightMouseDragged, .otherMouseDragged: pressed = true
        default: return
        }
        let point = event.location
        guard display.contains(point) else { return }
        let panel = surface ?? makeSurface(display)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ring.position = CGPoint(x: point.x - display.minX, y: display.maxY - point.y)
        ring.lineWidth = pressed ? 4 : 2
        ring.fillColor = NSColor.controlAccentColor.withAlphaComponent(pressed ? 0.3 : 0.08).cgColor
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [1, 1, 0]
        fade.duration = 0.75
        ring.add(fade, forKey: "pulse")
        CATransaction.commit()
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    internal func clear() {
        ring.removeAllAnimations()
        surface?.orderOut(nil)
    }

    private func makeSurface(_ display: CGRect) -> EngineDrawingPanel {
        let panel = EngineDrawingPanel.surface(display)
        ring.bounds = CGRect(x: 0, y: 0, width: 28, height: 28)
        ring.path = CGPath(ellipseIn: ring.bounds.insetBy(dx: 3, dy: 3), transform: nil)
        ring.strokeColor = NSColor.controlAccentColor.cgColor
        ring.shadowColor = NSColor.black.cgColor
        ring.shadowOffset = .zero
        ring.shadowOpacity = 0.55
        ring.shadowRadius = 2
        ring.opacity = 0
        panel.contentView?.layer?.addSublayer(ring)
        surface = panel
        return panel
    }
}
extension EngineWindow {
    internal func showPostedInput() {
        let post = computer.emit
        computer.emit = { [weak self] event in
            post(event)
            if let self { pointer.observe(event, in: bounds) }
        }
    }
}
