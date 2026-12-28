import Foundation

/// Route only the selected branch of one Responses WebSocket to the command parser.
public struct ResponseBranch: Sendable, Hashable {
    private struct Header: Decodable {
        internal let streamId: String?
    }

    private let identifier: String

    /// Allocate an independent stream for a new turn or speculative branch.
    public init() { identifier = UUID().uuidString.lowercased() }

    private init(identifier: String) { self.identifier = identifier }

    /// All commands for this branch, including tool receipts, share its stream identifier.
    public func wrap(_ message: String) throws -> String {
        guard var request = try JSONSerialization.jsonObject(with: Data(message.utf8)) as? [String: Any],
              request["stream_id"] == nil else { throw CocoaError(.coderInvalidValue) }
        // A steer is addressed by previous_response_id. The API rejects any extra field.
        if request["type"] as? String == "response.steer" { return message }
        request["stream_id"] = identifier
        let bytes = try JSONSerialization.data(withJSONObject: request, options: [.withoutEscapingSlashes])
        guard let result = String(data: bytes, encoding: .utf8) else { throw CocoaError(.coderInvalidValue) }
        return result
    }

    /// Unscoped messages cannot be treated as responses to a pending action.
    public func accepts(_ message: String) throws -> Bool {
        try Self.source(of: message) == self
    }

    /// Read the envelope once before routing its contents to an isolated response parser.
    public static func source(of message: String) throws -> ResponseBranch {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let header = try decoder.decode(Header.self, from: Data(message.utf8))
        guard let stream = header.streamId else { throw CocoaError(.coderInvalidValue) }
        return ResponseBranch(identifier: stream)
    }
}
