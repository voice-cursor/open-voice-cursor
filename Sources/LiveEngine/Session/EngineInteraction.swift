import AppKit
import LiveExecution

/// Watches the user's own mouse and keyboard while a session is open.
@MainActor
final class EngineInteraction {
    private var monitors: [Any] = []
    private let began = ContinuousClock.now
    private var policy = DesktopSessionPolicy()
    /// When the user last pressed Command or Control, or a key with them, as one does to go to another window.
    private var lastCommand: ContinuousClock.Instant?
    /// That, or the last click. The system is asked for the click, because a window can lose the keyboard to it before the
    /// monitor reports it.
    var lastPress: ContinuousClock.Instant? {
        let since = [CGEventType.leftMouseDown, .rightMouseDown, .otherMouseDown]
            .map { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) }.min() ?? .infinity
        let click = since < 3600 ? ContinuousClock.now - .seconds(since) : nil
        return [lastCommand, click].compactMap { $0 }.max()
    }
    var onInput: (DesktopSessionPolicy.Input) -> Void = { _ in }
    /// The user is writing in the app's own field, where Esc closes the field and does not touch the task.
    var isTyping = false
    /// An input of the session reached a window of this app, which the picture leaves out.
    var onOwnWindow: () -> Void = {}

    nonisolated deinit {}

    func install() -> Bool {
        let watched: NSEvent.EventTypeMask = [
            .mouseMoved, .leftMouseDown, .rightMouseDown, .otherMouseDown,
            .leftMouseDragged, .rightMouseDragged, .otherMouseDragged, .scrollWheel, .keyDown, .flagsChanged,
        ]
        let global = NSEvent.addGlobalMonitorForEvents(matching: watched) { [weak self] in self?.receive($0) }
        let local = NSEvent.addLocalMonitorForEvents(matching: watched) { [weak self] event in
            if self?.isTyping != true || event.type != .keyDown || event.keyCode != 53 { self?.receive(event) }
            return event
        }
        // The session never works its own app: such an input is dropped, and the next picture shows nothing happened.
        let pointer: NSEvent.EventTypeMask = [
            .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp,
            .leftMouseDragged, .rightMouseDragged, .otherMouseDragged, .scrollWheel,
        ]
        let own = NSEvent.addLocalMonitorForEvents(matching: pointer) { [weak self] event in
            guard SyntheticEvent.isMarked(event) else { return event }
            if [.leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel].contains(event.type) { self?.onOwnWindow() }
            return nil
        }
        monitors = [global, local, own].compactMap { $0 }
        return monitors.count == 3
    }

    func remove() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
    }

    func handle(_ input: DesktopSessionPolicy.Input) -> DesktopSessionPolicy.Decision {
        policy.handle(input, at: began.duration(to: .now))
    }

    private func receive(_ event: NSEvent) {
        guard !SyntheticEvent.isMarked(event) else { return }
        if [.keyDown, .flagsChanged].contains(event.type), !event.modifierFlags.isDisjoint(with: [.command, .control]) {
            lastCommand = .now
        }
        switch event.type {
        case .keyDown where event.keyCode == 53:
            // It still reaches the window it was pressed in.
            if !event.isARepeat { onInput(.escape) }
        case .mouseMoved:
            if event.deltaX != 0 || event.deltaY != 0 { onInput(.pointer) }
        default: onInput(.manual)
        }
    }
}
