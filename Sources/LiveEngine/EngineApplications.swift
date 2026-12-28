import AppKit
import os
import LiveExecution

/// One local inventory for a desktop session. No URLs or installed-app list go into a model request.
@MainActor
internal final class EngineApplications {
    private let catalog: ApplicationCatalog
    private let applications: [String: URL]
    internal static func discover() async throws -> EngineApplications {
        let finder = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.finder")
        let apps = try await InstalledApplications.discover(additionalURLs: [finder].compactMap { $0 })
        return EngineApplications(apps)
    }

    internal init(_ apps: [InstalledApplication]) {
        var names: [String: [String]] = [:]
        var urls: [String: URL] = [:]
        for app in apps where Self.eligible(app) {
            let basename = app.url.deletingPathExtension().lastPathComponent
            names[app.bundleID] = [app.name, basename] + app.localizedNames
            urls[app.bundleID] = app.url
        }
        catalog = ApplicationCatalog(names: names)
        applications = urls
    }

    nonisolated deinit {}

    internal static func permits(_ identifier: String) -> Bool {
        identifier != Bundle.main.bundleIdentifier
    }

    internal static func permitsInput(_ identifier: String) -> Bool {
        permits(identifier)
    }

    private static func eligible(_ app: InstalledApplication) -> Bool {
        guard permits(app.bundleID),
              let bundle = Bundle(url: app.url),
              bundle.object(forInfoDictionaryKey: "LSUIElement") as? Bool != true,
              bundle.object(forInfoDictionaryKey: "LSBackgroundOnly") as? Bool != true else { return false }
        return true
    }

    /// The scan covers the usual folders. An application installed elsewhere is found through Launch
    /// Services when the model names its bundle identifier.
    internal func resolve(_ identifier: String) -> URL? {
        if let known = catalog.identifier(for: identifier).flatMap({ applications[$0] }) { return known }
        guard Self.permits(identifier) else { return nil }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: identifier)
    }
}

extension EngineDesktop {
    internal func runningApplications() -> String {
        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
        let identifiers = apps.compactMap(\.bundleIdentifier).filter { EngineApplications.permits($0) }
        return "running bundle IDs: " + identifiers.joined(separator: ",")
    }
}
