import Foundation
import Providers

nonisolated struct InstalledApplication: Sendable {
    let bundleID: String
    let name: String
    let url: URL
    let localizedNames: [String]
}

/// The apps on this Mac, by every name they carry, so the model can open one by the name the user said.
nonisolated enum InstalledApplications {
    @concurrent static func discover(additionalURLs: [URL]) async throws -> [InstalledApplication] {
        let manager = FileManager.default
        let roots = [URL(fileURLWithPath: "/Applications"), URL(fileURLWithPath: "/System/Applications"),
                     manager.homeDirectoryForCurrentUser.appendingPathComponent("Applications")]
        return try scan(roots: roots, extra: additionalURLs)
    }

    private static func scan(roots: [URL], extra: [URL]) throws -> [InstalledApplication] {
        var urls = extra
        for root in roots {
            // Hidden files count: macOS keeps Safari elsewhere and marks its link in /Applications as hidden.
            guard let found = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil,
                                                             options: .skipsPackageDescendants)
            else { continue }
            for case let url as URL in found {
                try Task.checkCancellation()
                if url.pathExtension.lowercased() == "app" { urls.append(url.resolvingSymlinksInPath()) }
            }
        }
        var apps: [String: InstalledApplication] = [:]
        for url in urls {
            try Task.checkCancellation()
            guard let bundle = Bundle(url: url), let id = bundle.bundleIdentifier, !id.isEmpty, apps[id] == nil,
                  // Chrome and its siblings install web pages as apps whose windows belong to the browser.
                  bundle.object(forInfoDictionaryKey: "CrAppModeShortcutID") == nil else { continue }
            let name = bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
                ?? bundle.object(forInfoDictionaryKey: "CFBundleName") as? String
                ?? url.deletingPathExtension().lastPathComponent
            apps[id] = InstalledApplication(bundleID: id, name: name, url: url, localizedNames: names(in: bundle))
        }
        return apps.values.sorted { $0.bundleID < $1.bundleID }
    }

    private static func names(in bundle: Bundle) -> [String] {
        guard let resources = bundle.resourceURL else { return [] }
        var tables = [bundle.infoDictionary ?? [:]]
        if let table = list(resources.appendingPathComponent("InfoPlist.loctable")) {
            tables += table.values.compactMap { $0 as? [String: Any] }
        }
        for language in bundle.localizations {
            if let strings = list(resources.appendingPathComponent(language + ".lproj/InfoPlist.strings")) { tables.append(strings) }
        }
        var seen: Set<String> = []
        return tables.flatMap { table in ["CFBundleDisplayName", "CFBundleName"].compactMap { table[$0] as? String } }
            .filter { seen.insert($0).inserted }
    }

    private static func list(_ url: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
    }
}
