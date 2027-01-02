import AppKit
import Carbon
import LiveExecution

/// What the model chose its commands on: the picture of the display, and the keyboard focus of the application
/// in front when it was taken. A click goes to the pixel the model chose, keys and text to wherever the
/// keyboard is. Accessibility is read to describe the focus and what the user has selected in it.
@MainActor
internal struct EngineDesktopInput {
    internal let picture: EngineStream.Picture?
    internal let role: String?
    internal let focus: AXUIElement?
    /// The focused element as the model reads it: its role and what it is called.
    internal let focusDescription: String?
    /// The text the user has selected in the focused element, when it reports any.
    internal let selectedText: String?
    /// The display the picture shows. Its coordinates mean nothing on another one.
    internal let screen: CGDirectDisplayID?
    /// When the picture was read, on the clock of the pictures and of the user's input.
    internal let seenAt = mach_absolute_time()

    internal init(_ window: EngineWindow) throws {
        try window.check()
        guard let current = window.latest, current.scene != nil else { throw EngineInputFailure.staleScene }
        // A password field does not hide the screen from the model. The model is told that such a field has
        // the keyboard, and its selected text is never read.
        let element = EngineWindow.frontmost.flatMap(Self.focused)
        focus = element
        let secure = IsSecureEventInputEnabled()
        role = secure ? "password field" : element.flatMap { FocusMetadata.read($0)?.role }
        focusDescription = element.map { Self.describe($0, secure: secure) }
        selectedText = secure ? nil : element.flatMap(Self.selection)
        picture = current
        screen = window.screenID
    }

    /// The picture is still of the display the session shows, and there is a picture now.
    internal func isCurrent(on window: EngineWindow) -> Bool {
        screen == window.screenID && window.latest?.scene != nil && picture?.scene != nil
    }

    internal func perform(_ action: DesktopStep, on window: EngineWindow,
                          using keyboard: EngineKeyboard) async throws -> LiveDispatch {
        keyboard.prepare(action)
        try window.check()
        await Self.settleHands()
        guard Self.handsOff else { throw EngineInputFailure.userActive }
        if case .open(let name) = action {
            guard let url = await window.applications?.resolve(name) else { return .applicationUnavailable }
            guard Self.handsOff else { throw EngineInputFailure.userActive }
            window.openedInFront = try await window.launch(url)
            return .posted
        }
        return try await send(action, on: window, using: keyboard)
    }

    private func send(_ action: DesktopStep, on window: EngineWindow,
                      using keyboard: EngineKeyboard) async throws -> LiveDispatch {
        guard isCurrent(on: window) else { throw EngineInputFailure.staleScene }
        switch action {
        case .key(let chord):
            return try await sendKey(chord, on: window, using: keyboard)
        case .hotkey(let name):
            try checkKeyboard()
            try EngineSystemShortcut.send(name, to: window.computer)
            return .posted
        case .write(let text):
            return try await write(text, using: keyboard, on: window)
        default:
            return try await dispatch(action, using: keyboard, window: window)
        }
    }

    private func sendKey(_ chord: String, on window: EngineWindow,
                         using keyboard: EngineKeyboard) async throws -> LiveDispatch {
        try checkKeyboard()
        let held = keyboard.modifiers.sorted()
        let effective = (held + [chord]).joined(separator: "+")
        try keyboard.permit(effective)
        try press(effective, on: window.computer, held: keyboard.modifiers)
        keyboard.didPress(effective)
        return .posted
    }

    private func dispatch(_ action: DesktopStep, using keyboard: EngineKeyboard,
                          window: EngineWindow) async throws -> LiveDispatch {
        guard let scene = picture?.scene else { return .refused }
        let emit = window.computer.emit
        let modifiers = keyboard.modifiers
        if !modifiers.isEmpty {
            window.computer.emit = { event in
                event.flags.formUnion(EngineHeldInput.flags(modifiers))
                emit(event)
            }
        }
        defer { window.computer.emit = emit }
        switch action {
        case .pointer(let gesture, let pixel):
            return try await point(gesture, at: pixel, on: window)
        case .glide(let pixel, let speed):
            let target = try location(pixel, on: window, scene: scene)
            let start = CGEvent(source: nil)?.location ?? target
            try await EngineMotion.travel(from: start, to: target, speed: speed) { next in
                guard Self.handsOff else { throw EngineInputFailure.userActive }
                guard let event = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: next,
                                          mouseButton: .left) else { throw EngineInputFailure.inputUnavailable }
                event.flags = EngineHeldInput.carried
                window.computer.emit(event)
            }
        case .scroll(let pixel, let amount):
            try await scroll(at: location(pixel, on: window, scene: scene), down: amount, right: 0, scene: scene,
                             on: window)
        case .wheel(let pixel, let vertical, let horizontal):
            try await scroll(at: location(pixel, on: window, scene: scene), down: vertical, right: horizontal,
                             scene: scene, on: window)
        default: return .refused
        }
        return .posted
    }

    /// Scrolling by picture pixels, as a trackpad does: the distance is converted to desktop points and sent
    /// in parts of at most 200 points, a display frame apart.
    private func scroll(at point: CGPoint, down: Int, right: Int, scene: EngineScene,
                        on window: EngineWindow) async throws {
        let scale = window.bounds.width / max(1, scene.size.width)
        var remaining = (Double(down) * scale, Double(right) * scale)
        var first = true
        await EngineOwnWindows.settle()
        while abs(remaining.0) >= 1 || abs(remaining.1) >= 1 {
            if !first { try await Task.sleep(for: .milliseconds(8)) }
            first = false
            guard Self.handsOff else { throw EngineInputFailure.userActive }
            let part = (max(-200, min(200, remaining.0)).rounded(), max(-200, min(200, remaining.1)).rounded())
            remaining = (remaining.0 - part.0, remaining.1 - part.1)
            guard let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                                      wheel1: Int32(-part.0), wheel2: Int32(-part.1), wheel3: 0)
            else { throw EngineInputFailure.inputUnavailable }
            event.location = point
            event.flags = EngineHeldInput.carried
            window.computer.emit(event)
        }
    }

    internal func heldPoint(_ pixel: DesktopStep.Point, on window: EngineWindow) throws -> CGPoint {
        try window.check()
        guard isCurrent(on: window), let scene = picture?.scene else { throw EngineInputFailure.staleScene }
        guard Self.handsOff else { throw EngineInputFailure.userActive }
        return try location(pixel, on: window, scene: scene)
    }

    /// Text as key events that carry the characters themselves, one character per event.
    internal static func unicodeEvents(_ text: String) -> [CGEvent]? {
        var events: [CGEvent] = []
        for character in text {
            let units = Array(String(character).utf16)
            guard let down = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true),
                  let keyUp = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: false) else { return nil }
            // Text is refused while keys are held, so it carries no modifier (see EngineHeldInput.carried).
            down.flags = []
            keyUp.flags = []
            units.withUnsafeBufferPointer { buffer in
                down.keyboardSetUnicodeString(stringLength: buffer.count, unicodeString: buffer.baseAddress)
                keyUp.keyboardSetUnicodeString(stringLength: buffer.count, unicodeString: buffer.baseAddress)
            }
            events += [down, keyUp]
        }
        return events
    }

    /// When the session itself last let go of a mouse button.
    private static var released: ContinuousClock.Instant?

    /// The session has let go of a mouse button.
    internal static func noteRelease() { released = .now }

    /// The system reports the session's own click or drag late: it can show the button as up when the press has only just
    /// been posted, and as down after the release. Both were over within 15 ms when measured. A user who really holds a
    /// button or key does so for longer than this waits.
    internal static func settleHands() async {
        if let released, released.duration(to: .now) < .milliseconds(20) {
            try? await Task.sleep(until: released + .milliseconds(20), clock: .continuous)
        }
        for _ in 0..<10 where !handsOff && !Task.isCancelled { try? await Task.sleep(for: .milliseconds(10)) }
    }

    /// The user writes to the session. Its field is a panel over the app in front, so an input sent now could take the
    /// keyboard from it, or land in it.
    internal static var isUserWriting = false

    internal static var handsOff: Bool {
        !Task.isCancelled && !isUserWriting && NSEvent.pressedMouseButtons == 0 &&
            NSEvent.modifierFlags.subtracting(EngineHeldInput.own)
            .isDisjoint(with: [.command, .control, .option, .shift])
    }

    private func point(_ gesture: DesktopStep.Gesture, at pixel: DesktopStep.Point,
                       on window: EngineWindow) async throws -> LiveDispatch {
        guard let scene = picture?.scene else { return .refused }
        let point = try location(pixel, on: window, scene: scene)
        await EngineOwnWindows.settle()
        guard Self.handsOff else { throw EngineInputFailure.userActive }
        if gesture == .move {
            guard let event = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved,
                                      mouseCursorPosition: point, mouseButton: .left) else { return .refused }
            event.flags = EngineHeldInput.carried
            window.computer.emit(event)
            return .posted
        }
        try window.computer.click(at: point, count: gesture == .double ? 2 : 1, right: gesture == .context,
                                  carrying: EngineHeldInput.carried)
        Self.noteRelease()
        return .posted
    }

    internal func map(_ pixel: DesktopStep.Point, window: EngineWindow, scene: EngineScene) -> CGPoint? {
        let grid = DisplayComputer.Frame(display: window.bounds, pixels: scene.size)
        return grid.point(x: Double(pixel.pixelX), y: Double(pixel.pixelY))
    }

    private func location(_ pixel: DesktopStep.Point, on window: EngineWindow, scene: EngineScene) throws -> CGPoint {
        guard let point = map(pixel, window: window, scene: scene) else { throw EngineInputFailure.outsideFrame }
        EngineOwnWindows.yield(at: point)
        guard Self.handsOff else { throw EngineInputFailure.userActive }
        return point
    }

    /// The session never operates its own windows.
    internal static func allowed(_ pid: pid_t) -> Bool { pid != getpid() }

}

extension EngineDesktopInput {
    internal static func focused(_ pid: pid_t) -> AXUIElement? {
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, 0.05)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(application, kAXFocusedUIElementAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        let element = unsafeBitCast(value, to: AXUIElement.self)
        var owner: pid_t = 0
        return AXUIElementGetPid(element, &owner) == .success && owner == pid ? element : nil
    }

    /// Keys reach the application in front. They are held back while the user's hands are on the keyboard
    /// or mouse and while the session's own window has the keyboard. A password field takes them like any
    /// other field: a password the user gives in the request is typed where they asked.
    internal func keyboardReady() -> Bool { (try? checkKeyboard()) != nil }

    internal func checkKeyboard() throws {
        guard Self.handsOff else { throw EngineInputFailure.userActive }
        guard let pid = EngineWindow.frontmost, Self.allowed(pid) else { throw EngineInputFailure.focusChanged }
    }

    /// Role, subrole and name of an element, as the application reports them.
    private static func describe(_ element: AXUIElement, secure: Bool) -> String {
        AXUIElementSetMessagingTimeout(element, 0.025)
        func text(_ name: String) -> String? {
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success,
                  let string = value as? String, !string.isEmpty else { return nil }
            return String(string.prefix(120))
        }
        var parts = [text(kAXRoleAttribute) ?? "unknown"]
        if let subrole = text(kAXSubroleAttribute) { parts.append(subrole) }
        if let name = text(kAXTitleAttribute) ?? text(kAXDescriptionAttribute) ?? text(kAXPlaceholderValueAttribute) {
            parts.append("\"\(name)\"")
        }
        if secure { parts.append("(secure input on)") }
        return parts.joined(separator: " ")
    }

    /// At most 4,000 characters of the selected text.
    private static func selection(_ element: AXUIElement) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextAttribute as CFString, &value) == .success,
              let text = value as? String, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return String(text.prefix(4000))
    }

    // A busy application may miss an AX read. Only retry the read, never a posted character.
    private func canContinueTyping(_ index: Int, in window: EngineWindow) async -> Bool {
        if index.isMultiple(of: 8), (try? window.check()) == nil { return false }
        return keyboardReady()
    }

    private func write(_ text: String, using keyboard: EngineKeyboard,
                       on window: EngineWindow) async throws -> LiveDispatch {
        try checkKeyboard()
        guard await canContinueTyping(0, in: window) else { throw EngineInputFailure.focusChanged }
        // The field is remembered for the receipt when the application describes it. Typing does not depend on it.
        if let pid = EngineWindow.frontmost, let focus = Self.focused(pid) { try? keyboard.beginWrite(focus, pid: pid) }
        EngineTrace.record("stage", ["at": "typing"])
        let result = try await typeFragment(text, in: window)
        if result == .posted { keyboard.wrote(text) }
        return result
    }

    internal func typeFragment(_ text: String, in window: EngineWindow) async throws -> LiveDispatch {
        guard (try? window.check()) != nil, keyboardReady() else { throw EngineInputFailure.focusChanged }
        if text.rangeOfCharacter(from: .newlines.union(.controlCharacters)) != nil {
            return try await insertDocumentText(text, on: window.computer)
        }
        guard let events = Self.unicodeEvents(text), !events.isEmpty else {
            throw EngineInputFailure.inputUnavailable
        }
        EngineInputSource.borrow()
        defer { EngineInputSource.release() }
        for index in stride(from: 0, to: events.count, by: 2) {
            if index != 0 { await Task.yield() }
            guard await canContinueTyping(index, in: window) else {
                if index != 0 { return .uncertain }
                throw EngineInputFailure.focusChanged
            }
            // Posted where a keyboard would be: a save sheet or a system panel runs in another process
            // than the application in front and would never see an event addressed to that application.
            for event in events[index..<(index + 2)] {
                SyntheticEvent.mark(event)
                event.post(tap: .cghidEventTap)
            }
        }
        return .posted
    }
}
