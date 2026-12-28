import AppKit

/// Posts pointer events where a mouse would.
@MainActor
final class DisplayComputer {
    nonisolated struct Frame: Equatable {
        let display: CGRect
        let pixels: CGSize

        func point(x: Double, y: Double) -> CGPoint? {
            guard x.isFinite, y.isFinite, x >= 0, y >= 0, x < pixels.width, y < pixels.height,
                  pixels.width > 0, pixels.height > 0 else { return nil }
            return CGPoint(x: display.minX + x * display.width / pixels.width,
                           y: display.minY + y * display.height / pixels.height)
        }
    }

    struct Failure: Error {
        let code: String
        let message: String
    }

    var emit: (CGEvent) -> Void = {
        SyntheticEvent.mark($0)
        $0.post(tap: .cghidEventTap)
    }

    nonisolated deinit {}

    /// The events carry exactly the modifiers in `carrying`. Left to themselves they take the system state at creation,
    /// which can still show a chord just sent, and posting them would set that state again.
    func click(at point: CGPoint, count: Int, right: Bool, carrying: CGEventFlags = []) throws {
        let button: CGMouseButton = right ? .right : .left
        var events = [try event(.mouseMoved, at: point, button: .left, count: 1)]
        for number in 1...count {
            events.append(try event(right ? .rightMouseDown : .leftMouseDown, at: point, button: button, count: number))
            events.append(try event(right ? .rightMouseUp : .leftMouseUp, at: point, button: button, count: number))
        }
        for event in events {
            event.flags = carrying
            emit(event)
        }
    }

    private func event(_ type: CGEventType, at point: CGPoint, button: CGMouseButton, count: Int) throws -> CGEvent {
        guard let event = CGEvent(mouseEventSource: CGEventSource(stateID: .hidSystemState), mouseType: type,
                                  mouseCursorPosition: point, mouseButton: button) else {
            throw Failure(code: "event_creation_failed", message: "Could not create mouse input.")
        }
        event.setIntegerValueField(.mouseEventClickState, value: Int64(count))
        return event
    }
}
