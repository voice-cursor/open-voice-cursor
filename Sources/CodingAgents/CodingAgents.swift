import AppKit
import Foundation

/// The coding agents of this Mac, as a live session uses them. Every answer is text for the model.
public protocol AgentDesk: Sendable {
    func list() async -> String
    func read(_ refs: [String]) async -> String
    func send(_ text: String, to ref: String) async -> String
    func start(_ app: AgentApp, task: String, folder: String?) async -> String
    func stop(_ ref: String) async -> String
    func close() async
}

/// Finds, reads and writes the open Codex and Claude Code sessions without the screen or the pointer. A session is looked
/// up again for everything done with it, so nothing goes to one that has closed or changed since it was listed.
public actor CodingAgents: AgentDesk {
    private var programs: Programs?
    private let mailbox = ClaudeMailbox()
    /// Codex sessions started from here.
    private var own = Set<String>()

    public init() {}

    public func list() async -> String {
        let (sessions, notes) = await sessions(AgentApp.allCases)
        return AgentText.list(sessions, notes: notes)
    }

    /// The open sessions for a list on the screen, and why some may be missing from it.
    public func open() async -> (sessions: [OpenSession], problems: [String]) {
        let (sessions, notes) = await sessions(AgentApp.allCases)
        return (sessions.compactMap(OpenSession.init), notes)
    }

    public func read(_ refs: [String]) async -> String {
        let (sessions, notes) = await sessions(AgentApp.allCases)
        var texts = [String]()
        for ref in refs {
            texts.append(await with(ref, in: sessions, notes) { session in
                let reading = session.app == .codex ? try await self.codex().read(session) : await self.claude().read(session)
                return AgentText.reading(reading, of: session)
            })
        }
        return texts.joined(separator: "\n\n")
    }

    public func send(_ text: String, to ref: String) async -> String {
        await with(ref) { session in
            if let refusal = AgentRules.refusal(for: session) { return AgentText.delivery(.refused(refusal), to: session) }
            let delivery = session.app == .codex ? try await self.codex().send(text, to: session) : try await self.claude().send(text, to: session)
            return AgentText.delivery(delivery, to: session)
        }
    }

    public func stop(_ ref: String) async -> String {
        await with(ref) { session in
            if let refusal = AgentRules.stopRefusal(for: session) { return "not stopped: \(refusal)" }
            if session.app == .codex { return try await self.codex().stop(session) ? "stopped; the session stays open" : "it was not doing anything" }
            try await self.claude().stop(session)
            return "stopped; the session is closed and its conversation is kept"
        }
    }

    public func start(_ app: AgentApp, task: String, folder: String?) async -> String {
        do {
            let folder = try folder.map(Self.folder)
            switch (app, Self.hasDesktopApp(app)) {
            case (.claude, true):
                guard Self.open(ClaudeCode.newPage(task, folder: folder)) else { throw AgentFailure("The Claude app did not open.") }
                return "not started yet: the Claude app opens a new session with the task filled in. Check it there and send it"
            case (.claude, false):
                guard let folder else { throw AgentFailure("Claude Code needs a folder to work in.") }
                return "started: " + AgentText.row(try await claude().start(task, in: folder))
            case (.codex, let forApp):
                let session = try await codex().start(task, in: folder ?? Self.newFolder(), forApp: forApp)
                own.insert(session.id)
                guard forApp else { return "started: " + AgentText.row(session) }
                let isOpen = Self.open(URL(string: "codex://threads/\(session.id)"))
                return (isOpen ? "handed to the Codex app, which runs it once it has opened the session: " : "waiting: it runs once the session is opened in the Codex app: ")
                    + AgentText.row(session)
            }
        } catch { return "not started: \(Self.reason(error))" }
    }

    /// Ends what was kept running for the session.
    public func close() { mailbox.close() }

    // MARK: Parts

    private func with(_ ref: String, _ work: @Sendable (AgentSession) async throws -> String) async -> String {
        let (sessions, notes) = await sessions(AgentRules.app(of: ref).map { [$0] } ?? AgentApp.allCases)
        return await with(ref, in: sessions, notes, work)
    }

    private func with(_ ref: String, in sessions: [AgentSession], _ notes: [String], _ work: @Sendable (AgentSession) async throws -> String) async -> String {
        switch AgentRules.find(ref, in: sessions) {
        case .one(let session):
            do { return try await work(session) } catch { return "failed: \(Self.reason(error))" }
        case .several(let sessions):
            return "nothing done: more than one session fits. Use the whole id: " + sessions.map { "\($0.app.rawValue):\($0.id) “\($0.title)”" }.joined(separator: ", ")
        case .none: return (["nothing done: no open session has this ref. List them again"] + notes).joined(separator: ". ")
        }
    }

    private func sessions(_ apps: [AgentApp]) async -> ([AgentSession], notes: [String]) {
        let codex = await codex(), claude = await claude(), own = own
        async let first = Self.collect(.codex, apps.contains(.codex) && codex.isUsed) { try await codex.list(own: own) }
        async let second = Self.collect(.claude, apps.contains(.claude) && claude.isUsed) { try await claude.list() }
        let found = await [first, second]
        return (found.flatMap(\.0).sorted { $0.started > $1.started }, found.compactMap(\.1))
    }

    /// A list that could not be read is not an empty one, and the model is told so.
    private static func collect(_ app: AgentApp, _ isUsed: Bool, _ list: @Sendable () async throws -> [AgentSession]) async -> ([AgentSession], String?) {
        guard isUsed else { return ([], nil) }
        do { return (try await list(), nil) } catch { return ([], "The \(app.name) sessions could not be read, so there may be some. \(reason(error))") }
    }

    private static func reason(_ error: Error) -> String { (error as? AgentFailure)?.message ?? "It could not be reached." }

    private func found() async -> Programs {
        if let programs { return programs }
        let found = await Programs.find()
        programs = found
        return found
    }

    private func codex() async -> Codex { Codex(programs: await found(), home: Codex.standardHome) }
    private func claude() async -> ClaudeCode { ClaudeCode(programs: await found(), mailbox: mailbox, home: ClaudeCode.standardHome) }

    static func folder(_ path: String) throws -> URL {
        let folder = URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
        var isFolder: ObjCBool = false
        guard path.hasPrefix("/") || path.hasPrefix("~"), FileManager.default.fileExists(atPath: folder.path, isDirectory: &isFolder), isFolder.boolValue else {
            throw AgentFailure("There is no folder at \(path).")
        }
        return folder
    }

    /// For a task without a project, where the Codex app keeps its own: `~/Documents/Codex/<date>/<time>`.
    private static func newFolder() throws -> URL {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd/HHmmss"
        let folder = URL.documentsDirectory.appendingPathComponent("Codex/\(format.string(from: Date()))", isDirectory: true)
        do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) } catch { throw AgentFailure("No folder could be made in Documents.") }
        return folder
    }

    private static func hasDesktopApp(_ app: AgentApp) -> Bool {
        URL(string: app == .codex ? "codex://threads" : "claude://code").flatMap(NSWorkspace.shared.urlForApplication(toOpen:)) != nil
    }

    private static func open(_ link: URL?) -> Bool { link.map(NSWorkspace.shared.open) ?? false }
}
