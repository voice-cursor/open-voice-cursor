import Foundation

/// Many open models are trained to call tools and slip back into that form, or put brackets around a point. A call that says
/// the same as one command is read as that command, by the same decoder and its checks. Nothing is filled in or guessed.
internal enum DesktopToolCall {
    /// `["click",[500,986]]` for `["click",500,986]`.
    static func flat(_ line: String) -> DesktopStep? {
        guard let parts = json(line) as? [Any], let name = parts.first as? String else { return nil }
        return step(name, parts.dropFirst().flatMap { value -> [Any] in value as? [NSNumber] ?? [value] })
    }

    /// `["move",165,120] ["click",165,120]`: whole commands with only spaces between them, in their order. Nil when any part
    /// is not a command, so that a line is never carried out in part.
    static func several(_ line: String) -> [DesktopStep]? {
        var steps: [DesktopStep] = [], start: String.Index?, depth = 0, isText = false, isEscaped = false
        for index in line.indices {
            let character = line[index]
            if isText {
                if isEscaped { isEscaped = false } else { (isEscaped, isText) = (character == "\\", character != "\"") }
                continue
            }
            switch character {
            case "[":
                if depth == 0 { start = index }
                depth += 1
            case "]":
                depth -= 1
                guard depth >= 0 else { return nil }
                guard depth == 0, let first = start else { continue }
                let part = String(line[first...index])
                guard let step = (try? JSONDecoder().decode(DesktopStep.self, from: Data(part.utf8))) ?? flat(part) else { return nil }
                steps.append(step)
            default:
                guard depth > 0 || character.isWhitespace else { return nil }
                isText = character == "\""
            }
        }
        return depth == 0 && steps.count > 1 ? steps : nil
    }

    /// What stands between `<tool_call>` and `</tool_call>`: either `{"name":"click","arguments":{"x":500,"y":986}}` or
    /// `<function=click><parameter=point>[500, 986]</parameter></function>`.
    static func step(in call: String) -> DesktopStep? {
        if let object = json(call) as? [String: Any], let name = object["name"] as? String {
            guard let named = object["arguments"] as? [String: Any] else { return step(name, []) }
            if named.count == 1, let only = named.first { return step(name, only.value as? [NSNumber] ?? [only.value]) }
            // An object has no order. Only the parts of a point say by their names where they belong.
            let order = ["x", "y", "x2", "y2"]
            guard Set(named.keys).isSubset(of: order) else { return nil }
            return step(name, order.compactMap { named[$0] })
        }
        guard let head = call.prefixMatch(of: #/\s*<function=(\w+)>/#), call.matches(of: #/<function=/#).count == 1 else { return nil }
        let words = call[head.range.upperBound...].matches(of: #/(?s)<parameter=[^>]*>\n?(.*?)\n?</parameter>/#).map { String($0.1) }
        let values = words.flatMap { word -> [Any] in
            guard let value = json(word) else { return [word] }
            return value as? [NSNumber] ?? [value]
        }
        // A text to type can look like a number.
        return step(String(head.1), values) ?? step(String(head.1), words)
    }

    private static func step(_ name: String, _ values: [Any]) -> DesktopStep? {
        guard JSONSerialization.isValidJSONObject([name] + values), let data = try? JSONSerialization.data(withJSONObject: [name] + values)
        else { return nil }
        return try? JSONDecoder().decode(DesktopStep.self, from: data)
    }

    private static func json(_ text: String) -> Any? {
        try? JSONSerialization.jsonObject(with: Data(text.utf8), options: .fragmentsAllowed)
    }
}
