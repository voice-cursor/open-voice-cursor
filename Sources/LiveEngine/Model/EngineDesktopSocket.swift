import Foundation
import LiveExecution
import Providers
import os

/// One reader routes interleaved events. Each wire stream owns a separate parser and bounded sink.
/// Neither encoding nor transport events need access to the desktop or the main actor.
internal actor EngineDesktopSocket {
    internal enum Outcome: Sendable { case completed, discarded }
    /// The connection no longer holds the reply this request continued from.
    internal struct SessionGone: Error {}

    internal enum Output: Sendable {
        case command(DesktopStep)
        case completed(String)
    }

    internal typealias Responses = AsyncThrowingStream<Output, Error>

    private struct Pending: Sendable {
        internal let ticket: UUID
        internal let owner: ResponseBranch
        internal let round: Int
        internal let drained: (@MainActor @Sendable (Outcome) -> Void)?
        internal let preview: (@MainActor @Sendable (DesktopStep) -> Void)?
        internal let deadline: Task<Void, Never>
        internal let sink: Responses.Continuation
        internal var reply = DesktopReply()
        internal var lastActivity = ContinuousClock.now
        internal var first = true
        internal var accepted = false
    }

    internal let task: URLSessionWebSocketTask
    private var onClose: @MainActor @Sendable (Error) -> Void = { _ in }
    /// A line of a reply that could not be read, as the model is told about it.
    private var onUnread: @MainActor @Sendable (String) -> Void = { _ in }
    /// The request that holds only the instructions, while its empty reply is on the way.
    private var warming: (wire: ResponseBranch, done: CheckedContinuation<String?, Never>)?
    private var streams = DesktopStreams()
    private var pending: [ResponseBranch: Pending] = [:]
    private var reader: Task<Void, Never>?
    private var failure: Error?
    private let log = Logger(subsystem: "io.github.withalignai.openvoicecursor", category: "engine")

    internal init(_ socket: URLSessionWebSocketTask) { task = socket }

    /// The session that uses the connection. One opened ahead has none at first.
    internal func serve(onUnread: @escaping @MainActor @Sendable (String) -> Void,
                        onClose: @escaping @MainActor @Sendable (Error) -> Void) {
        self.onUnread = onUnread
        self.onClose = onClose
        if let failure { Task { @MainActor in onClose(failure) } }
    }

    /// Sends the instructions ahead. Returns the reply the first request can go on from, or nil.
    internal func warmUp(_ settings: EngineSettings) async -> String? {
        let wire = ResponseBranch()
        guard failure == nil, warming == nil,
              let body = try? EngineDesktopRequest.warmUp(settings), let payload = try? wire.wrap(body) else { return nil }
        startReader()
        let limit = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled { await self?.warmed(nil) }
        }
        defer { limit.cancel() }
        return await withCheckedContinuation { done in
            warming = (wire, done)
            Task {
                do { try await task.send(.string(payload)) } catch { disconnect(error) }
            }
        }
    }

    private func warmed(_ response: String?) {
        warming?.done.resume(returning: response)
        warming = nil
    }

    private struct Event: Decodable {
        struct Response: Decodable { let id: String }
        let type: String
        let response: Response?
    }

    /// Whether the other side still answers. A connection can have died without a word, and a request sent on it
    /// would cost far more than opening a new one.
    internal func answers() async -> Bool {
        guard failure == nil, task.state == .running else { return false }
        startReader()
        return await withCheckedContinuation { done in
            let once = OSAllocatedUnfairLock(initialState: false)
            @Sendable func finish(_ alive: Bool) {
                let isFirst = once.withLock { over in
                    defer { over = true }
                    return !over
                }
                if isFirst { done.resume(returning: alive) }
            }
            task.sendPing { finish($0 == nil) }
            Task {
                try? await Task.sleep(for: .milliseconds(700))
                finish(false)
            }
        }
    }

    internal func request(_ body: EngineDesktopRequest, branch: ResponseBranch,
                          drained: (@MainActor @Sendable (Outcome) -> Void)? = nil,
                          preview: (@MainActor @Sendable (DesktopStep) -> Void)? = nil) async throws -> Responses {
        try Task.checkCancellation()
        if let failure { throw failure }
        let wire = try streams.acquire(for: branch, purpose: body.options.purpose)
        let payload: String
        do {
            payload = try body.encoded(for: wire)
        } catch {
            streams.complete(wire)
            throw error
        }
        let stream = Responses.makeStream()
        let ticket = UUID()
        let deadline = Task { [weak self] in
            var delay = Swift.Duration.seconds(15)
            while !Task.isCancelled {
                do { try await Task.sleep(for: delay) } catch { return }
                guard let remaining = await self?.idleTimeout(wire, ticket: ticket) else { return }
                delay = remaining
            }
        }
        pending[wire] = Pending(ticket: ticket, owner: branch, round: body.options.round, drained: drained, preview: preview,
                                deadline: deadline, sink: stream.continuation)
        if pending.count > 1 {
            log.notice("Desktop parallel pending=\(self.pending.count, privacy: .public)")
        }
        startReader()
        // On a half-open connection the send itself never returns, and the reply deadline above cannot reach
        // a request that has not been handed back yet.
        // A send that has not gone out in the same 15 s closes the connection, so the session reconnects.
        let sending = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(15)) } catch { return }
            await self?.disconnect(URLError(.timedOut))
        }
        defer { sending.cancel() }
        do {
            try await task.send(.string(payload))
        } catch {
            disconnect(error)
            throw error
        }
        try Task.checkCancellation()
        return stream.stream
    }

    private func startReader() {
        if reader == nil {
            reader = Task { [weak self, task] in
                do {
                    while !Task.isCancelled {
                        let incoming = try await task.receive()
                        guard let self else { return }
                        guard case .string(let text) = incoming else { throw DesktopReply.Failure.invalid }
                        try await self.receive(text)
                    }
                } catch {
                    await self?.disconnect(error)
                }
            }
        }
    }

    private func idleTimeout(_ wire: ResponseBranch, ticket: UUID) -> Swift.Duration? {
        guard let current = pending[wire], current.ticket == ticket else { return nil }
        let remaining = Swift.Duration.seconds(15) - current.lastActivity.duration(to: .now)
        if remaining > .zero { return remaining }
        retire(wire, error: URLError(.timedOut))
        return nil
    }

    private func retire(_ wire: ResponseBranch, error: Error) {
        guard let current = pending.removeValue(forKey: wire) else { return }
        current.deadline.cancel()
        if let drained = current.drained { Task { @MainActor in drained(.discarded) } }
        let category: String
        switch error {
        case let failure as URLError: category = "url_\(failure.errorCode)"
        case is DecodingError: category = "decode"
        case is DesktopReply.Failure: category = "response"
        case is CancellationError: category = "cancel"
        default: category = "stream"
        }
        log.notice("Desktop stream retired reason=\(category, privacy: .public)")
        streams.retire(wire)
        current.sink.finish(throwing: error)
    }

    private func receive(_ message: String) throws {
        try EngineUsageLimit.check(message)
        let wire = try ResponseBranch.source(of: message)
        if let warming, warming.wire == wire {
            let event = try JSONDecoder().decode(Event.self, from: Data(message.utf8))
            switch event.type {
            case "response.completed": warmed(event.response?.id)
            case "error", "response.failed", "response.incomplete": warmed(nil)
            default: break
            }
            return
        }
        guard var current = pending[wire] else { return }
        if !current.accepted {
            current.accepted = true
            Task { @MainActor in EngineTrace.record("accepted") }
        }
        do {
            let steps = try current.reply.read(message)
            reportUnread(current.reply.takeUnread())
            current.lastActivity = .now
            if current.first, let lead = steps.first, let preview = current.preview {
                Task { @MainActor in preview(lead) }
            }
            observe(steps, current: &current)
            try forward(steps, to: current)
            if current.reply.completedID != nil, let usage = TokenUsage(responsesEvent: message) {
                Task { @MainActor [round = current.round] in EngineTrace.record(usage, round: round) }
            }
            conclude(wire, current: current)
        } catch {
            let detail = String(message.prefix(500))
            Task { @MainActor in EngineTrace.record("replyfail", ["event": detail, "error": String(describing: error)]) }
            retire(wire, error: detail.contains("previous_response_not_found") ? SessionGone() : error)
        }
    }

    private func reportUnread(_ unread: [String]) {
        guard !unread.isEmpty else { return }
        Task { @MainActor [onUnread] in Self.report(unread, to: onUnread) }
    }

    @MainActor internal static func report(_ unread: [String], to onUnread: @MainActor (String) -> Void) {
        for line in unread {
            let text = line.trimmingCharacters(in: .whitespacesAndNewlines)
            // An empty command asks for nothing.
            if text.isEmpty || text == "[]" { continue }
            // Only the line it cannot read is skipped, and the model is told; the rest of
            // the reply goes on.
            EngineTrace.record("badline", ["line": line])
            var note = "Invalid command, not carried out: " + text
            if let usage = usage(text) { note += ". Use " + usage }
            onUnread(note)
        }
    }

    /// How a command is written, for a line that names it but could not be read.
    nonisolated private static func usage(_ line: String) -> String? {
        guard let data = line.data(using: .utf8),
              let array = try? JSONSerialization.jsonObject(with: data) as? [Any],
              let name = array.first as? String else { return "one compact JSON array per line." }
        let forms = [
            "click": #"["click",x,y] with integer picture pixels."#,
            "move": #"["move",x,y] or ["move",x,y,speed]; absolute coordinates must be within the picture."#,
            "scroll": #"["scroll",x,y,dy] or ["scroll",x,y,dy,dx] with integer pixels."#,
            "wait": #"["wait",t] with one finite, nonnegative monotonic reference timestamp in seconds."#,
            "sleep": #"["sleep",ms] with a positive number of milliseconds."#,
            "confirm": #"["confirm",ms,x,y,"what you are about to do"] with a positive duration and "#
                + "absolute picture coordinates.",
            "release": #"["release"] or ["release","key"]; release takes no other arguments."#,
            "hotkey": #"["hotkey","name"] with one of the hotkey names."#,
            "note": #"["note","fact"] or ["note",n]."#
        ]
        return forms[name]
    }

    /// The reply is whole once it names itself: hand it over and free the wire. Until then it stays pending.
    private func conclude(_ wire: ResponseBranch, current: Pending) {
        if let identifier = current.reply.completedID {
            current.sink.yield(.completed(identifier))
            current.sink.finish()
            current.deadline.cancel()
            pending[wire] = nil
            streams.complete(wire)
            if let drained = current.drained { Task { @MainActor in drained(.completed) } }
        } else {
            pending[wire] = current
        }
    }

    private func forward(_ steps: [DesktopStep], to current: Pending) throws {
        // A discarded prediction has no consumer. Drain through completed before reuse.
        for step in steps {
            if case .dropped = current.sink.yield(.command(step)) { throw DesktopReply.Failure.invalid }
        }
    }

    private func observe(_ steps: [DesktopStep], current: inout Pending) {
        if current.first && !steps.isEmpty {
            current.first = false
        }
    }

    private func disconnect(_ error: Error) {
        guard failure == nil else { return }
        failure = error
        warmed(nil)
        Task { @MainActor [onClose] in onClose(error) }
        for wire in Array(pending.keys) { retire(wire, error: error) }
        task.cancel(with: .goingAway, reason: nil)
        reader?.cancel()
        reader = nil
    }
}
