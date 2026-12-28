import Foundation

/// What a model sends back while it writes a reply.
public enum ModelEvent: Sendable, Equatable {
    /// The name of the reply, by which a message thread goes on from it once it is whole.
    case named(String)
    case delta(String)
    /// What the service counted. Comes before the end, from services that count.
    case counted(TokenUsage)
    case completed, truncated(String)
}

/// How a request to Anthropic belongs to a message thread, which keeps the session on the server for a few minutes.
public enum MessageThread: Sendable, Equatable {
    /// Carries the whole session and starts a thread.
    case new
    /// Carries only what is new since this reply. A reply can be gone on from once.
    case after(String)
}

public struct ModelStream: Sendable {
    public let events: AsyncThrowingStream<ModelEvent, Error>
    public let cancel: @Sendable () -> Void

    public init(events: AsyncThrowingStream<ModelEvent, Error>, cancel: @escaping @Sendable () -> Void) {
        self.events = events
        self.cancel = cancel
    }
}

/// The one question of the model check: a line of text and a JPEG.
struct CheckRequest: Sendable {
    let text: String
    let picture: Data
}

/// A service that can be checked.
protocol ModelClient: Sendable {
    func stream(_ request: CheckRequest) -> ModelStream
}
