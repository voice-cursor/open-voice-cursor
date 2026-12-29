import AppKit
import Foundation

/// The coding agents of this Mac and of the computers the user added, as a live session uses them. Every answer is text
/// for the model.
public protocol AgentDesk: Sendable {
    /// The other computers to look on, by the names the user gives to ssh.
    func use(_ computers: [String]) async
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
    private var hosts: [String] = []
    /// One for each computer, with an empty name for this Mac.
    private var mailboxes: [String: ClaudeMailbox] = [:]
    /// Codex sessions started from here.
    private var own = Set<String>()
    private var connections: String?

    public init() {}

    public func use(_ computers: [String]) { hosts = computers.compactMap(AgentRules.host) }

    public func list() async -> String {
        let (sessions, notes) = await sessions(AgentApp.allCases, on: [nil] + hosts)
        return AgentText.list(sessions, notes: notes)
    }

    public func read(_ refs: [String]) async -> String {
        let computers = refs.map(computers)
        let (sessions, notes) = await sessions(AgentApp.allCases, on: ([nil] + hosts).filter { host in computers.contains { $0.contains(host) } })
        return await withTaskGroup(of: (Int, String).self) { group in
            for (index, ref) in refs.enumerated() {
                group.addTask {
                    (index, await self.with(ref, in: sessions, notes) { session in
                        let reading = session.app == .codex ? try await self.codex(session.computer).read(session) : try await self.claude(session.computer).read(session)
                        return AgentText.reading(reading, of: session)
                    })
                }
            }
            var texts = [String](repeating: "", count: refs.count)
            for await (index, text) in group { texts[index] = text }
            return texts.joined(separator: "\n\n")
        }
    }

    public func send(_ text: String, to ref: String) async -> String {
        await with(ref) { session in
            if let refusal = AgentRules.refusal(for: session) { return AgentText.delivery(.refused(refusal), to: session) }
            let delivery = session.app == .codex ? try await self.codex(session.computer).send(text, to: session)
                : try await self.claude(session.computer).send(text, to: session)
            return AgentText.delivery(delivery, to: session)
        }
    }

    public func stop(_ ref: String) async -> String {
        await with(ref) { session in
            if let refusal = AgentRules.stopRefusal(for: session) { return "not stopped: \(refusal)" }
            if session.app == .codex { return try await self.codex(session.computer).stop(session) ? "stopped; the session stays open" : "it was not doing anything" }
            try await self.claude(session.computer).stop(session)
            return "stopped; the session is closed and its conversation is kept"
        }
    }

    public func start(_ app: AgentApp, task: String, folder: String?) async -> String {
        do {
            let place = folder.map { AgentRules.place($0, among: hosts) }, host = place?.computer
            var folder: String?
            if let place { folder = try await computer(host).folder(place.folder) }
            // Another computer's desktop app cannot be opened from here.
            switch (app, host == nil && Self.hasDesktopApp(app)) {
            case (.claude, true):
                guard Self.open(ClaudeCode.newPage(task, folder: folder)) else { throw AgentFailure("The Claude app did not open.") }
                return "not started yet: the Claude app opens a new session with the task filled in. Check it there and send it"
            case (.claude, false):
                guard let folder else { throw AgentFailure("Claude Code needs a folder to work in.") }
                return "started: " + AgentText.row(try await claude(host).start(task, in: folder))
            case (.codex, let forApp):
                let session = try await codex(host).start(task, in: folder ?? Self.newFolder(), forApp: forApp)
                own.insert(session.id)
                guard forApp else { return "started: " + AgentText.row(session) }
                let isOpen = Self.open(URL(string: "codex://threads/\(session.id)"))
                return (isOpen ? "handed to the Codex app, which runs it once it has opened the session: " : "waiting: it runs once the session is opened in the Codex app: ")
                    + AgentText.row(session)
            }
        } catch { return "not started: \(Self.reason(error))" }
    }

    /// Ends what was kept running for the session.
    public func close() async {
        mailboxes.values.forEach { $0.close() }
        mailboxes = [:]
        guard let folder = connections else { return }
        for host in hosts { await computer(host).close() }
        connections = nil
        try? FileManager.default.removeItem(atPath: folder)
    }

    /// Tries a computer before the user adds it. The name is nil when it cannot be used, and the words say why.
    public static func check(_ typed: String) async -> (name: String?, words: String) {
        guard let host = AgentRules.host(typed) else { return (nil, "Type the name you use after ssh, such as devbox or me@192.168.1.20.") }
        let agents = CodingAgents()
        let checked = await agents.check(host)
        await agents.use([host])
        await agents.close()
        return checked
    }

    // MARK: Parts

    private func check(_ host: String) async -> (name: String?, words: String) {
        do {
            guard try await computer(host).run(":", seconds: 12).status == 0 else { return (nil, "\(host) answered, but its shell could not run a command.") }
        } catch { return (nil, Self.reason(error)) }
        let (sessions, notes) = await sessions(AgentApp.allCases, on: [host])
        let counts = AgentApp.allCases.map { app in "\(sessions.count { $0.app == app }) \(app.name)" }.joined(separator: " and ")
        return (host, (["Connected. Open sessions now: \(counts)."] + notes).joined(separator: " "))
    }

    private func with(_ ref: String, _ work: @Sendable (AgentSession) async throws -> String) async -> String {
        let (sessions, notes) = await sessions(AgentRules.app(of: ref).map { [$0] } ?? AgentApp.allCases, on: computers(for: ref))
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

    /// Only the computer a ref names, so that one that is off does not hold up the others.
    private func computers(for ref: String) -> [String?] {
        guard let name = AgentRules.computer(of: ref) else { return [nil] + hosts }
        return hosts.filter { $0.lowercased() == name }
    }

    private func sessions(_ apps: [AgentApp], on hosts: [String?]) async -> ([AgentSession], notes: [String]) {
        let own = own
        var found: [([AgentSession], String?)] = []
        await withTaskGroup(of: ([AgentSession], String?).self) { group in
            for host in hosts {
                for app in apps {
                    group.addTask {
                        do {
                            return (app == .codex ? try await self.codex(host).list(own: own) : try await self.claude(host).list(), nil)
                        } catch {
                            // A list that could not be read is not an empty one, and the model is told so.
                            return ([], "The \(app.name) sessions on \(host ?? "this Mac") could not be read, so there may be some. \(Self.reason(error))")
                        }
                    }
                }
            }
            for await part in group { found.append(part) }
        }
        return (found.flatMap(\.0).sorted { $0.started > $1.started }, found.compactMap(\.1).sorted())
    }

    private static func reason(_ error: Error) -> String { (error as? AgentFailure)?.message ?? "It could not be reached." }

    private func computer(_ host: String?) async -> Computer {
        let found = if let programs { programs } else { await Programs.find() }
        programs = found
        let folder = connections ?? Computer.connectionsFolder()
        connections = folder
        return Computer(programs: found, host: host, connections: folder)
    }

    private func codex(_ host: String?) async -> Codex { Codex(computer: await computer(host)) }

    private func claude(_ host: String?) async -> ClaudeCode {
        let computer = await computer(host), mailbox = mailboxes[host ?? ""] ?? ClaudeMailbox()
        mailboxes[host ?? ""] = mailbox
        return ClaudeCode(computer: computer, mailbox: mailbox)
    }

    /// For a task without a project, where the Codex app keeps its own: `~/Documents/Codex/<date>/<time>`.
    private static func newFolder() throws -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd/HHmmss"
        let folder = URL.documentsDirectory.appendingPathComponent("Codex/\(format.string(from: Date()))", isDirectory: true)
        do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) } catch { throw AgentFailure("No folder could be made in Documents.") }
        return folder.path
    }

    private static func hasDesktopApp(_ app: AgentApp) -> Bool {
        URL(string: app == .codex ? "codex://threads" : "claude://code").flatMap(NSWorkspace.shared.urlForApplication(toOpen:)) != nil
    }

    private static func open(_ link: URL?) -> Bool { link.map(NSWorkspace.shared.open) ?? false }
}
