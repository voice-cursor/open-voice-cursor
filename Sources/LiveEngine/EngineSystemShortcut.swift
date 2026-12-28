import AppKit

/// macOS symbolic hotkeys by name. Each is pressed with the keys the user has
/// assigned to it in System Settings › Keyboard › Keyboard Shortcuts, or with the macOS default when the
/// user never changed it. Never turn a model-provided key code into a global event.
@MainActor
internal enum EngineSystemShortcut {
    private struct Value: Decodable {
        internal let parameters: [Int]?
    }

    private struct Entry: Decodable {
        internal let enabled: Bool?
        internal let value: Value?
    }

    private struct Binding {
        internal let code: CGKeyCode
        internal let flags: CGEventFlags
    }

    /// The symbolic hotkey number in com.apple.symbolichotkeys, the macOS default keys, and whether macOS
    /// turns it on by default.
    private struct Hotkey {
        internal let id: Int
        internal let code: CGKeyCode
        internal let flags: UInt64
        internal let enabled: Bool
    }

    nonisolated private static let control: UInt64 = 0x40000, option: UInt64 = 0x80000, command: UInt64 = 0x100000
    nonisolated private static let shift: UInt64 = 0x20000, function: UInt64 = 0x800000

    // The numbers and defaults are the ones macOS stores in com.apple.symbolichotkeys.
    nonisolated private static let hotkeys: [String: Hotkey] = [
        "toggleFullKeyboardAccess": Hotkey(id: 12, code: 122, flags: control | function, enabled: true),
        "focusMenuBar": Hotkey(id: 7, code: 120, flags: control | function, enabled: true),
        "focusApplicationWindow": Hotkey(id: 9, code: 118, flags: control | function, enabled: true),
        "focusToolbar": Hotkey(id: 10, code: 96, flags: control | function, enabled: true),
        "focusFloatingWindow": Hotkey(id: 11, code: 97, flags: control | function, enabled: true),
        "focusNextControl": Hotkey(id: 13, code: 98, flags: control | function, enabled: true),
        "focusStatusItems": Hotkey(id: 57, code: 100, flags: control | function, enabled: true),
        "focusNextWindow": Hotkey(id: 27, code: 50, flags: command, enabled: true),
        "invertScreen": Hotkey(id: 21, code: 28, flags: control | option | command, enabled: false),
        "toggleZoomSmoothing": Hotkey(id: 23, code: 42, flags: option | command, enabled: false),
        "increaseContrast": Hotkey(id: 25, code: 47, flags: control | option | command, enabled: false),
        "decreaseContrast": Hotkey(id: 26, code: 43, flags: control | option | command, enabled: false),
        "screenshotToClipboard": Hotkey(id: 29, code: 20, flags: control | shift | command, enabled: true),
        "screenshotRegion": Hotkey(id: 30, code: 21, flags: shift | command, enabled: true),
        "screenshotRegionToClipboard": Hotkey(id: 31, code: 21, flags: control | shift | command, enabled: true),
        "missionControl": Hotkey(id: 32, code: 126, flags: control | function, enabled: true),
        "applicationWindows": Hotkey(id: 33, code: 125, flags: control | function, enabled: true),
        "toggleDockAutohide": Hotkey(id: 52, code: 2, flags: option | command, enabled: true),
        "toggleVoiceOver": Hotkey(id: 59, code: 96, flags: command | function, enabled: true),
        "previousInputSource": Hotkey(id: 60, code: 49, flags: control, enabled: true),
        "nextInputSource": Hotkey(id: 61, code: 49, flags: control | option, enabled: true),
        "spotlightWindow": Hotkey(id: 64, code: 49, flags: command, enabled: true)
    ]

    /// Every name the model can use, for the prompt.
    nonisolated internal static var names: [String] { hotkeys.keys.sorted() }

    /// What the user has set in System Settings, by number. A hotkey they never touched is not in it.
    private static func settings() -> [String: Entry] {
        guard let settings = CFPreferencesCopyAppValue(
            "AppleSymbolicHotKeys" as CFString, "com.apple.symbolichotkeys" as CFString
        ), let bytes = try? PropertyListSerialization.data(fromPropertyList: settings, format: .binary, options: 0),
           let decoded = try? PropertyListDecoder().decode([String: Entry].self, from: bytes) else { return [:] }
        return decoded
    }

    internal static func isBound(code: Int, flags: NSEvent.ModifierFlags) -> Bool {
        let mask = NSEvent.ModifierFlags([.control, .option, .shift, .command])
        func same(_ raw: UInt64) -> Bool { NSEvent.ModifierFlags(rawValue: UInt(raw)).intersection(mask) == flags }
        let entries = settings()
        if hotkeys.values.contains(where: { hotkey in
            entries[String(hotkey.id)] == nil && hotkey.enabled && Int(hotkey.code) == code && same(hotkey.flags)
        }) { return true }
        return entries.contains { id, entry in
            guard entry.enabled ?? true else { return false }
            if let values = entry.value?.parameters, values.count == 3 {
                return values[1] == code && UInt64(exactly: values[2]).map(same) == true
            }
            guard let known = hotkeys.values.first(where: { String($0.id) == id }) else { return false }
            return Int(known.code) == code && same(known.flags)
        }
    }

    /// What a name is bound to now, or why it cannot be pressed.
    private static func binding(_ name: String) throws -> Binding {
        guard let hotkey = hotkeys[name] else { throw EngineRefusal("Unsupported hotkey. Use one of the hotkey names.") }
        let entries = settings()
        let entry = entries[String(hotkey.id)]
        guard entry?.enabled ?? hotkey.enabled else {
            throw EngineRefusal("Assign this symbolic hotkey in System Settings › Keyboard › Keyboard Shortcuts.")
        }
        if let values = entry?.value?.parameters, values.count == 3 {
            guard let code = CGKeyCode(exactly: values[1]), code < 128, let raw = UInt64(exactly: values[2]) else {
                throw EngineRefusal("Assign this symbolic hotkey in System Settings › Keyboard › Keyboard Shortcuts.")
            }
            return Binding(code: code, flags: CGEventFlags(rawValue: raw))
        }
        return Binding(code: hotkey.code, flags: CGEventFlags(rawValue: hotkey.flags))
    }

    internal static func send(_ name: String, to computer: DisplayComputer) throws {
        let binding = try binding(name)
        guard !EngineKeyboard.isOwnShortcut(binding.code, binding.flags) else {
            throw EngineRefusal("That hotkey is Open Voice Cursor's own shortcut.")
        }
        // Pressed as a hand would press it: each modifier goes down, the key is pressed, each modifier
        // comes up again. A key event that only carries a modifier flag leaves that modifier down for
        // the rest of the system when the shortcut opens a system panel.
        let modifiers: [(CGKeyCode, CGEventFlags)] = [(59, .maskControl), (58, .maskAlternate), (56, .maskShift),
                                                      (55, .maskCommand)].filter { binding.flags.contains($0.1) }
        let extra = binding.flags.intersection([.maskSecondaryFn, .maskNumericPad])
        var events = [CGEvent]()
        var flags = CGEventFlags()
        for (code, flag) in modifiers {
            flags.insert(flag)
            guard let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true) else {
                throw EngineInputFailure.inputUnavailable
            }
            event.flags = flags
            events.append(event)
        }
        for down in [true, false] {
            guard let event = CGEvent(keyboardEventSource: nil, virtualKey: binding.code, keyDown: down) else {
                throw EngineInputFailure.inputUnavailable
            }
            event.flags = flags.union(extra)
            events.append(event)
        }
        for (code, flag) in modifiers.reversed() {
            flags.remove(flag)
            guard let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: false) else {
                throw EngineInputFailure.inputUnavailable
            }
            event.flags = flags
            events.append(event)
        }
        // All events exist before the first is sent: nothing can interrupt between a press and its release.
        events.forEach(computer.emit)
    }
}

/// An input the host does not send, with the reason in the words the model reads.
internal struct EngineRefusal: Error, CustomStringConvertible {
    internal let description: String
    internal init(_ description: String) { self.description = description }
}

/// Whether macOS has a set of keys for itself, such as those that switch between keyboards.
@MainActor
public enum SystemShortcuts {
    public static func uses(code: Int, flags: NSEvent.ModifierFlags) -> Bool {
        EngineSystemShortcut.isBound(code: code, flags: flags.intersection([.control, .option, .shift, .command]))
    }
}
