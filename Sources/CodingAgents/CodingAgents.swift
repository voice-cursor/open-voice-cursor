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

/// Finds, reads and writes Codex, Claude Code and Orca sessions without the screen or the pointer. A session is looked
/// up again for everything done with it, so nothing goes to one that has closed or changed since it was listed.
public actor CodingAgents: AgentDesk, AgentShelf {
    private var programs: Programs?
    private let mailbox = ClaudeMailbox()
    /// Codex sessions started from here.
    private var own = Set<String>()

    public init() {}

    public func list() async -> String {
        async let recent = recent()
        let (sessions, notes) = await sessions(AgentApp.allCases), open = Set(sessions.map(\.id))
        return AgentText.list(sessions, past: await recent.filter { !open.contains($0.id) }, notes: notes)
    }

    /// A few that are not open, so that "yesterday's session" can be found.
    private func recent() async -> [AgentSession] {
        let week = Date().addingTimeInterval(-7 * 86_400)
        async let codex = history(.codex, limit: 10), claude = history(.claude, limit: 10)
        let found = ((try? await codex)?.sessions ?? []) + ((try? await claude)?.sessions ?? [])
        return Array(found.filter { $0.updated ?? $0.started > week }.sorted { $0.updated ?? $0.started > $1.updated ?? $1.started }.prefix(10))
    }

    public func read(_ refs: [String]) async -> String {
        let texts = await withTaskGroup(of: (Int, String).self) { group in
            for (index, ref) in refs.enumerated() {
                group.addTask { (index, await self.with(ref) { session in AgentText.reading(try await self.reading(session), of: session) }) }
            }
            return await group.reduce(into: [Int: String]()) { $0[$1.0] = $1.1 }
        }
        return refs.indices.compactMap { texts[$0] }.joined(separator: "\n\n")
    }

    private func reading(_ session: AgentSession) async throws -> AgentReading {
        switch session.app {
        case .codex: try await codex().read(session)
        case .claude: await claude().read(session)
        case .orca: try await orca().read(session)
        }
    }

    public func send(_ text: String, to ref: String) async -> String {
        await with(ref) { session in AgentText.delivery(try await self.deliver(text, to: session), to: session) }
    }

    private func deliver(_ text: String, to session: AgentSession) async throws -> AgentDelivery {
        if let refusal = AgentRules.refusal(for: session) { return .refused(refusal) }
        AgentLedger.shared.add(session)
        switch session.app {
        case .codex:
            let delivery = try await codex().send(text, to: session)
            if session.host == .nowhere, delivery == .queued { _ = Self.open(URL(string: "codex://threads/\(session.id)")) }
            return delivery
        case .claude: return try await claude().send(text, to: session)
        case .orca: return try await orca().send(text, to: session)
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
            guard app != .orca else { throw AgentFailure("A session in Orca is started in Orca. Codex or Claude Code can be started from here.") }
            let folder = try folder.map(Self.folder)
            switch (app, Self.desktopApp(app) != nil) {
            case (.claude, true):
                guard Self.open(ClaudeCode.newPage(task, folder: folder)) else { throw AgentFailure("The Claude app did not open.") }
                return "not started yet: the Claude app opens a new session with the task filled in. Check it there and send it"
            case (.claude, false):
                guard let folder else { throw AgentFailure("Claude Code needs a folder to work in.") }
                let session = try await claude().start(task, in: folder)
                AgentLedger.shared.add(session)
                return "started: " + AgentText.row(session)
            case (_, let forApp):
                let session = try await codex().start(task, in: folder ?? Self.newFolder(), forApp: forApp)
                own.insert(session.id)
                AgentLedger.shared.add(session)
                guard forApp else { return "started: " + AgentText.row(session) }
                let isOpen = Self.open(URL(string: "codex://threads/\(session.id)"))
                return (isOpen ? "handed to the Codex app, which runs it once it has opened the session: " : "waiting: it runs once the session is opened in the Codex app: ")
                    + AgentText.row(session)
            }
        } catch { return "not started: \(Self.reason(error))" }
    }

    /// Ends what was kept running for the session.
    public func close() { mailbox.close() }

    // MARK: On the screen

    public func open() async -> [AgentApp: AgentListing] {
        let found = await withTaskGroup(of: (AgentApp, [AgentSession], String?).self) { group in
            for app in AgentApp.allCases {
                group.addTask {
                    if let missing = await self.missing(app) { return (app, [], missing) }
                    let (sessions, notes) = await self.openSessions(app)
                    return (app, sessions, notes)
                }
            }
            return await group.reduce(into: []) { $0.append($1) }
        }
        let own = found.filter { $0.0 != .orca }.flatMap(\.1)
        return found.reduce(into: [:]) { listings, part in
            listings[part.0] = AgentListing(part.1.map { session in
                var summary = AgentSummary(session)
                summary.isTwin = AgentRules.isTwin(session, beside: own)
                return summary
            }, problem: part.2)
        }
    }

    private func missing(_ app: AgentApp) async -> String? {
        switch app {
        case .codex: await codex().isUsed ? nil : "Codex has not been used on this Mac."
        case .claude: await claude().isUsed ? nil : "Claude Code has not been used on this Mac."
        case .orca: Orca.place == nil ? "Orca is not on this Mac." : Orca.app == nil ? "Open Orca to see its agents here." : nil
        }
    }

    public func past(_ app: AgentApp, limit: Int) async -> AgentListing {
        guard await missing(app) == nil else { return AgentListing() }
        do {
            let (sessions, hasMore) = try await history(app, limit: limit)
            return AgentListing(sessions.map(AgentSummary.init), hasMore: hasMore)
        } catch { return AgentListing(problem: "The earlier sessions could not be read. \(Self.reason(error))") }
    }

    private func history(_ app: AgentApp, limit: Int) async throws -> (sessions: [AgentSession], hasMore: Bool) {
        switch app {
        case .codex: await codex().isUsed ? try await codex().history(limit: limit, without: []) : ([], false)
        case .claude: await claude().history(limit: limit, without: [])
        // Orca lists what is in its workspaces, asleep or not, and no more.
        case .orca: ([], false)
        }
    }

    public func conversation(_ id: String) async -> AgentConversation {
        switch await find(id) {
        case .success(let session):
            let command: String? = session.host != .nowhere ? nil : "cd \(Self.quoted(session.folder)) && " + (session.app == .codex ? "codex resume " : "claude --resume ") + session.id
            var talk = AgentConversation(refusal: AgentRules.refusal(for: session), canStop: session.status != .closed && AgentRules.stopRefusal(for: session) == nil,
                                         opensIn: Self.appName(for: session), command: command)
            do {
                let reading = try await reading(session)
                talk.ending = reading.ending
                talk.lines = reading.entries.suffix(60).map { entry in
                    let speaker: AgentConversation.Line.Speaker = switch entry.speaker {
                    case .user: .user
                    case .agent: .agent
                    case .action: .action
                    case .question: .question
                    case .status: .status
                    }
                    return .init(speaker, AgentText.clean(entry.text, limit: entry.speaker == .action ? 300 : 8_000))
                }
            } catch { talk.problem = "What was said could not be read. \(Self.reason(error))" }
            return talk
        case .failure(let failure): return AgentConversation(problem: failure.message)
        }
    }

    public func message(_ text: String, to id: String) async -> (isSent: Bool, words: String) {
        switch await find(id) {
        case .success(let session):
            do {
                let delivery = try await deliver(text, to: session), words = AgentText.delivery(delivery, to: session)
                if case .refused = delivery { return (false, words) }
                return (true, words)
            } catch { return (false, "Not sent: \(Self.reason(error))") }
        case .failure(let failure): return (false, failure.message)
        }
    }

    public func show(_ id: String) async {
        guard case .success(let session) = await find(id) else { return }
        switch session.app {
        case .codex: _ = Self.open(URL(string: "codex://threads/\(session.id)"))
        case .claude: if let app = Self.desktopApp(.claude) { await Self.front(app) }
        case .orca: if let app = Orca.app { await Self.front(app) }
        }
    }

    private static func front(_ app: URL) async { _ = try? await NSWorkspace.shared.openApplication(at: app, configuration: .init()) }

    /// A window we can bring up. One in a terminal has to be found by the user.
    private static func appName(for session: AgentSession) -> String? {
        switch session.host {
        case .orca: "Orca"
        case .claudeApp: "Claude"
        case .program, .nowhere: session.app == .codex ? desktopApp(.codex)?.deletingPathExtension().lastPathComponent : nil
        case .service, .terminal, .background: nil
        }
    }

    private static func quoted(_ path: String) -> String { "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    // MARK: Parts

    private func with(_ ref: String, _ work: @Sendable (AgentSession) async throws -> String) async -> String {
        switch await find(ref) {
        case .success(let session): do { return try await work(session) } catch { return "failed: \(Self.reason(error))" }
        case .failure(let failure): return failure.message
        }
    }

    /// An open session, or else one that was used before.
    private func find(_ ref: String) async -> Result<AgentSession, AgentFailure> {
        let apps = AgentRules.app(of: ref).map { [$0] } ?? AgentApp.allCases, (open, notes) = await sessions(apps, isWhole: true)
        var match = AgentRules.find(ref, in: open)
        if match == .none {
            var past = [AgentSession]()
            for app in apps { past += (try? await history(app, limit: 200))?.sessions ?? [] }
            match = AgentRules.find(ref, in: past)
        }
        switch match {
        case .one(let session): return .success(session)
        case .several(let sessions):
            return .failure(.init("nothing done: more than one session fits. Use the whole id: " + sessions.map { "\($0.app.rawValue):\($0.id) “\($0.title)”" }.joined(separator: ", ")))
        case .none: return .failure(.init((["nothing done: no session has this ref. List them again"] + notes).joined(separator: ". ")))
        }
    }

    /// Whole is with those that two agents list, Orca and the one it runs.
    private func sessions(_ apps: [AgentApp], isWhole: Bool = false) async -> ([AgentSession], notes: [String]) {
        async let codex = apps.contains(.codex) ? openSessions(.codex) : ([], nil)
        async let claude = apps.contains(.claude) ? openSessions(.claude) : ([], nil)
        async let orca = apps.contains(.orca) ? openSessions(.orca) : ([], nil)
        let found = await [codex, claude, orca]
        let own = found[0].0 + found[1].0, inOrca = isWhole ? found[2].0 : AgentRules.onlyInOrca(found[2].0, beside: own)
        return ((own + inOrca).sorted { $0.started > $1.started }, found.compactMap(\.1))
    }

    /// A list that could not be read is not an empty one, and the model is told so.
    private func openSessions(_ app: AgentApp) async -> ([AgentSession], String?) {
        do {
            switch app {
            case .codex: return (await codex().isUsed ? try await codex().list(own: own) : [], nil)
            case .claude: return (await claude().isUsed ? try await claude().list() : [], nil)
            case .orca: return (Orca.app != nil ? try await orca().list() : [], nil)
            }
        } catch { return ([], "The \(app.name) sessions could not be read, so there may be some. \(Self.reason(error))") }
    }

    private static func reason(_ error: Error) -> String { (error as? AgentFailure)?.message ?? "It could not be reached." }

    private func found() async -> Programs {
        if let programs { return programs }
        let found = await Programs.find()
        programs = found
        return found
    }

    private func codex() async -> Codex { Codex(programs: await found(), home: Codex.standardHome, hasApp: Self.desktopApp(.codex) != nil) }
    private func claude() async -> ClaudeCode { ClaudeCode(programs: await found(), mailbox: mailbox, home: ClaudeCode.standardHome) }

    private func orca() async -> Orca { Orca(programs: await found()) }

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

    private static func desktopApp(_ app: AgentApp) -> URL? {
        URL(string: app == .codex ? "codex://threads" : "claude://code").flatMap(NSWorkspace.shared.urlForApplication(toOpen:))
    }

    private static func open(_ link: URL?) -> Bool { link.map(NSWorkspace.shared.open) ?? false }
}

extension AgentApp {
    /// Where the agent's own app is, for its icon.
    public var installed: URL? { self == .orca ? Orca.place : nil }
}
