import Foundation

/// The commit the app was packaged from. `Scripts/package.sh` writes it into Info.plist; a plain `swift build` has none.
enum BuildInfo {
    static let infoKey = "OpenVoiceCursorRevision"

    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown"
    static let revision: String = read(Bundle.main.object(forInfoDictionaryKey: infoKey))

    static func read(_ value: Any?) -> String {
        guard let text = value as? String, isRevision(text) else { return "unknown" }
        return text
    }

    /// A short commit hash, maybe marked dirty, or `unknown`. Anything else is not written down.
    static func isRevision(_ text: String) -> Bool {
        if text == "unknown" { return true }
        let hash = text.hasSuffix("-dirty") ? text.dropLast(6) : Substring(text)
        return (4...40).contains(hash.count) && hash.allSatisfy { "0123456789abcdef".contains($0) }
    }
}
