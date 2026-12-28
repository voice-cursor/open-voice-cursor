import Foundation
import LiveExecution
import OpenVoiceCursorCore
import Providers

/// The way to the model, whichever service runs it. A request goes in, commands come out as they are written.
nonisolated internal protocol EngineLink: AnyObject, Sendable {
    var isOpen: Bool { get }
    /// The session that uses the link from here on.
    func serve(onUnread: @escaping @MainActor @Sendable (String) -> Void, onClose: @escaping @MainActor @Sendable (Error) -> Void) async
    func request(_ body: EngineDesktopRequest) async throws -> EngineDesktopSocket.Responses
    /// Seconds to the other side and back, where the link can tell.
    func roundTrip() async -> Double?
    func close()
}

/// The service will not serve this session, and asking again would change nothing.
nonisolated internal struct EngineServiceRefusal: Error {
    internal let message: String
}

extension EngineDesktopSocket: EngineLink {
    nonisolated internal var isOpen: Bool { task.state == .running }
    nonisolated internal func close() { task.cancel(with: .goingAway, reason: nil) }

    internal func request(_ body: EngineDesktopRequest) async throws -> Responses {
        try await request(body, branch: ResponseBranch())
    }

    nonisolated internal func roundTrip() async -> Double? {
        let sent = ContinuousClock.now
        let failed = await withCheckedContinuation { done in
            let once = OnceFlag()
            task.sendPing { error in if once.take() { done.resume(returning: error != nil) } }
        }
        guard !failed else { return nil }
        let elapsed = sent.duration(to: .now).components
        return Double(elapsed.attoseconds) / 1e18 + Double(elapsed.seconds)
    }
}

/// A service that is asked with one HTTP request at a time and keeps nothing: each request carries the session again.
internal actor EngineServiceLink: EngineLink {
    private let client: ServiceClient
    private let pictures: Int?
    private let state = OnceFlag()
    private var onUnread: @MainActor @Sendable (String) -> Void = { _ in }
    private var onClose: @MainActor @Sendable (Error) -> Void = { _ in }

    internal init(_ config: ProviderConfig, transport: (any HTTPTransport)? = nil) throws {
        client = try ServiceClient(config: config, transport: transport)
        pictures = config.service.earlierPictures
    }

    nonisolated internal var isOpen: Bool { !state.isTaken }
    nonisolated internal func close() { _ = state.take() }
    nonisolated internal func roundTrip() async -> Double? { nil }

    internal func serve(onUnread: @escaping @MainActor @Sendable (String) -> Void,
                        onClose: @escaping @MainActor @Sendable (Error) -> Void) {
        (self.onUnread, self.onClose) = (onUnread, onClose)
    }

    internal func request(_ body: EngineDesktopRequest) async throws -> EngineDesktopSocket.Responses {
        try Task.checkCancellation()
        guard isOpen else { throw URLError(.networkConnectionLost) }
        let reply = client.stream(instructions: EngineDesktopRequest.actionInstructions, turns: body.turns(earlierPictures: pictures))
        let pipe = EngineDesktopSocket.Responses.makeStream()
        let onUnread = onUnread
        let reading = Task {
            var lines = DesktopLines(skipsWrapping: true)
            func hand(_ steps: [DesktopStep]) async {
                for step in steps { pipe.continuation.yield(.command(step)) }
                let unread = lines.takeUnread()
                if !unread.isEmpty { await MainActor.run { EngineDesktopSocket.report(unread, to: onUnread) } }
            }
            do {
                var isWhole = false
                for try await event in reply.events {
                    switch event {
                    case .delta(let text): await hand(try lines.read(text))
                    case .completed: isWhole = true
                    // The last line may be half a command, so it is left out.
                    case .truncated: throw DesktopReply.Failure.invalid
                    }
                }
                guard isWhole else { throw URLError(.networkConnectionLost) }
                await hand(try lines.read("\n"))
                pipe.continuation.yield(.completed(""))
                pipe.continuation.finish()
            } catch {
                pipe.continuation.finish(throwing: await self.judge(error))
            }
        }
        pipe.continuation.onTermination = { _ in
            reading.cancel()
            reply.cancel()
        }
        return pipe.stream
    }

    /// What can pass is tried again as after a lost connection. The rest ends the session with the reason.
    private func judge(_ error: Error) -> Error {
        guard let error = error as? ProviderError else { return error }
        switch error {
        case .cancelled: return CancellationError()
        case .network, .timeout, .streamEnded, .rateLimited, .server: return URLError(.networkConnectionLost)
        case .invalidResponse, .refused: return DesktopReply.Failure.invalid
        default:
            let refusal = EngineServiceRefusal(message: error.hint)
            Task { @MainActor [onClose] in onClose(refusal) }
            return refusal
        }
    }
}

/// Can be taken once, from any thread.
nonisolated internal final class OnceFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var taken = false
    internal var isTaken: Bool { lock.withLock { taken } }
    internal func take() -> Bool {
        lock.withLock {
            defer { taken = true }
            return !taken
        }
    }
}
