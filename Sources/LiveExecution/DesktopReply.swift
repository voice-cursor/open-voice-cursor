import Foundation

/// A single Responses generation. Stream deltas cannot cross message, response or part boundaries.
public struct DesktopReply: Sendable {
    /// No partial output should be retried or replayed after these failures.
    public enum Failure: Error {
        /// Malformed, unexpected or incomplete command stream.
        case invalid
        /// Fast service is unavailable before generation began.
        case tier
    }

    private struct Response: Decodable {
        internal let id: String
        internal let model: String?
        internal let status: String?
    }

    private struct Issue: Decodable {
        internal let param: String?
    }

    private struct Item: Decodable {
        internal let id: String
        internal let type: String
        internal let role: String?
        internal let status: String?
    }

    private struct Event: Decodable {
        internal let item: Item?
        internal let outputIndex: Int?
        internal let type: String
        internal let response: Response?
        internal let responseId: String?
        internal let itemId: String?
        internal let contentIndex: Int?
        internal let delta: String?
        internal let error: Issue?
    }

    private var responseID: String?
    private var lines = DesktopLines()

    /// Lines of this reply the host could not read, handed over once.
    public mutating func takeUnread() -> [String] { lines.takeUnread() }

    /// A steer must name the active response on the same connection.
    public var activeID: String? { completedID == nil ? responseID : nil }
    private var itemID: String?
    private var isReasoning = false
    private var completedItems = Set<String>()
    private var framed = false
    private var finishedText = false
    /// Bound decoder memory on the wire, independently of how a model chunks its output.
    public static let maximumResponseBytes = 256 * 1024
    /// Bound a single command before decoding or posting text to the OS.
    public static let maximumCommandBytes = 64 * 1024
    /// Only a clean completion can be used to continue context on the server.
    public private(set) var completedID: String?

    /// Start with no authority to continue an earlier response.
    public init() {}

    /// Emit newline-terminated operations immediately. Flush the tail only on a complete text event.
    public mutating func read(_ message: String) throws -> [DesktopStep] {
        guard completedID == nil else { throw Failure.invalid }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let event = try decoder.decode(Event.self, from: Data(message.utf8))
        if let identifier = event.responseId, identifier != responseID { throw Failure.invalid }
        switch event.type {
        case "response.created":
            try start(event)
        case "response.output_item.added":
            try beginItem(event)
        case "response.output_item.done":
            try endItem(event)
        case "response.output_text.delta", "response.output_text.done":
            return try accept(event)
        case "response.completed":
            try complete(event)
        case "error" where responseID == nil && event.error?.param == "service_tier": throw Failure.tier
        case "response.incomplete", "response.failed", "response.cancelled", "error": throw Failure.invalid
        default: break
        }
        return []
    }

    private mutating func start(_ event: Event) throws {
        guard responseID == nil, let response = event.response, !response.id.isEmpty,
              response.model?.isEmpty == false else {
            throw Failure.invalid
        }
        responseID = response.id
    }

    private mutating func complete(_ event: Event) throws {
        guard let responseID, responseID == event.response?.id, event.response?.status == "completed",
              !framed || itemID == nil, lines.isEmpty else { throw Failure.invalid }
        completedID = responseID
    }

    // A response may contain several complete assistant messages. Do not join a partial
    // command from one item to any later one, or reset the response-wide memory budget.
    private mutating func beginItem(_ event: Event) throws {
        guard responseID != nil, itemID == nil, lines.isEmpty, let item = event.item,
              (item.type == "message" && item.role == "assistant") || item.type == "reasoning",
              !item.id.isEmpty,
              event.outputIndex == completedItems.count, !completedItems.contains(item.id),
              lines.spend(item.id.utf8.count + 64) else { throw Failure.invalid }
        framed = true
        itemID = item.id
        isReasoning = item.type == "reasoning"
        finishedText = false
    }

    private mutating func endItem(_ event: Event) throws {
        guard framed, let item = event.item, item.id == itemID,
              event.outputIndex == completedItems.count, lines.isEmpty else { throw Failure.invalid }
        if isReasoning {
            guard item.type == "reasoning", item.status == nil || item.status == "completed"
            else { throw Failure.invalid }
            isReasoning = false
        } else {
            guard item.type == "message", item.role == "assistant", item.status == "completed",
                  finishedText else { throw Failure.invalid }
        }
        completedItems.insert(item.id)
        itemID = nil
    }

    private mutating func accept(_ event: Event) throws -> [DesktopStep] {
        guard !isReasoning, responseID != nil, let source = event.itemId, !source.isEmpty,
              itemID == source || (!framed && itemID == nil),
              event.outputIndex == nil || event.outputIndex == completedItems.count,
              event.contentIndex ?? 0 == 0, !finishedText else { throw Failure.invalid }
        itemID = source
        if event.type == "response.output_text.done" {
            finishedText = true
            return try lines.read("\n")
        }
        guard let delta = event.delta else { throw Failure.invalid }
        return try lines.read(delta)
    }
}

extension DesktopReply {
    /// A short local answer may contain ordinary punctuation. Writing or submitting text has separate checks.
    public static func requiresDisplayReview(_ answer: String) -> Bool {
        if answer.utf8.count > 256 || hasDisclosureShape(answer) { return true }
        let scheme = #"\b[A-Za-z][A-Za-z0-9+.\-]*:\S"#
        return answer.range(of: scheme, options: .regularExpression) != nil
    }

    /// Detect possible identifiers, paths, contact details and direction controls without retaining text.
    public static func hasDisclosureShape(_ text: String) -> Bool {
        if text.unicodeScalars.contains(where: { $0.properties.isBidiControl }) { return true }
        let pattern = #"(?:[0-9][\s.\-]*){4}|[@/\\]|[A-Za-z0-9_+\-]{20,}"#
        return text.range(of: pattern, options: .regularExpression) != nil
    }
}
