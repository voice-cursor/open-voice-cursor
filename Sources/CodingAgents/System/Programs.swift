import AppKit

/// Finds the user's `codex` and `claude` and runs them. An app does not get the PATH of the user's shell, so the shell
/// is asked for it once.
struct Programs: Sendable {
    struct Output: Sendable {
        let status: Int32, output: Data, error: String
        var text: String { String(decoding: output, as: UTF8.self) }
    }

    let path: String
    /// The Claude app's own copy, when the installed one is too old to list sessions.
    private(set) var claudeInApp: URL?

    init(path: String) { self.path = path }

    static func find() async -> Programs {
        let home = NSHomeDirectory()
        let usual = ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "\(home)/.npm-global/bin", "\(home)/.bun/bin",
                     "\(home)/.volta/bin", "\(home)/.claude/local", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
        let shell = URL(fileURLWithPath: ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh")
        let answer = try? await Programs(path: usual.joined(separator: ":")).run(shell, ["-l", "-c", "printf '<path>%s</path>' \"$PATH\""], seconds: 5)
        let own = answer?.text.components(separatedBy: "<path>").last?.components(separatedBy: "</path>").first ?? ""
        var seen = Set<String>()
        var found = Programs(path: (own.split(separator: ":").map(String.init) + usual).filter { seen.insert($0).inserted }.joined(separator: ":"))
        await found.chooseClaude()
        return found
    }

    /// An installed Claude Code can stay old for months while the Claude app keeps its own copy new.
    private mutating func chooseClaude() async {
        guard let installed = installed("claude"), let copy = Self.newestClaude(in: Self.claudeFolder) else { return }
        guard let old = try? await run(installed, ["agents", "--json"], seconds: 10), old.status != 0,
              let new = try? await run(copy, ["agents", "--json"], seconds: 10), new.status == 0 else { return }
        claudeInApp = copy
    }

    func program(_ app: AgentApp) -> URL? {
        switch app {
        case .codex: installed("codex") ?? Self.codexInApp
        // Orca brings its command along and is asked in its own way.
        case .orca: nil
        case .claude: claudeInApp ?? installed("claude") ?? Self.newestClaude(in: Self.claudeFolder)
        }
    }

    private func installed(_ name: String) -> URL? {
        path.split(separator: ":").lazy.map { URL(fileURLWithPath: String($0)).appendingPathComponent(name) }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    private static var codexInApp: URL? {
        let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.openai.codex")
        return ["codex-cli/bin/codex", "codex"].lazy.compactMap { app?.appendingPathComponent("Contents/Resources/\($0)") }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    private static let claudeFolder = URL(fileURLWithPath: NSHomeDirectory() + "/Library/Application Support/Claude/claude-code")

    /// The Claude app keeps `<version>/<build>/claude.app`, and before that `<version>/claude.app`.
    static func newestClaude(in folder: URL) -> URL? {
        func inside(_ folder: URL) -> [URL] { (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] }
        return inside(folder).sorted { $0.lastPathComponent.compare($1.lastPathComponent, options: .numeric) == .orderedDescending }.lazy
            .flatMap { [$0] + inside($0) }.map { $0.appendingPathComponent("claude.app/Contents/MacOS/claude") }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    var environment: [String: String] { ProcessInfo.processInfo.environment.merging(["PATH": path]) { $1 } }

    /// Runs a program to its end, or ends it when the time is up.
    func run(_ program: URL, _ arguments: [String], in folder: URL? = nil, seconds: Double) async throws -> Output {
        // Files, not pipes: a program left running in the background would hold a pipe open for good.
        let place = FileManager.default.temporaryDirectory.appendingPathComponent("open-voice-cursor-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: place) }
        let files = ["output", "error"].map { place.appendingPathComponent($0) }
        for file in files { FileManager.default.createFile(atPath: file.path, contents: nil) }
        let process = Process()
        process.executableURL = program
        process.arguments = arguments
        process.environment = environment
        process.currentDirectoryURL = folder ?? FileManager.default.temporaryDirectory
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = try FileHandle(forWritingTo: files[0])
        process.standardError = try FileHandle(forWritingTo: files[1])
        let ended = AsyncStream<Void> { stream in process.terminationHandler = { _ in stream.finish() } }
        try process.run()
        let isInTime = await withTaskGroup(of: Bool.self) { group in
            group.addTask { for await _ in ended {}; return !Task.isCancelled }
            group.addTask { try? await Task.sleep(for: .seconds(seconds)); return false }
            defer { group.cancelAll() }
            return await group.next() ?? false
        }
        guard isInTime else {
            process.terminate()
            throw AgentFailure.timedOut
        }
        return Output(status: process.terminationStatus, output: (try? Data(contentsOf: files[0])) ?? Data(),
                      error: String(decoding: (try? Data(contentsOf: files[1])) ?? Data(), as: UTF8.self))
    }
}
