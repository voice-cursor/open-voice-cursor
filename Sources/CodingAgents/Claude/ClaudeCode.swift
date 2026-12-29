import Foundation

/// Claude Code sessions, in a terminal, in the background or in the Claude app. `claude agents` lists them, their own
/// record says what happened, and `claude mcp serve` takes messages for them.
struct ClaudeCode: Sendable {
    let computer: Computer
    let mailbox: ClaudeMailbox

    private static let home = #"home=${CLAUDE_CONFIG_DIR:-$HOME/.claude}; "#

    /// Prints nothing where Claude Code was never used, else the user's folder, the list, and what each session registered.
    func list() async throws -> [AgentSession] {
        let answer = try await computer.run(Self.home + #"""
            [ -d "$home" ] || exit 0
            list=$("$claude" agents --json) || exit $?
            export LC_ALL=C
            printf '%s\n' "$HOME"
            printf '%s' "$list" | tr -d '\n'
            for file in "$home"/sessions/*.json; do [ -f "$file" ] && echo && tr -d '\n' <"$file"; done
            exit 0
            """#, seconds: 12)
        guard answer.status != 127 else { throw AgentFailure.notInstalled(.claude) }
        let lines = answer.output.split(separator: 0x0A)
        guard answer.status == 0, lines.isEmpty || JSON(data: lines.dropFirst().first ?? Data()).value is [Any] else {
            throw AgentFailure("This Claude Code cannot list its sessions. An old one can be updated with: claude update")
        }
        guard lines.count > 1 else { return [] }
        let home = String(decoding: lines[0], as: UTF8.self), registrations = lines.dropFirst(2).map { JSON(data: $0) }
        return JSON(data: lines[1]).array.compactMap { row in
            let registration = registrations.first { $0["sessionId"].string == row["sessionId"].string && $0["pid"].number == row["pid"].number }
            return Self.session(row, registration: registration ?? JSON(nil))?.on(computer.host, home: home)
        }
    }

    static func session(_ row: JSON, registration: JSON) -> AgentSession? {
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
                            started: Date(timeIntervalSince1970: (row["startedAt"].number ?? 0) / 1_000),
                            updated: registration["updatedAt"].number.map { Date(timeIntervalSince1970: $0 / 1_000) },
                            mailbox: registration["messagingSocketPath"].string)
    }

    func read(_ session: AgentSession) async throws -> AgentReading {
        var reading = AgentReading(entries: ClaudeRecord.entries(try await record(of: session.id, #"tail -c 1500000 "$file""#)))
        if session.status == .waitingForApproval { reading.approval = reading.entries.last { $0.speaker == .action }?.text }
        return reading
    }

    /// Says who the words come from. Claude Code tells the session only that another program sent them.
    static let note = "\n\n(The user said this to Open Voice Cursor, which passes it on. Answer in this session.)"

    /// Only the session's own record shows that a message arrived: a session can still hold or refuse one it was handed.
    func send(_ text: String, to session: AgentSession) async throws -> AgentDelivery {
        guard let address = session.mailbox else { return .refused("the session takes no messages") }
        let message = text + Self.note, size = try await record(of: session.id, #"wc -c <"$file""#).first?.number ?? 0
        if let refusal = try await mailbox.send(message, to: address, on: computer) { return .refused(refusal) }
        for _ in 0..<15 {
            let written = try await record(of: session.id, #"tail -c "+$2" "$file""#, String(Int(size) + 1))
            if let found = ClaudeRecord.delivery(of: message, in: written), found == .arrived || session.status != .idle { return found }
            try await Task.sleep(for: .milliseconds(200))
        }
        return .unconfirmed
    }

    func start(_ task: String, in folder: String) async throws -> AgentSession {
        // Into a file: what it leaves running would hold a pipe open for good.
        let answer = try await computer.run(#"""
            cd -- "$1" && said=$(mktemp) || exit 1
            "$claude" --bg -- "$2" >"$said" 2>&1 </dev/null
            status=$?
            cat "$said"; rm -f "$said"
            exit $status
            """#, [folder, task], seconds: 25)
        guard answer.status != 127 else { throw AgentFailure.notInstalled(.claude) }
        guard !answer.text.contains("not trusted") else {
            throw AgentFailure("Claude Code does not trust this folder yet. The user has to run claude there once and accept it.")
        }
        guard answer.status == 0, let id = Self.startedID(in: answer.text) else { throw AgentFailure("Claude Code did not start a session.") }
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
    static func newPage(_ task: String, folder: String?) -> URL? {
        var address = URLComponents(string: "claude://code/new")
        address?.queryItems = [URLQueryItem(name: "q", value: task)] + (folder.map { [URLQueryItem(name: "folder", value: $0)] } ?? [])
        return address?.url
    }

    func stop(_ session: AgentSession) async throws {
        let answer = try await computer.run(#"exec "$claude" stop "$1""#, [String(session.id.prefix(8))], seconds: 15)
        guard answer.status == 0 else { throw AgentFailure("Claude Code did not stop it.") }
    }

    /// Reads from `~/.claude/projects/<folder>/<session>.jsonl`. A session that moved folder has more than one; the newest counts.
    private func record(of id: String, _ part: String, _ argument: String = "") async throws -> [JSON] {
        let find = #"file=$(ls -t "$home"/projects/*/"$1".jsonl 2>/dev/null | head -n 1); [ -n "$file" ] || exit 0; "#
        return ClaudeRecord.lines(try await computer.run(Self.home + find + part, [id, argument], seconds: 10).output)
    }
}
