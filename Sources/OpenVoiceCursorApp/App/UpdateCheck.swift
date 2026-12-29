import Foundation

/// A published version of the app.
struct Release: Equatable {
    let version: String

    /// From GitHub's answer about the latest release, which is never a draft or a prerelease.
    init?(answer: Data) {
        struct Answer: Decodable { let tag_name: String }
        guard let tag = (try? JSONDecoder().decode(Answer.self, from: answer))?.tag_name else { return nil }
        self.init(tag: tag)
    }

    /// `v0.2.1`. Anything else is not a version of this app.
    init?(tag: String) {
        guard tag.hasPrefix("v"), Self.numbers(String(tag.dropFirst())) != nil else { return nil }
        version = String(tag.dropFirst())
    }

    var page: URL { Bench.repository.appendingPathComponent("releases/tag/v\(version)") }

    /// False when the installed version cannot be read, so nobody is asked to update for no reason.
    func isNewer(than installed: String) -> Bool {
        guard let mine = Self.numbers(installed), let its = Self.numbers(version) else { return false }
        return mine.lexicographicallyPrecedes(its)
    }

    private static func numbers(_ version: String) -> [Int]? {
        let parts = version.split(separator: ".", omittingEmptySubsequences: false)
        let numbers = parts.compactMap { part in part.allSatisfy { ("0"..."9").contains($0) } ? Int(part) : nil }
        return parts.count == 3 && numbers.count == 3 ? numbers : nil
    }

    private static let source = URL(string: "https://api.github.com/repos/voice-cursor/open-voice-cursor/releases/latest")!

    /// Asks GitHub. Nothing about the user or the installed version goes along.
    static func latest() async throws -> Release {
        let setup = URLSessionConfiguration.ephemeral
        setup.timeoutIntervalForRequest = 15
        let session = URLSession(configuration: setup)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: source)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Open-Voice-Cursor", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200, let release = Release(answer: data) else { throw URLError(.badServerResponse) }
        return release
    }
}

/// Looks for a newer version, and only tells of it. Downloading and installing stay with the user.
@MainActor final class UpdateCheck: ObservableObject {
    enum State: Equatable { case unknown, checking, current, failed }

    static let pause: TimeInterval = 86_400
    /// After a look that failed, for example without a network.
    static let shortPause: TimeInterval = 3_600

    @Published private(set) var state = State.unknown
    /// Stays while a later look fails.
    @Published private(set) var newer: Release?
    let installed: String
    private let latest: () async throws -> Release
    private let now: () -> Date
    private var next = Date.distantPast

    init(installed: String = BuildInfo.version, now: @escaping () -> Date = Date.init, latest: @escaping () async throws -> Release) {
        (self.installed, self.now, self.latest) = (installed, now, latest)
    }

    /// Called whenever the app comes to the front. Looks once a day.
    func lookIfDue() async { if now() >= next { await look() } }

    func look() async {
        guard state != .checking else { return }
        state = .checking
        do {
            let release = try await latest()
            newer = release.isNewer(than: installed) ? release : nil
            (state, next) = (.current, now().addingTimeInterval(Self.pause))
        } catch {
            (state, next) = (.failed, now().addingTimeInterval(Self.shortPause))
        }
    }
}
