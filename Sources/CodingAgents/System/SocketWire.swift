import Darwin
import Foundation

/// A WebSocket over a Unix socket, which is how Codex's background service listens. Network.framework refuses that
/// pair, so the handshake and the frames are written here.
final class SocketWire: Wire {
    private let descriptor: Int32
    private var held = Data()

    init(path: String, seconds: Int) throws {
        descriptor = try Self.connect(path, seconds: seconds)
        do { try greet() } catch {
            close(descriptor)
            throw error
        }
    }

    deinit { close(descriptor) }

    func send(_ text: String) throws { try write(Self.frame(0x1, Data(text.utf8))) }

    func receive() throws -> String {
        var message = Data()
        while true {
            let (isLast, kind, content) = try frame()
            switch kind {
            case 0x8: throw AgentFailure.closed
            case 0x9: try write(Self.frame(0xA, content))
            case 0x0, 0x1, 0x2:
                message.append(content)
                if isLast { return String(decoding: message, as: UTF8.self) }
            default: continue
            }
        }
    }

    private static func connect(_ path: String, seconds: Int) throws -> Int32 {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        guard path.utf8.count < MemoryLayout.size(ofValue: address.sun_path) else { throw AgentFailure.closed }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path.utf8) }
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw AgentFailure.closed }
        var patience = timeval(tv_sec: seconds, tv_usec: 0), on: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &patience, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(descriptor, SOL_SOCKET, SO_SNDTIMEO, &patience, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        let size = socklen_t(MemoryLayout<sockaddr_un>.size)
        let result = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(descriptor, $0, size) } }
        guard result == 0 else {
            close(descriptor)
            throw AgentFailure.closed
        }
        return descriptor
    }

    private func greet() throws {
        let key = Data((0..<16).map { _ in UInt8.random(in: 0...255) }).base64EncodedString()
        try write(Data(("GET / HTTP/1.1\r\nHost: localhost\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
            + "Sec-WebSocket-Key: \(key)\r\nSec-WebSocket-Version: 13\r\n\r\n").utf8))
        while true {
            if let end = held.range(of: Data("\r\n\r\n".utf8)) {
                guard String(decoding: held[..<end.lowerBound], as: UTF8.self).hasPrefix("HTTP/1.1 101") else { throw AgentFailure.closed }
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

    private func fill() throws {
        var chunk = [UInt8](repeating: 0, count: 65_536)
        let count = recv(descriptor, &chunk, chunk.count, 0)
        guard count > 0 else { throw count < 0 && errno == EAGAIN ? AgentFailure.timedOut : .closed }
        held.append(contentsOf: chunk[..<count])
    }

    private func write(_ data: Data) throws {
        var sent = 0
        while sent < data.count {
            let count = data.withUnsafeBytes { Darwin.send(descriptor, $0.baseAddress?.advanced(by: sent), data.count - sent, 0) }
            guard count > 0 else { throw count < 0 && errno == EAGAIN ? AgentFailure.timedOut : .closed }
            sent += count
        }
    }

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
