import AppKit
import LiveExecution

extension EngineDesktopInput {
    /// Where a drag goes: the pixel the model chose, on the display the picture shows.
    internal func dropPoint(_ pixel: DesktopStep.Point, on window: EngineWindow) throws -> CGPoint {
        try window.check()
        guard isCurrent(on: window), let scene = picture?.scene, let point = map(pixel, window: window, scene: scene),
              window.bounds.contains(point) else { throw EngineInputFailure.staleScene }
        EngineOwnWindows.yield(at: point)
        return point
    }
}

/// Timed pointer motion. A move without a speed is immediate; a drag and a move with a speed go along the
/// path in steps of a display frame.
@MainActor
internal enum EngineMotion {
    /// Desktop points per second for a drag the model gives no speed for.
    internal static let dragSpeed = 1500

    /// Each point along the way is handed over when the pointer would get there. The last is the destination.
    internal static func travel(from start: CGPoint, to end: CGPoint, speed: Int,
                                _ each: (CGPoint) throws -> Void) async throws {
        let distance = hypot(end.x - start.x, end.y - start.y)
        let seconds = min(5, distance / CGFloat(max(1, speed)))
        let count = max(1, Int((seconds * 1000 / 8).rounded(.up)))
        for index in 1...count {
            if count > 1 { try await Task.sleep(nanoseconds: 8_000_000) }
            let progress = CGFloat(index) / CGFloat(count)
            try each(CGPoint(x: start.x + (end.x - start.x) * progress, y: start.y + (end.y - start.y) * progress))
        }
    }
}

/// One paired HID drag. The OS must see the down, move and up to negotiate a drop between applications.
@MainActor
internal final class EngineDrag {
    internal let name: String
    private let window: EngineWindow
    private let flags: CGEventFlags
    private let button: CGMouseButton
    private let motion: CGEventType
    private let releaseEvent: CGEvent
    private var last: CGPoint
    private var finished = false

    internal init(_ name: String, origin: CGPoint, window: EngineWindow, flags: CGEventFlags) throws {
        let down: CGEventType
        let lift: CGEventType
        switch name {
        case "primary": (button, down, motion, lift) = (.left, .leftMouseDown, .leftMouseDragged, .leftMouseUp)
        case "secondary": (button, down, motion, lift) = (.right, .rightMouseDown, .rightMouseDragged, .rightMouseUp)
        case "middle": (button, down, motion, lift) = (.center, .otherMouseDown, .otherMouseDragged, .otherMouseUp)
        default: throw EngineInputFailure.inputUnavailable
        }
        self.name = name
        self.window = window
        self.flags = flags
        last = origin
        let pointer = try Self.mouse(.mouseMoved, at: origin, button: button)
        let press = try Self.mouse(down, at: origin, button: button)
        releaseEvent = try Self.mouse(lift, at: origin, button: button)
        send(pointer)
        send(press)
    }

    nonisolated deinit {}

    private static func mouse(_ kind: CGEventType, at point: CGPoint, button: CGMouseButton) throws -> CGEvent {
        guard let event = CGEvent(mouseEventSource: nil, mouseType: kind, mouseCursorPosition: point,
                                  mouseButton: button) else { throw EngineInputFailure.inputUnavailable }
        event.setIntegerValueField(.mouseEventClickState, value: 1)
        return event
    }

    private func send(_ event: CGEvent) {
        event.flags = flags
        EngineOwnWindows.yield(at: event.location)
        window.computer.emit(event)
    }

    private func validate() throws {
        try window.check()
        guard !finished else { throw EngineInputFailure.inputUnavailable }
    }

    /// The pointer goes to the point along a straight path at a speed in desktop points per second, as a
    /// hand would move it, so the application sees the drag on its way.
    internal func move(to point: CGPoint, speed: Int? = nil) async throws {
        let start = last
        try await EngineMotion.travel(from: start, to: point, speed: speed ?? EngineMotion.dragSpeed) { next in
            try validate()
            send(try Self.mouse(motion, at: next, button: button))
        }
        last = point
    }

    internal func finish() throws {
        try validate()
        finished = true
        releaseEvent.location = last
        send(releaseEvent)
        EngineDesktopInput.noteRelease()
    }

    internal func cancel() {
        guard !finished else { return }
        finished = true
        // Pair the down with its up where the button is now, as a hand letting go would.
        releaseEvent.location = last
        send(releaseEvent)
        EngineDesktopInput.noteRelease()
    }
}
