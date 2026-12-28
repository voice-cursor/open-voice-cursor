import Foundation

/// Resolve one model-supplied application identifier using only installed metadata.
public struct ApplicationCatalog: Sendable {
    private let index: [String: Set<String>]

    /// Include only applications the host permits. Duplicate display names remain ambiguous.
    public init(names: [String: [String]]) {
        var entries: [String: Set<String>] = [:]
        for (identifier, labels) in names {
            let components = identifier.split(separator: ".")
            var candidates = labels + [identifier]
            if components.count == 3 {
                candidates.append(components.suffix(2).joined(separator: " "))
            }
            for name in candidates {
                if let key = Self.key(name) { entries[key, default: []].insert(identifier) }
            }
        }
        index = entries
    }

    /// Return the unique canonical bundle ID or no match. Never accept a path or URL.
    public func identifier(for name: String) -> String? {
        guard let key = Self.key(name), let matches = index[key], matches.count == 1 else { return nil }
        return matches.first
    }

    private static func key(_ name: String) -> String? {
        let value = name.trimmingCharacters(in: .whitespaces).lowercased()
        guard !value.isEmpty, !value.contains("/"), !value.contains(":"),
              value.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        return value
    }
}
