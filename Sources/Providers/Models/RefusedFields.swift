import Foundation

/// Remembers, per host and model, a field of a request that the server refused, so later requests skip it
/// instead of paying for a rejected round trip every turn.
enum RefusedFields {
    private static let lock = NSLock()
    private static var refused: Set<String> = []

    static func key(host: String, model: String, field: String) -> String { "\(host)|\(model)|\(field)" }
    static func insert(_ key: String) { lock.withLock { _ = refused.insert(key) } }
    static func contains(_ key: String) -> Bool { lock.withLock { refused.contains(key) } }
    static func reset() { lock.withLock { refused = [] } }
}
