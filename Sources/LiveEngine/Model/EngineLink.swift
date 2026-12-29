import Foundation
import LiveExecution
import Providers

/// The way to the model, whichever service runs it. A request goes in, commands come out as they are written.
nonisolated internal protocol EngineLink: AnyObject, Sendable {
    var isOpen: Bool { get }
    /// Several requests can go on from the same reply. Otherwise a reply is used up by the first one.
    var branches: Bool { get }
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
    nonisolated internal var branches: Bool { true }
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

/// A service that is asked over HTTP. Most keep nothing, so each request carries the session again. Anthropic keeps it for a few
/// minutes as a message thread, and a request then carries only what is new.
internal actor EngineServiceLink: EngineLink {
    private let client: ServiceClient
    private let pictures: Int?
    private let isLocal: Bool
    private var usesThreads: Bool
    /// Threads that could not go on, with none that did in between.
    private var lostThreads = 0
    private let state = OnceFlag()
    private var onUnread: @MainActor @Sendable (String) -> Void = { _ in }
    private var onClose: @MainActor @Sendable (Error) -> Void = { _ in }

    internal init(_ config: ProviderConfig, transport: (any HTTPTransport)? = nil) throws {
        client = try ServiceClient(config: config, transport: transport)
        pictures = config.service.earlierPictures
        isLocal = config.service.isLocal
        usesThreads = config.service.keepsThreads
    }

    nonisolated internal var isOpen: Bool { !state.isTaken }
    nonisolated internal var branches: Bool { false }
    nonisolated internal func close() { _ = state.take() }
    nonisolated internal func roundTrip() async -> Double? { nil }

    internal func serve(onUnread: @escaping @MainActor @Sendable (String) -> Void,
                        onClose: @escaping @MainActor @Sendable (Error) -> Void) {
        (self.onUnread, self.onClose) = (onUnread, onClose)
    }

    internal func request(_ body: EngineDesktopRequest) async throws -> EngineDesktopSocket.Responses {
        try Task.checkCancellation()
        guard isOpen else { throw URLError(.networkConnectionLost) }
        if body.options.previous != nil, !usesThreads { throw EngineDesktopSocket.SessionGone() }
        let pipe = EngineDesktopSocket.Responses.makeStream(), begun = OnceFlag(), left = OnceFlag()
        let reading = Task {
            do {
                try await read(body, into: pipe.continuation, begun: begun, left: left)
                pipe.continuation.finish()
            } catch { pipe.continuation.finish(throwing: judge(error)) }
        }
        pipe.continuation.onTermination = { [isLocal] _ in
            _ = left.take()
            // The task can end with a command while the reply is still open. Its last words are the count of what it used.
            guard begun.isTaken, !isLocal else { return reading.cancel() }
            Task {
                try? await Task.sleep(for: .seconds(5))
                reading.cancel()
            }
        }
        return pipe.stream
    }

    private func read(_ body: EngineDesktopRequest, into pipe: EngineDesktopSocket.Responses.Continuation, begun: OnceFlag,
                      left: OnceFlag) async throws {
        let previous = body.options.previous
        let thread = usesThreads ? previous.map { MessageThread.after($0) } ?? .new : nil
        let reply = client.stream(instructions: body.options.instructions, turns: body.turns(earlierPictures: pictures), thread: thread)
        do {
            try await withTaskCancellationHandler {
                try await take(reply, round: body.options.round, into: pipe, begun: begun, left: left)
            } onCancel: { reply.cancel() }
            if thread != nil, previous != nil { lostThreads = 0 }
        } catch ProviderError.threadRefused {
            // The whole session starts another thread. Where that is refused, or lost again at once, it goes on without threads.
            guard previous == nil else {
                lostThreads += 1
                if lostThreads > 1 { usesThreads = false }
                throw EngineDesktopSocket.SessionGone()
            }
            usesThreads = false
            try await read(body, into: pipe, begun: begun, left: left)
        }
    }

    private func take(_ reply: ModelStream, round: Int, into pipe: EngineDesktopSocket.Responses.Continuation, begun: OnceFlag,
                      left: OnceFlag) async throws {
        var lines = DesktopLines(skipsWrapping: true), isWhole = false, name = ""
        let onUnread = onUnread
        func hand(_ steps: [DesktopStep]) async {
            for step in steps {
                _ = begun.take()
                pipe.yield(.command(step))
            }
            let unread = lines.takeUnread()
            if !unread.isEmpty, !left.isTaken { await MainActor.run { EngineDesktopSocket.report(unread, to: onUnread) } }
        }
        for try await event in reply.events {
            switch event {
            case .named(let id): if usesThreads { name = id }
            case .delta(let text): await hand(try lines.read(text))
            case .counted(let usage): await MainActor.run { EngineTrace.record(usage, round: round) }
            case .completed: isWhole = true
            // The last line may be half a command, so it is left out.
            case .truncated: throw DesktopReply.Failure.invalid
            }
        }
        guard isWhole else { throw URLError(.networkConnectionLost) }
        await hand(try lines.read("\n"))
        pipe.yield(.completed(name))
    }

    /// What can pass is tried again as after a lost connection. The rest ends the session with the reason.
    private func judge(_ error: Error) -> Error {
        guard let error = error as? ProviderError else { return error }
        switch error {
        case .threadRefused: return EngineDesktopSocket.SessionGone()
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
