import Foundation

/// Classify a physical chord independently of the application or the words in the request.
/// The host must also recheck the window, focus and native key map at dispatch.
public struct DesktopKeyboard: Sendable {
    /// Additional local evidence required for the action.
    public enum Permission: Sendable {
        /// Non-editing navigation.
        case navigate
        /// Requires an editable, non-sensitive focus.
        case edit
        /// Requires an independent verdict for the active window and intended effect of Return.
        case verifyActivation
        /// The host must approve this exact non-navigation shortcut against a fresh view.
        case review
        /// Do not dispatch.
        case blocked
    }

    /// Determined by native focus and its ancestors, never by a model-provided label.
    public enum Target: Sendable {
        /// Browser chrome reached using the location shortcut.
        case location
        /// Native search control.
        case search
        /// Unverified focus, page content, message editor or dialog.
        case other
    }

    /// Create a stateless interpreter for the streaming desktop path.
    public init() {}

    private static let keyNames: Set<String> = [
        "equal", "minus", "right_bracket", "left_bracket", "quote", "semicolon", "backslash",
        "comma", "slash", "period", "grave", "[", "]", "return", "tab", "space", "delete", "escape",
        "home", "page_up", "forward_delete", "end", "page_down", "left", "right", "down", "up",
        "numpad0", "numpad1", "numpad2", "numpad3", "numpad4", "numpad5", "numpad6", "numpad7", "numpad8", "numpad9",
        "numpad_decimal", "numpad_multiply", "numpad_plus", "numpad_divide", "numpad_enter", "numpad_minus"
    ]

    private static let aliases = [
        "command": "cmd", "meta": "cmd", "control": "ctrl", "option": "alt", "opt": "alt",
        "enter": "return", "esc": "escape", "backspace": "delete", "del": "forward_delete",
        "arrowup": "up", "arrowdown": "down", "arrowleft": "left", "arrowright": "right",
        "pageup": "page_up", "pagedown": "page_down", ",": "comma", "=": "equal", ".": "period",
        "/": "slash", "-": "minus", "'": "quote", ";": "semicolon", "\\": "backslash", "\u{60}": "grave"
    ]

    private static let shiftedKeys = [
        "~": "grave", "_": "minus", "+": "equal", "{": "left_bracket", "}": "right_bracket",
        "|": "backslash", ":": "semicolon", "\"": "quote", "<": "comma", ">": "period", "?": "slash",
        "!": "1", "@": "2", "#": "3", "$": "4", "%": "5", "^": "6", "&": "7", "*": "8", "(": "9", ")": "0"
    ]

    internal func normalized(_ value: String) -> String? {
        let lower = value.lowercased()
        var parts = lower.components(separatedBy: "+").map { Self.aliases[$0] ?? $0 }
        if lower == "+" || lower.hasSuffix("++") {
            parts.removeLast(2)
            parts.append("+")
        }
        if let last = parts.last, let physical = Self.shiftedKeys[last] {
            parts.removeLast()
            if !parts.contains("shift") { parts.append("shift") }
            parts.append(physical)
        }
        let chord = parts.joined(separator: "+")
        return permission(for: chord) == .blocked ? nil : chord
    }

    internal func heldKey(_ value: String) throws -> String {
        let key = Self.aliases[value] ?? value
        if ["cmd", "ctrl", "shift", "alt"].contains(key) { return key }
        guard Self.supports(key) else { throw DesktopReply.Failure.invalid }
        return key
    }

    private static func supports(_ key: String) -> Bool {
        if keyNames.contains(key) { return true }
        if key.first == "f", let number = Int(key.dropFirst()), (1...20).contains(number) {
            return key == "f\(number)"
        }
        guard key.utf8.count == 1, let character = key.utf8.first else { return false }
        return (97...122).contains(character) || (48...57).contains(character)
    }

    /// Check physical keys independently of modifier order and whether a modifier is already held.
    private static let navigationKeys = [
        "cmd+[", "cmd+]", "cmd+alt+left", "cmd+alt+right", "cmd+l", "cmd+f", "cmd+t",
        "tab", "shift+tab", "left", "right", "up", "down", "page_up", "page_down"
    ]

    public func permission(for chord: String) -> Permission {
        let parts = chord.components(separatedBy: "+")
        let modifiers = Set(parts.dropLast())
        guard let key = parts.last, Self.supports(key), modifiers.count == parts.count - 1,
              modifiers.isSubset(of: ["cmd", "alt", "shift", "ctrl"]) else { return .blocked }
        if key == "return" { return .verifyActivation }
        if Self.navigationKeys.contains(chord) || ["escape", "home", "end"].contains(chord) {
            return .navigate
        }
        if chord == "cmd+a" { return .edit }
        if modifiers.isSubset(of: ["shift"]), key.utf8.count == 1 || ["delete", "forward_delete"].contains(key) {
            return .edit
        }
        if ["left", "right", "up", "down", "home", "end", "page_up", "page_down"].contains(key),
           !modifiers.contains("ctrl") { return .edit }
        return .review
    }

    /// A bounded sequence of key presses, each in its canonical spelling. Which keys belong in it is the
    /// model's choice; only a name that is no key at all makes the sequence unreadable.
    public func sequence(_ values: [String]) -> [String]? {
        guard (1...64).contains(values.count) else { return nil }
        var keys = [String]()
        for value in values {
            guard let chord = normalized(value) else { return nil }
            keys.append(chord)
        }
        return keys
    }

    /// A text edit may stay local only when the host verifies a writable, non-secure editor.
    public func canEditLocally(_ chord: String) -> Bool {
        permission(for: chord) == .edit
    }

    /// A single cursor or selection movement cannot insert text, delete, submit, or change focus.
    public func isEditorMotion(_ chord: String) -> Bool {
        let parts = chord.split(separator: "+", omittingEmptySubsequences: false)
        guard let key = parts.last, parts.count == 1 || parts.count == 2 && parts.first == "shift" else {
            return false
        }
        return ["left", "right", "up", "down", "home", "end", "page_up", "page_down"].contains(key)
    }

    /// Only focus-preserving events may share a frame. The host still checks every native target.
    public func keepsFocus(_ chord: String) -> Bool {
        if canEditLocally(chord) { return true }
        return ["left", "right", "up", "down", "home", "end", "page_up", "page_down"].contains(chord)
    }

    /// Additional exact readback check for a previous address-bar or toolbar search write.
    public func permitsActivation(_ target: Target, typed: String?, current: String?) -> Bool {
        guard target != .other, let typed, let current, current.utf8.elementsEqual(typed.utf8),
              !typed.isEmpty, typed == typed.trimmingCharacters(in: .whitespacesAndNewlines),
              typed.rangeOfCharacter(from: .controlCharacters) == nil else { return false }
        guard target == .location else { return true }
        guard !typed.contains("\\"), !typed.hasPrefix("/"), !typed.hasPrefix("~"),
              !typed.contains("@") else { return false }
        if !typed.contains(":") { return true }
        guard typed.lowercased().hasPrefix("https://"), let parts = URLComponents(string: typed),
              let host = parts.host, host.contains("."), parts.user == nil, parts.password == nil,
              parts.port == nil, !host.hasSuffix(".local") else { return false }
        return true
    }
}
