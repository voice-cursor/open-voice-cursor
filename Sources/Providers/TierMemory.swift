import Foundation

/// Remembers, per host and model, that the server refused `service_tier`, so later requests skip it
/// instead of paying for a rejected round trip every turn.
package enum TierMemory {
    private static let lock = NSLock()
    private static var unsupported: Set<String> = []

    package static func key(host: String?, model: String) -> String { "\(host ?? "")|\(model)" }

    package static func markUnsupported(_ key: String) {
        lock.lock()
        unsupported.insert(key)
        lock.unlock()
    }

    package static func isUnsupported(_ key: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return unsupported.contains(key)
    }

    package static func reset() {
        lock.lock()
        unsupported = []
        lock.unlock()
    }
}
