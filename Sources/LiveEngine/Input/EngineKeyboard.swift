import AppKit
import LiveExecution

/// Evidence is local to one instruction. Never pass field values, inferred labels or URLs into receipts.
@MainActor
internal final class EngineKeyboard {
    private struct Binding {
        internal let field: AXUIElement
        internal let kind: DesktopKeyboard.Target
        internal let text: String?
    }

    private var binding: Binding?
    private var locating = false
    internal static var ownShortcut: EngineSettings.Chord?
    internal static func isOwnShortcut(_ code: CGKeyCode, _ flags: CGEventFlags) -> Bool {
        ownShortcut == EngineSettings.Chord(code: code, flags: flags)
    }
    internal static func code(_ name: String) -> CGKeyCode? { EngineKeyLayout.code(name) }

    /// The key code, or the reason the current keyboard layout cannot press it.
    internal static func physical(_ name: String) throws -> CGKeyCode {
        guard let code = code(name) else {
            throw EngineRefusal("\(name) is unavailable in the current keyboard layout. Use write for literal text.")
        }
        return code
    }

    private func verifyPhysicalKey(_ chord: String) throws {
        let keys = chord.components(separatedBy: "+")
        guard let main = keys.last else { throw EngineInputFailure.inputUnavailable }
        let key = try Self.physical(main)
        guard !Self.isOwnShortcut(key, EngineHeldInput.flags(Set(keys.dropLast()))) else { throw EngineInputFailure.manualActivation }
    }

    internal var modifiers = Set<String>()
    private let policy = DesktopKeyboard()
    nonisolated deinit {}

    internal func clear() {
        binding = nil
        locating = false
    }

    internal func prepare(_ step: DesktopStep) {
        switch step {
        case .write: break
        case .key(let chord) where policy.permission(for: chord) == .verifyActivation: break
        default: clear()
        }
    }

    /// A key the session may send: one the layout has, and not one of the few that are never sent.
    internal func permit(_ chord: String) throws {
        try verifyPhysicalKey(chord)
        if policy.permission(for: chord) == .blocked { throw EngineInputFailure.manualActivation }
    }

    internal func didPress(_ chord: String) { locating = chord == "cmd+l" }

    internal func beginWrite(_ field: AXUIElement, pid: pid_t) throws {
        guard Self.editable(field) else { throw EngineInputFailure.notEditable }
        let kind = classify(field, pid: pid)
        if locating && kind != .location { throw EngineInputFailure.unverifiedLocation }
        binding = Binding(field: field, kind: kind, text: nil)
        locating = false
    }

    internal func wrote(_ text: String) {
        guard let binding else { return }
        self.binding = Binding(field: binding.field, kind: binding.kind, text: text)
    }

    internal static func editable(_ field: AXUIElement) -> Bool {
        guard let metadata = FocusMetadata.read(field),
              [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole].contains(metadata.role) else { return false }
        for attribute in [kAXSelectedTextAttribute, kAXValueAttribute] {
            var writable = DarwinBoolean(false)
            if AXUIElementIsAttributeSettable(field, attribute as CFString, &writable) == .success,
               writable.boolValue { return true }
        }
        return false
    }

    private static func attribute(_ name: String, of field: AXUIElement) -> CFTypeRef? {
        AXUIElementSetMessagingTimeout(field, 0.025)
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(field, name as CFString, &result) == .success else { return nil }
        return result
    }

    private static func value(_ field: AXUIElement) -> String? {
        attribute(kAXValueAttribute, of: field) as? String
    }

    private func classify(_ field: AXUIElement, pid: pid_t) -> DesktopKeyboard.Target {
        guard Self.inNativeToolbar(field) else { return .other }
        if locating, let application = NSRunningApplication(processIdentifier: pid)?.bundleURL,
           let scheme = URL(string: "https://example.org"),
           NSWorkspace.shared.urlsForApplications(toOpen: scheme).contains(where: {
               $0.standardizedFileURL == application.standardizedFileURL
           }) { return .location }
        guard FocusMetadata.read(field)?.subrole == kAXSearchFieldSubrole else { return .other }
        return .search
    }

    // A page can expose a toolbar too. Walk past it and reject web content, sheets and dialogs.
    private static func inNativeToolbar(_ field: AXUIElement) -> Bool {
        var current = field
        var toolbar = false
        for _ in 0..<16 {
            guard let parent = attribute(kAXParentAttribute, of: current),
                  CFGetTypeID(parent) == AXUIElementGetTypeID() else { return false }
            current = unsafeDowncast(parent, to: AXUIElement.self)
            guard let role = attribute(kAXRoleAttribute, of: current) as? String else { return false }
            if role == kAXWindowRole {
                return toolbar && attribute(kAXSubroleAttribute, of: current) as? String == kAXStandardWindowSubrole
            }
            if role == "AXWebArea" || role == kAXSheetRole { return false }
            if role == kAXToolbarRole { toolbar = true }
        }
        return false
    }
}

extension EngineDesktopInput {
    /// Text with line breaks or tabs goes in as text, never as Return or Tab key presses: in a chat box
    /// Return would send. Where the application describes its text area the text is inserted directly.
    /// Anywhere else it is pasted, and the clipboard is put back as it was.
    internal func insertDocumentText(_ text: String, on computer: DisplayComputer) async throws
        -> LiveDispatch {
        guard keyboardReady() else { throw EngineInputFailure.focusChanged }
        var writable = DarwinBoolean(false)
        let selected = kAXSelectedTextAttribute as CFString
        if let focus, FocusMetadata.read(focus)?.role == kAXTextAreaRole,
           AXUIElementIsAttributeSettable(focus, selected, &writable) == .success, writable.boolValue {
            return AXUIElementSetAttributeValue(focus, selected, text as CFString) == .success ? .posted : .uncertain
        }
        let board = NSPasteboard.general
        let saved: [[(NSPasteboard.PasteboardType, Data)]] = (board.pasteboardItems ?? []).map { item in
            item.types.compactMap { type in item.data(forType: type).map { (type, $0) } }
        }
        board.clearContents()
        board.setString(text, forType: .string)
        try press("cmd+v", on: computer, held: [])
        try await Task.sleep(for: .milliseconds(350))
        board.clearContents()
        let items: [NSPasteboardItem] = saved.map { pairs in
            let item = NSPasteboardItem()
            for (type, data) in pairs { item.setData(data, forType: type) }
            return item
        }
        if !items.isEmpty { board.writeObjects(items) }
        return .posted
    }

    /// A chord is pressed as a hand presses it, for the whole system: each of its modifiers that is not held
    /// already goes down, the key is pressed, and those modifiers come up again.
    internal func press(_ chord: String, on computer: DisplayComputer, held: Set<String>) throws {
        let keys = chord.components(separatedBy: "+")
        guard let main = keys.last else { throw EngineInputFailure.inputUnavailable }
        let key = try EngineKeyboard.physical(main)
        let order = [EngineModifierKey(name: "ctrl", code: 59, flag: .maskControl),
                     EngineModifierKey(name: "alt", code: 58, flag: .maskAlternate),
                     EngineModifierKey(name: "shift", code: 56, flag: .maskShift),
                     EngineModifierKey(name: "cmd", code: 55, flag: .maskCommand)]
        let wanted = Set(keys.dropLast())
        var flags = EngineHeldInput.flags(held)
        var events = [CGEvent]()
        func event(_ code: CGKeyCode, down: Bool) throws -> CGEvent {
            guard let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down) else {
                throw EngineInputFailure.inputUnavailable
            }
            event.flags = flags
            return event
        }
        let pressed = order.filter { wanted.contains($0.name) && !held.contains($0.name) }
        for modifier in pressed {
            flags.insert(modifier.flag)
            let down = try event(modifier.code, down: true)
            down.type = .flagsChanged
            events.append(down)
        }
        if main.first == "f", Int(main.dropFirst()) != nil { flags.insert(.maskSecondaryFn) }
        if main.hasPrefix("numpad") { flags.insert(.maskNumericPad) }
        events += [try event(key, down: true), try event(key, down: false)]
        flags.remove(.maskSecondaryFn)
        for modifier in pressed.reversed() {
            flags.remove(modifier.flag)
            let release = try event(modifier.code, down: false)
            release.type = .flagsChanged
            events.append(release)
        }
        // All events exist before the first is sent: nothing can interrupt between a press and its release.
        for item in events {
            SyntheticEvent.mark(item)
            item.post(tap: .cghidEventTap)
        }
        _ = computer
    }
}

/// A modifier key a chord presses: its name in the chord, its key code and the flag it sets.
private struct EngineModifierKey {
    let name: String
    let code: CGKeyCode
    let flag: CGEventFlags
}

internal enum EngineInputFailure: String, Error {
    case userActive, staleScene, focusChanged, notEditable, unverifiedLocation
    case manualActivation, inputUnavailable, outsideFrame

    /// Why the input was not sent, for the model.
    internal var reason: String {
        switch self {
        case .userActive: "blocked or interrupted by user input"
        case .staleScene: "the picture is not of the display the input would go to; wait for a fresh picture"
        case .focusChanged: "Open Voice Cursor's own window has the keyboard or no application is in front"
        case .notEditable: "the focused element does not take text"
        case .unverifiedLocation: "the location field does not have the keyboard"
        case .manualActivation: "that is Open Voice Cursor's own shortcut"
        case .inputUnavailable: "macOS could not create the input event"
        case .outsideFrame: "absolute mouse coordinates must be within the picture"
        }
    }
}
