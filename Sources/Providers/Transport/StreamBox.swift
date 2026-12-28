import Foundation

/// Thread-safe one-shot flag plus continuation, so that after `cancel()` no event is ever delivered.
final class StreamBox: @unchecked Sendable {
    private let lock = NSLock()
    private var finished = false
    private let continuation: AsyncThrowingStream<ModelEvent, Error>.Continuation

    init(_ continuation: AsyncThrowingStream<ModelEvent, Error>.Continuation) { self.continuation = continuation }

    func yield(_ event: ModelEvent) {
        lock.lock()
        defer { lock.unlock() }
        guard !finished else { return }
        continuation.yield(event)
    }

    func finish(throwing error: Error? = nil) {
        lock.lock()
        guard !finished else { lock.unlock(); return }
        finished = true
        lock.unlock()
        if let error { continuation.finish(throwing: error) } else { continuation.finish() }
    }

}

/// Runs `work` in a task and exposes it as a `ModelStream`. `cancel()` ends the stream at once with
/// `ProviderError.cancelled` and cancels the underlying URL task; later events are dropped.
func makeModelStream(localAddress: String? = nil, _ work: @escaping @Sendable (StreamBox) async throws -> Void) -> ModelStream {
    let (events, continuation) = AsyncThrowingStream<ModelEvent, Error>.makeStream()
    let box = StreamBox(continuation)
    let task = Task {
        do {
            try await work(box)
            if Task.isCancelled { box.finish(throwing: ProviderError.cancelled) } else { box.finish() }
        } catch {
            box.finish(throwing: ProviderError.from(error, cancelled: Task.isCancelled, localAddress: localAddress))
        }
    }
    continuation.onTermination = { _ in task.cancel() }
    return ModelStream(events: events, cancel: {
        box.finish(throwing: ProviderError.cancelled)
        task.cancel()
    })
}
