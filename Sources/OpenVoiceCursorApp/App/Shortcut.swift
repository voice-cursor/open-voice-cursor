import AppKit
import Carbon
import LiveEngine

/// A key with its modifiers, written as `ctrl+space` in the settings file. The key is a place on the keyboard.
struct Shortcut: Equatable {
    static let standard = Shortcut(code: kVK_Space, flags: .control)
    /// Taken when macOS itself uses the standard one, as it does to switch between keyboards.
    static let fallback = Shortcut(code: kVK_ANSI_R, flags: [.control, .option, .command])

    let code: Int
    let flags: NSEvent.ModifierFlags

    private static let modifiers: [(name: String, sign: String, flag: NSEvent.ModifierFlags)] =
        [("ctrl", "⌃", .control), ("alt", "⌥", .option), ("shift", "⇧", .shift), ("cmd", "⌘", .command)]
    private static let keys: [String: Int] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13, "e": 14, "r": 15,
        "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25, "7": 26, "-": 27, "8": 28, "0": 29,
        "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35, "return": 36, "l": 37, "j": 38, "'": 39, "k": 40, ";": 41, "\\": 42,
        ",": 43, "/": 44, "n": 45, "m": 46, ".": 47, "tab": 48, "space": 49, "`": 50, "delete": 51,
        "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96, "f6": 97, "f7": 98, "f8": 100, "f9": 101, "f10": 109, "f11": 103, "f12": 111,
        "left": 123, "right": 124, "down": 125, "up": 126,
    ]

    init(code: Int, flags: NSEvent.ModifierFlags) {
        (self.code, self.flags) = (code, flags.intersection([.control, .option, .shift, .command]))
    }

    init?(_ text: String) {
        var flags: NSEvent.ModifierFlags = [], code: Int?
        for part in text.lowercased().split(separator: "+").map({ $0.trimmingCharacters(in: .whitespaces) }) {
            if let modifier = Self.modifiers.first(where: { $0.name == part }) { flags.insert(modifier.flag) }
            else if code == nil, let key = Self.keys[part] { code = key } else { return nil }
        }
        guard let code else { return nil }
        self.init(code: code, flags: flags)
        guard isUsable else { return nil }
    }

    init?(event: NSEvent) {
        self.init(code: Int(event.keyCode), flags: event.modifierFlags)
        guard key != nil, isUsable else { return nil }
    }

    private var key: String? { Self.keys.first { $0.value == code }?.key }
    /// A key that types something needs a modifier other than Shift.
    private var isUsable: Bool {
        !flags.isDisjoint(with: [.control, .option, .command]) || key.map { $0.count > 1 && $0.hasPrefix("f") } == true
    }

    var text: String { (Self.modifiers.filter { flags.contains($0.flag) }.map(\.name) + [key ?? ""]).joined(separator: "+") }

    /// As it looks on the keys.
    var label: String {
        let name = key ?? ""
        let arrows = ["left": "←", "right": "→", "up": "↑", "down": "↓"]
        return Self.modifiers.filter { flags.contains($0.flag) }.map(\.sign).joined() + " "
            + (arrows[name] ?? (name.count > 1 ? name.prefix(1).uppercased() + name.dropFirst() : name.uppercased()))
    }

    /// macOS uses it for something of its own.
    @MainActor var isTakenBySystem: Bool { SystemShortcuts.uses(code: code, flags: flags) }

    /// The shortcut that holds for a setting: none when it is turned off, and another when macOS has the standard one.
    @MainActor static func effective(_ setting: String, taken: @MainActor (Shortcut) -> Bool = { $0.isTakenBySystem }) -> Shortcut? {
        guard let chosen = Shortcut(setting) else { return nil }
        return chosen == standard && taken(chosen) ? fallback : chosen
    }
}

/// Holds the one global shortcut. It is registered with macOS, so the app in front does not get the same keys.
@MainActor final class ShortcutKeeper {
    nonisolated private static let signature: OSType = 0x4F56_4355
    private static weak var current: ShortcutKeeper?
    private var registration: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var generation: UInt32 = 0
    private let action: () -> Void
    /// What to hold, also while it is let go of.
    private var wanted: Shortcut?
    private var isLetGo = false

    init(action: @escaping () -> Void) {
        self.action = action
        Self.current = self
    }

    /// Whether the shortcut works now. None turns the last one off.
    @discardableResult
    func hold(_ shortcut: Shortcut?) -> Bool {
        wanted = shortcut
        return register(isLetGo ? nil : shortcut)
    }

    /// While the settings wait for a new shortcut, the keys of the present one have to reach them instead of starting a session.
    static func letGo(_ isLetGo: Bool) {
        guard let current, current.isLetGo != isLetGo else { return }
        current.isLetGo = isLetGo
        current.hold(current.wanted)
    }

    private func register(_ shortcut: Shortcut?) -> Bool {
        if let registration { UnregisterEventHotKey(registration) }
        registration = nil
        guard let shortcut, !shortcut.isTakenBySystem, listen() else { return shortcut == nil }
        generation &+= 1
        let modifiers: [(NSEvent.ModifierFlags, Int)] = [(.control, controlKey), (.option, optionKey), (.shift, shiftKey), (.command, cmdKey)]
        let flags = modifiers.filter { shortcut.flags.contains($0.0) }.reduce(0) { $0 | $1.1 }
        return RegisterEventHotKey(UInt32(shortcut.code), UInt32(flags), EventHotKeyID(signature: Self.signature, id: generation),
                                   GetEventDispatcherTarget(), 0, &registration) == noErr
    }

    private func listen() -> Bool {
        guard handler == nil else { return true }
        var kind = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        return InstallEventHandler(GetEventDispatcherTarget(), { _, event, _ in
            var id = EventHotKeyID()
            guard let event, GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                                               MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr,
                  id.signature == ShortcutKeeper.signature else { return OSStatus(eventNotHandledErr) }
            let pressed = id.id
            DispatchQueue.main.async { MainActor.assumeIsolated { ShortcutKeeper.current?.pressed(pressed) } }
            return noErr
        }, 1, &kind, nil, &handler) == noErr
    }

    private func pressed(_ id: UInt32) { if id == generation, registration != nil { action() } }
}
