import Foundation

/// Claude Code sessions, in a terminal, in the background or in the Claude app. `claude agents` lists them, their own
/// record says what happened, and `claude mcp serve` takes messages for them.
struct ClaudeCode: Sendable {
    let programs: Programs
    let mailbox: ClaudeMailbox
    let home: URL

    static var standardHome: URL {
        ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"].map { URL(fileURLWithPath: $0) } ?? URL(fileURLWithPath: NSHomeDirectory() + "/.claude")
    }

    var isUsed: Bool { FileManager.default.fileExists(atPath: home.path) }

    func list() async throws -> [AgentSession] {
        let answer = try await run(["agents", "--json"], seconds: 10)
        guard answer.status == 0, let rows = JSON(data: answer.output).value as? [Any] else {
            throw AgentFailure("This Claude Code cannot list its sessions. An old one can be updated with: claude update")
        }
        return rows.compactMap { row in
            let row = JSON(row)
            let file = row["pid"].number.map { home.appendingPathComponent("sessions/\(Int($0)).json") }
            return Self.session(row, registration: JSON(data: file.flatMap { try? Data(contentsOf: $0) } ?? Data()),
                                updated: row["sessionId"].string.flatMap(record).map(Self.changed))
        }
    }

    static func session(_ row: JSON, registration: JSON, updated: Date?) -> AgentSession? {
        // The Claude app keeps an opened conversation as a spare until the user writes in it. A spare one takes a message and never runs it.
        guard let id = row["sessionId"].string, !row["spare"].isTrue, !registration["spare"].isTrue else { return nil }
        let waiting = row["waitingFor"].string?.lowercased() ?? ""
        let status: AgentSession.Status = switch row["status"].string {
        case "busy": .working
        case "idle": .idle
        case "waiting" where waiting.contains("permission"): .waitingForApproval
        case "waiting" where waiting.contains("input") || waiting.contains("question"): .waitingForAnswer
        default: .unknown
        }
        let isInApp = (registration["entrypoint"].string ?? row["entrypoint"].string) == "claude-desktop"
        return AgentSession(app: .claude, id: id, title: row["name"].string ?? "New session", folder: row["cwd"].string ?? "", status: status,
                            host: isInApp ? .claudeApp : row["kind"].string == "background" ? .background : .terminal,
                            started: Date(timeIntervalSince1970: (row["startedAt"].number ?? 0) / 1_000), updated: updated,
                            mailbox: registration["messagingSocketPath"].string)
    }

    func read(_ session: AgentSession) -> AgentReading {
        guard let record = record(of: session.id) else { return AgentReading() }
        let lines = ClaudeRecord.lines(of: record, last: 1_500_000)
        var reading = AgentReading(entries: ClaudeRecord.entries(lines), ending: ClaudeRecord.ending(lines))
        if session.status == .waitingForApproval { reading.approval = reading.entries.last { $0.speaker == .action }?.text }
        return reading
    }

    /// Says who the words come from. Claude Code tells the session only that another program sent them.
    static let note = "\n\n(The user said this to Open Voice Cursor, which passes it on. Answer in this session.)"

    /// Only the session's own record shows that a message arrived: a session can still hold or refuse one it was handed.
    func send(_ text: String, to session: AgentSession) async throws -> AgentDelivery {
        guard let address = session.mailbox, FileManager.default.fileExists(atPath: address) else { return .refused("the session takes no messages") }
        guard let program = programs.program(.claude) else { throw AgentFailure.notInstalled(.claude) }
        let message = text + Self.note, start = record(of: session.id).map(Self.size) ?? 0
        if let refusal = try await mailbox.send(message, to: address, program: program, environment: programs.environment) { return .refused(refusal) }
        for _ in 0..<15 {
            if let record = record(of: session.id), let found = ClaudeRecord.delivery(of: message, in: ClaudeRecord.lines(of: record, from: start)),
               found == .arrived || session.status != .idle { return found }
            try await Task.sleep(for: .milliseconds(200))
        }
        return .unconfirmed
    }

    func start(_ task: String, in folder: URL) async throws -> AgentSession {
        let answer = try await run(["--bg", "--", task], in: folder, seconds: 20), printed = answer.text + answer.error
        guard !printed.contains("not trusted") else {
            throw AgentFailure("Claude Code does not trust this folder yet. The user has to run claude there once and accept it.")
        }
        guard answer.status == 0, let id = Self.startedID(in: printed) else { throw AgentFailure("Claude Code did not start a session.") }
        for _ in 0..<15 {
            if let session = try await list().first(where: { $0.id.hasPrefix(id) }) { return session }
            try await Task.sleep(for: .milliseconds(200))
        }
        throw AgentFailure("Claude Code started a session, but does not list it yet.")
    }

    /// `claude --bg` prints `backgrounded · <id> · <name>`.
    static func startedID(in printed: String) -> String? {
        let line = printed.split(separator: "\n").first { $0.contains("backgrounded") }
        let parts = line?.components(separatedBy: "·").map { $0.trimmingCharacters(in: .whitespaces) } ?? []
        return parts.count > 1 && !parts[1].isEmpty ? parts[1] : nil
    }

    /// The Claude app's page for a new session, filled in but not sent.
    static func newPage(_ task: String, folder: URL?) -> URL? {
        var address = URLComponents(string: "claude://code/new")
        address?.queryItems = [URLQueryItem(name: "q", value: task)] + (folder.map { [URLQueryItem(name: "folder", value: $0.path)] } ?? [])
        return address?.url
    }

    func stop(_ session: AgentSession) async throws {
        guard try await run(["stop", String(session.id.prefix(8))], seconds: 15).status == 0 else { throw AgentFailure("Claude Code did not stop it.") }
    }

    private func run(_ arguments: [String], in folder: URL? = nil, seconds: Double) async throws -> Programs.Output {
        guard let program = programs.program(.claude) else { throw AgentFailure.notInstalled(.claude) }
        return try await programs.run(program, arguments, in: folder, seconds: seconds)
    }

    /// `~/.claude/projects/<folder>/<session>.jsonl`. A session that moved folder has more than one; the newest counts.
    private func record(of id: String) -> URL? {
        let folders = (try? FileManager.default.contentsOfDirectory(at: home.appendingPathComponent("projects"), includingPropertiesForKeys: nil)) ?? []
        return folders.map { $0.appendingPathComponent("\(id).jsonl") }.filter { FileManager.default.fileExists(atPath: $0.path) }
            .max { Self.changed($0) < Self.changed($1) }
    }

    static func changed(_ file: URL) -> Date { (try? FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date) ?? .distantPast }
    private static func size(_ file: URL) -> UInt64 { (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? UInt64) ?? 0 }
}
