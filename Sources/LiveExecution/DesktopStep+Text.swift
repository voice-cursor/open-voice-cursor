import Foundation

extension DesktopStep {
    internal static func literal(_ value: String) throws -> String {
        guard !value.isEmpty, value.utf8.count <= DesktopReply.maximumCommandBytes,
              value.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil else {
            throw DesktopReply.Failure.invalid
        }
        return value
    }

    /// Words for a person to read or hear: several lines are ordinary, control characters are not.
    internal static func prose(_ value: String) throws -> String {
        let allowed = CharacterSet(charactersIn: "\n\t")
        guard !value.isEmpty, value.utf8.count <= DesktopReply.maximumCommandBytes,
              value.rangeOfCharacter(from: CharacterSet.controlCharacters.subtracting(allowed)) == nil else {
            throw DesktopReply.Failure.invalid
        }
        return value
    }

    internal static func text(_ name: String, value: String) throws -> Self {
        if name == "write" || name == "text" || name == "dictate" {
            let allowed = CharacterSet(charactersIn: "\n\r\t")
            guard !value.isEmpty, value.utf8.count <= DesktopReply.maximumCommandBytes,
                  value.rangeOfCharacter(from: CharacterSet.controlCharacters.subtracting(allowed)) == nil else {
                throw DesktopReply.Failure.invalid
            }
            return name == "dictate" ? .dictate(value) : .write(value)
        }
        switch name {
        case "delegate": return .delegate(try prose(value))
        case "answer": return .answer(try prose(value))
        case "unfinished": return .unfinished(try prose(value))
        case "ask": return .ask(try prose(value))
        default: break
        }
        return try command(name, value: value)
    }

    private static func command(_ name: String, value: String) throws -> Self {
        _ = try literal(value)
        switch name {
        case "key", "press":
            guard let chord = DesktopKeyboard().normalized(value) else { throw DesktopReply.Failure.invalid }
            return .key(chord)
        case "open" where !value.contains("/") && !value.contains(":"): return .open(value)
        default: return try statement(name, value: value)
        }
    }

    private static func statement(_ name: String, value: String) throws -> Self {
        switch name {
        case "delegate": return .delegate(value)
        case "task": return .task(value)
        case "title": return .title(value)
        case "answer": return .answer(value)
        case "ask": return .ask(value)
        default: throw DesktopReply.Failure.invalid
        }
    }
}
