import Foundation

/// Incremental Server-Sent Events parser. Accepts chunks split anywhere (including inside a
/// UTF-8 sequence or between CR and LF) and returns complete events only. A trailing event
/// without its terminating blank line is discarded, as the SSE specification requires.
public struct SSEParser: Sendable {
    public struct Event: Sendable, Equatable {
        public let name: String?
        public let data: String
    }

    public let maxLineBytes: Int
    private var pending = Data()
    private var dataLines: [String] = []
    private var name: String?
    private var sawCR = false

    public init(maxLineBytes: Int = 1 << 20) { self.maxLineBytes = maxLineBytes }

    public mutating func feed(_ chunk: Data) throws -> [Event] {
        var events: [Event] = []
        for byte in chunk {
            if sawCR {
                sawCR = false
                if byte == 0x0A { continue }
            }
            if byte == 0x0A || byte == 0x0D {
                sawCR = byte == 0x0D
                if let e = line(pending) { events.append(e) }
                pending.removeAll(keepingCapacity: true)
                continue
            }
            pending.append(byte)
            if pending.count > maxLineBytes { throw ProviderError.invalidResponse("A stream line was too long.") }
        }
        return events
    }

    private mutating func line(_ raw: Data) -> Event? {
        if raw.isEmpty {
            defer { dataLines = []; name = nil }
            guard !dataLines.isEmpty else { return nil }
            return Event(name: name, data: dataLines.joined(separator: "\n"))
        }
        let text = String(decoding: raw, as: UTF8.self)
        if text.hasPrefix(":") { return nil }
        let field: Substring
        var value: Substring
        if let colon = text.firstIndex(of: ":") {
            field = text[..<colon]
            value = text[text.index(after: colon)...]
            if value.hasPrefix(" ") { value = value.dropFirst() }
        } else {
            field = Substring(text)
            value = ""
        }
        switch field {
        case "data": dataLines.append(String(value))
        case "event": name = String(value)
        default: break
        }
        return nil
    }
}
