import AppKit
import Carbon

/// Which key types a character on the user's keyboard. Shortcuts use the keyboard layout macOS keeps for
/// them (the ASCII-capable one), so cmd+z presses the key that types z there, wherever it is.
@MainActor
internal enum EngineKeyLayout {
    private static var cache: (source: String, codes: [Character: CGKeyCode])?

    /// The characters a key name stands for. Every other name is a key without a character.
    private static let characters: [String: Character] = [
        "equal": "=", "minus": "-", "right_bracket": "]", "left_bracket": "[", "quote": "'",
        "semicolon": ";", "backslash": "\\", "comma": ",", "slash": "/", "period": ".", "grave": "`",
        "[": "[", "]": "]"
    ]

    /// The key code for a key name. Nil when the current layout has no key for its character.
    internal static func code(_ name: String) -> CGKeyCode? {
        let character: Character?
        if name.count == 1, let single = name.first, single.isLetter || single.isNumber {
            character = single
        } else {
            character = characters[name]
        }
        guard let character else { return fixed[name] ?? KeyCodes.keyCodes[name] }
        return layout()[character]
    }

    private static let fixed: [String: CGKeyCode] = [
        "f13": 105, "f14": 107, "f15": 113, "f16": 106, "f17": 64, "f18": 79, "f19": 80, "f20": 90,
        "numpad_decimal": 65, "numpad_multiply": 67, "numpad_plus": 69, "numpad_divide": 75, "numpad_enter": 76,
        "numpad_minus": 78, "numpad0": 82, "numpad1": 83, "numpad2": 84, "numpad3": 85, "numpad4": 86, "numpad5": 87,
        "numpad6": 88, "numpad7": 89, "numpad8": 91, "numpad9": 92
    ]

    private static func layout() -> [Character: CGKeyCode] {
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue() else {
            return [:]
        }
        let identifier = property(source, kTISPropertyInputSourceID).map {
            Unmanaged<CFString>.fromOpaque($0).takeUnretainedValue() as String
        } ?? ""
        if let cache, cache.source == identifier { return cache.codes }
        guard let raw = property(source, kTISPropertyUnicodeKeyLayoutData) else { return [:] }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        var codes: [Character: CGKeyCode] = [:]
        data.withUnsafeBytes { buffer in
            guard let layout = buffer.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return }
            // Ascending, so a key of the main block wins over the keypad key that types the same digit.
            for code in 0..<128 {
                var dead: UInt32 = 0
                var length = 0
                var units = [UniChar](repeating: 0, count: 4)
                let status = UCKeyTranslate(layout, UInt16(code), UInt16(kUCKeyActionDown), 0, UInt32(LMGetKbdType()),
                                            OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, 4, &length, &units)
                guard status == noErr, length == 1,
                      let text = String(utf16CodeUnits: units, count: length).lowercased().first,
                      codes[text] == nil else { continue }
                codes[text] = CGKeyCode(code)
            }
        }
        cache = (identifier, codes)
        return codes
    }

    private static func property(_ source: TISInputSource, _ key: CFString) -> UnsafeMutableRawPointer? {
        TISGetInputSourceProperty(source, key)
    }
}
