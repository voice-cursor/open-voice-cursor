import Foundation

/// What a model sends back while it writes a reply.
public enum ModelEvent: Sendable, Equatable {
    case delta(String), completed, truncated(String)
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
