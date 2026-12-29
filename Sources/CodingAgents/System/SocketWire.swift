import Foundation

/// A WebSocket over a program's input and output. Codex's background service speaks it on a socket of its own, and
/// `codex app-server proxy` passes the bytes on. No Apple framework takes a WebSocket that is not a network connection.
final class SocketWire: Wire {
    private let pipe: ProcessPipe
    private var held = Data()

    init(_ pipe: ProcessPipe) throws {
        self.pipe = pipe
        try greet()
    }

    func send(_ text: String) throws { try pipe.write(Self.frame(0x1, Data(text.utf8))) }

    func receive() throws -> String {
        var message = Data()
        while true {
            let (isLast, kind, content) = try frame()
            switch kind {
            case 0x8: throw AgentFailure.closed
            case 0x9: try pipe.write(Self.frame(0xA, content))
            case 0x0, 0x1, 0x2:
                message.append(content)
                if isLast { return String(decoding: message, as: UTF8.self) }
            default: continue
            }
        }
    }

    private func greet() throws {
        let key = Data((0..<16).map { _ in UInt8.random(in: 0...255) }).base64EncodedString()
        try pipe.write(Data(("GET / HTTP/1.1\r\nHost: localhost\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
            + "Sec-WebSocket-Key: \(key)\r\nSec-WebSocket-Version: 13\r\n\r\n").utf8))
        while true {
            if let end = held.range(of: Data("\r\n\r\n".utf8)) {
                // A login shell on another computer may have printed something first.
                guard String(decoding: held[..<end.lowerBound], as: UTF8.self).contains("HTTP/1.1 101") else { throw AgentFailure.closed }
                held.removeSubrange(..<end.upperBound)
                return
            }
            guard held.count < 16_384 else { throw AgentFailure.closed }
            try fill()
        }
    }

    private func frame() throws -> (isLast: Bool, kind: UInt8, content: Data) {
        let head = try take(2)
        var length = Int(head[1] & 0x7F)
        if length > 125 { length = try take(length == 126 ? 2 : 8).reduce(0) { $0 << 8 | Int($1) } }
        guard (0...64_000_000).contains(length) else { throw AgentFailure.closed }
        // A server never masks its frames.
        return (head[0] & 0x80 != 0, head[0] & 0x0F, Data(try take(length)))
    }

    private func take(_ count: Int) throws -> [UInt8] {
        while held.count < count { try fill() }
        defer { held.removeFirst(count) }
        return [UInt8](held.prefix(count))
    }

    private func fill() throws { held.append(try pipe.read()) }

    /// One whole message, masked, as the standard asks of the side that connects.
    static func frame(_ kind: UInt8, _ content: Data) -> Data {
        var frame = Data([0x80 | kind])
        func big(_ bytes: Int) -> [UInt8] { (0..<bytes).reversed().map { UInt8(truncatingIfNeeded: content.count >> ($0 * 8)) } }
        switch content.count {
        case ...125: frame.append(0x80 | UInt8(content.count))
        case ...0xFFFF: frame.append(contentsOf: [0x80 | 126] + big(2))
        default: frame.append(contentsOf: [0x80 | 127] + big(8))
        }
        let mask = (0..<4).map { _ in UInt8.random(in: 0...255) }
        return frame + mask + content.enumerated().map { $0.element ^ mask[$0.offset % 4] }
    }
}
