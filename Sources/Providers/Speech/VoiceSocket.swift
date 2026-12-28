import Foundation

// MARK: Parts

/// A WebSocket to a service. The key travels in the handshake only; redirects are refused.
final class VoiceSocket: VoiceWire, @unchecked Sendable {
    private let session: URLSession
    private let task: URLSessionWebSocketTask

    init(_ request: URLRequest) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        session = URLSession(configuration: configuration, delegate: RedirectBlocker(), delegateQueue: nil)
        task = session.webSocketTask(with: request)
        task.maximumMessageSize = 1 << 20
        task.resume()
    }

    func send(_ frame: VoiceFrame) async throws {
        do {
            switch frame {
            case .text(let text): try await task.send(.string(text))
            case .sound(let data): try await task.send(.data(data))
            }
        } catch { throw mapped(error) }
    }

    func receive() async throws -> String {
        do {
            switch try await task.receive() {
            case .string(let text): return text
            // Google sends its JSON as data.
            case .data(let data): return String(decoding: data, as: UTF8.self)
            @unknown default: return ""
            }
        } catch { throw mapped(error) }
    }

    func reach() async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            let once = Once()
            task.sendPing { [self] error in
                guard once.first() else { return }
                if let error { done.resume(throwing: mapped(error)) } else { done.resume() }
            }
        }
    }

    func close() {
        task.cancel(with: .normalClosure, reason: nil)
        session.invalidateAndCancel()
    }

    private func mapped(_ error: Error) -> ProviderError {
        if let status = (task.response as? HTTPURLResponse)?.statusCode, status >= 300 {
            return ProviderError.from(status: status, headers: [:], body: Data())
        }
        // Google refuses a key after the handshake.
        if task.closeCode == .policyViolation || task.closeCode == .invalidFramePayloadData { return .badRequest(status: task.closeCode.rawValue) }
        let mapped = ProviderError.from(error)
        return mapped == .network && task.closeCode != .invalid ? .streamEnded : mapped
    }

    /// The system can answer a ping twice when the connection ends.
    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var isUsed = false
        func first() -> Bool { lock.withLock { defer { isUsed = true }; return !isUsed } }
    }
}
