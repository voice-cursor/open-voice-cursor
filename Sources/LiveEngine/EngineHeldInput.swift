import AppKit
import LiveExecution

/// Keys and mouse buttons the model holds down. They stay down across replies, as on a keyboard, until the
/// model releases them, the task ends, or the user's own input takes over. Each release is made in advance.
@MainActor
internal final class EngineHeldInput {
    private struct Down {
        internal let name: String
        internal let pid: pid_t
        internal let releaseEvent: CGEvent
    }

    private static let modifierKeys: [String: (CGKeyCode, CGEventFlags)] = [
        "cmd": (55, .maskCommand), "ctrl": (59, .maskControl), "alt": (58, .maskAlternate),
        "shift": (56, .maskShift)
    ]
    private var pressed: [Down] = [] {
        didSet {
            Self.own = Self.appKit(modifiers)
            Self.carried = Self.flags(modifiers)
        }
    }
    /// Modifiers this session is holding down itself. They are not the user's hands on the keyboard.
    internal private(set) static var own: NSEvent.ModifierFlags = []
    /// The modifiers every pointer and text event of the session carries: exactly the ones it holds. An
    /// event made without them takes whatever the system state says at that moment, and posting it sets
    /// that state again. Measured on a Mac: a click made right after a shift chord carried
    /// shift, and the system then reported shift held until the next modifier change (6 s and more), which
    /// read as the user's hands on the keyboard and held the session.
    internal private(set) static var carried: CGEventFlags = []

    private static func appKit(_ keys: Set<String>) -> NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if keys.contains("cmd") { flags.insert(.command) }
        if keys.contains("ctrl") { flags.insert(.control) }
        if keys.contains("alt") { flags.insert(.option) }
        if keys.contains("shift") { flags.insert(.shift) }
        return flags
    }
    internal private(set) var drag: EngineDrag?
    internal var onlyModifiers: Bool { drag == nil && pressed.count == modifiers.count }
    internal var keys: [String] { pressed.map(\.name) }
    internal var active: Bool { drag != nil || !pressed.isEmpty }
    internal var modifiers: Set<String> { Set(pressed.map(\.name)).intersection(Self.modifierKeys.keys) }
    internal var button: String? { drag?.name }

    nonisolated deinit {}

    internal static func flags(_ keys: Set<String>) -> CGEventFlags {
        keys.reduce(into: CGEventFlags()) { $0.formUnion(modifierKeys[$1]?.1 ?? []) }
    }

    internal func press(_ name: String, view: EngineDesktopInput, desktop: EngineDesktop) throws {
        let pid = EngineWindow.frontmost ?? 0
        guard !keys.contains(name) else { throw EngineRefusal("\(name) is already held.") }
        let code = try Self.modifierKeys[name]?.0 ?? EngineKeyboard.physical(name)
        guard let down = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true),
              let releaseEvent = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: false) else {
            throw EngineInputFailure.inputUnavailable
        }
        guard view.keyboardReady() else {
            EngineTrace.record("notready", ["front": "\(pid)", "buttons": "\(NSEvent.pressedMouseButtons)",
                                           "flags": "\(NSEvent.modifierFlags.rawValue)"])
            throw EngineInputFailure.focusChanged
        }
        if Self.modifierKeys[name] != nil {
            down.type = .flagsChanged
            releaseEvent.type = .flagsChanged
        } else {
            let chord = (modifiers.sorted() + [name]).joined(separator: "+")
            desktop.keyboard.prepare(.key(chord))
            try desktop.keyboard.permit(chord)
            desktop.keyboard.didPress(chord)
        }
        pressed.append(Down(name: name, pid: pid, releaseEvent: releaseEvent))
        send(down, to: pid)
    }

    internal func start(_ name: String, at point: CGPoint, in window: EngineWindow) throws {
        guard drag == nil else { throw EngineRefusal("Mouse button is already held.") }
        drag = try EngineDrag(name, origin: point, window: window, flags: Self.flags(modifiers))
    }

    internal func completeDrag() throws {
        guard let drag else { throw EngineInputFailure.inputUnavailable }
        try drag.finish()
        self.drag = nil
    }

    private func send(_ event: CGEvent, to pid: pid_t) {
        event.flags = Self.flags(modifiers)
        SyntheticEvent.mark(event)
        // A held key is held for the whole system, as on a keyboard: the clicks made meanwhile carry it
        // (EngineHeldInput.carried), and its release has to clear it everywhere.
        _ = pid
        event.post(tap: .cghidEventTap)
    }

    internal func lift(_ name: String) throws {
        guard let index = pressed.firstIndex(where: { $0.name == name }) else {
            throw EngineRefusal("\(name) is not held.")
        }
        let down = pressed.remove(at: index)
        send(down.releaseEvent, to: down.pid)
    }

    /// What is held, for the model: "cmd, shift", a key, and the mouse button.
    internal var summary: String {
        let names = keys + (drag.map { ["mouse \($0.name)"] } ?? [])
        return names.isEmpty ? "none" : names.joined(separator: ", ")
    }

    internal func releaseAll() {
        drag?.cancel()
        drag = nil
        while let down = pressed.popLast() { send(down.releaseEvent, to: down.pid) }
    }
}
