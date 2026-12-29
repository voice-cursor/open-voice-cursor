import Darwin
import Foundation
import Security

/// The Unix socket under ChromeLink: accepts only Chrome's native messaging relay and
/// frames messages as Chrome does (UInt32 length in native byte order, then UTF-8 JSON).
/// Ported from VoiceCursor (`QuickActionBrowserSocket`), which speaks to the same extension.
nonisolated enum ChromeSocket {
    enum Failure: Error { case socket(Int32), pathTooLong }

    static let maxFrame = 64 * 1024 * 1024

    /// Mutable state lives on `queue` only; the class is shared across that queue and its owner,
    /// which only calls `send`, `resume` and sets the callbacks before `resume`.
    final class Connection: @unchecked Sendable {
        var onMessage: (@Sendable (Data) -> Void)?
        var onClose: (@Sendable () -> Void)?
        private let descriptor: Int32
        private let queue: DispatchQueue
        private var source: DispatchSourceRead?
        private var buffer = Data()
        private var closed = false

        init(fd descriptor: Int32, queue: DispatchQueue) {
            self.descriptor = descriptor
            self.queue = queue
        }

        func resume() {
            queue.async { [self] in
                let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
                source.setEventHandler { [weak self] in self?.readAvailable() }
                source.setCancelHandler { [descriptor] in Darwin.close(descriptor) }
                self.source = source
                source.resume()
            }
        }

        func send(_ payload: Data) {
            queue.async { [self] in
                guard !closed else { return }
                var length = UInt32(payload.count)
                var frame = Data(bytes: &length, count: 4)
                frame.append(payload)
                frame.withUnsafeBytes { raw in
                    var offset = 0
                    while offset < raw.count {
                        let written = Darwin.write(descriptor, raw.baseAddress! + offset, raw.count - offset)
                        if written <= 0 {
                            if written < 0 && errno == EINTR { continue }
                            break
                        }
                        offset += written
                    }
                }
            }
        }

        private func readAvailable() {
            var chunk = [UInt8](repeating: 0, count: 64 * 1024)
            let count = Darwin.read(descriptor, &chunk, chunk.count)
            guard count > 0 else { return close() }
            buffer.append(contentsOf: chunk[0..<count])
            while buffer.count >= 4 {
                let length = buffer.prefix(4).withUnsafeBytes { Int($0.loadUnaligned(as: UInt32.self)) }
                guard length <= maxFrame else { return close() }
                guard buffer.count >= 4 + length else { break }
                let message = buffer.subdata(in: buffer.startIndex + 4 ..< buffer.startIndex + 4 + length)
                buffer.removeSubrange(buffer.startIndex ..< buffer.startIndex + 4 + length)
                onMessage?(message)
            }
        }

        /// Ends the connection from this side, as when another Chrome profile takes over.
        func shutdown() {
            queue.async { [self] in close() }
        }

        private func close() {
            guard !closed else { return }
            closed = true
            source?.cancel()
            onClose?()
        }
    }

    /// Accepts on its own queue; the socket file is recreated, owner-only, on every start.
    final class Listener: @unchecked Sendable {
        private let source: DispatchSourceRead

        init(path: String, onConnection: @escaping @Sendable (Connection) -> Void) throws {
            var address = sockaddr_un()
            address.sun_family = sa_family_t(AF_UNIX)
            let bytes = Array(path.utf8)
            guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { throw Failure.pathTooLong }
            withUnsafeMutableBytes(of: &address.sun_path) { raw in
                raw.copyBytes(from: bytes)
                raw[bytes.count] = 0
            }
            unlink(path)
            let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
            guard descriptor >= 0 else { throw Failure.socket(errno) }
            let bound = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
                }
            }
            guard bound == 0, chmod(path, 0o600) == 0, listen(descriptor, 8) == 0 else {
                let code = errno
                Darwin.close(descriptor)
                throw Failure.socket(code)
            }
            let queue = DispatchQueue(label: "io.github.withalignai.openvoicecursor.chrome")
            source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
            source.setEventHandler {
                let client = accept(descriptor, nil, nil)
                guard client >= 0 else { return }
                guard Peer.isChromeRelay(socket: client) else {
                    Darwin.close(client)
                    return
                }
                onConnection(Connection(fd: client, queue: queue))
            }
            source.setCancelHandler { Darwin.close(descriptor) }
            source.resume()
        }

        deinit { source.cancel() }
    }

    /// The connecting process must be /usr/bin/nc started by Google-signed Chrome: the host script
    /// execs nc, and Chrome starts the host only for the extension the manifest allows.
    enum Peer {
        static let chromeRequirement = "anchor apple generic and certificate leaf[subject.OU] = \"EQHXZ8M8AV\""

        static func isChromeRelay(socket: Int32) -> Bool {
            var pid: pid_t = 0
            var length = socklen_t(MemoryLayout<pid_t>.size)
            guard getsockopt(socket, SOL_LOCAL, LOCAL_PEERPID, &pid, &length) == 0, pid > 0,
                  path(of: pid) == "/usr/bin/nc", let parent = parent(of: pid) else { return false }
            return isSigned(pid: parent, requirement: chromeRequirement)
        }

        static func path(of pid: pid_t) -> String? {
            var buffer = [CChar](repeating: 0, count: 4096)
            guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
            return String(cString: buffer)
        }

        static func parent(of pid: pid_t) -> pid_t? {
            var info = proc_bsdinfo()
            let size = Int32(MemoryLayout<proc_bsdinfo>.size)
            guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
            return pid_t(info.pbi_ppid)
        }

        static func isSigned(pid: pid_t, requirement text: String) -> Bool {
            var code: SecCode?
            let attributes = [kSecGuestAttributePid: pid] as CFDictionary
            var requirement: SecRequirement?
            guard SecCodeCopyGuestWithAttributes(nil, attributes, [], &code) == errSecSuccess, let code,
                  SecRequirementCreateWithString(text as CFString, [], &requirement) == errSecSuccess,
                  let requirement else { return false }
            return SecCodeCheckValidity(code, [], requirement) == errSecSuccess
        }
    }
}
