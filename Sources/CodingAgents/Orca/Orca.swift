import AppKit

/// The agents of Orca's workspaces, chats and terminals alike, through the `orca` command the app brings along.
struct Orca: Sendable {
    let programs: Programs
    private static let bundle = "com.stablyai.orca"

    static var isInstalled: Bool { NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) != nil }
    /// Its command would open the app, so it is only asked while the app is there.
    static var app: URL? { NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first?.bundleURL }

    func list() async throws -> [AgentSession] {
        try await ask(["agent", "list"])["agents"].array.compactMap(Self.session)
    }

    static func session(_ row: JSON) -> AgentSession? {
        // One in a terminal has no id before it first reports to Orca.
        guard let id = row["orcaSessionId"].string ?? row["paneKey"].string else { return nil }
        let status: AgentSession.Status = switch row["state"].string {
        case "working": .working
        case "done": .idle
        // Which of the two it is depends on the agent, so neither says that only a question is open.
        case "blocked", "waiting": .waitingForUser
        default: .unknown
        }
        // `<repository>::<path>` for a folder on this Mac.
        let path = row["worktreeId"].string?.components(separatedBy: "::").dropFirst().joined(separator: "::") ?? ""
        let workspace = [row["repo"].string, row["workspace"].string].compactMap { $0 }.joined(separator: " › ")
        let updated = Date(timeIntervalSince1970: (row["updatedAt"].number ?? 0) / 1_000)
        let title = [row["title"].string, row["workspace"].string].compactMap { $0 }.first { !$0.isEmpty }
        return AgentSession(app: .orca, id: id, title: title ?? "New session", folder: path.isEmpty ? workspace : path, status: status,
                            host: .orca(agent: name(row["agent"].string), isChat: row["kind"].string == "chat"), started: updated, updated: updated)
    }

    private static func name(_ agent: String?) -> String {
        guard let agent, !agent.isEmpty else { return "An agent" }
        return AgentApp(rawValue: agent)?.name ?? agent.prefix(1).uppercased() + agent.dropFirst()
    }

    func read(_ session: AgentSession) async throws -> AgentReading {
        AgentReading(entries: Self.entries(try await ask(["agent", "read", "--id", Self.address(session), "--limit", "40"])))
    }

    static func entries(_ reading: JSON) -> [AgentEntry] {
        reading["entries"].array.flatMap { entry -> [AgentEntry] in
            func tool(_ tool: JSON) -> AgentEntry { AgentEntry(speaker: .action, text: [tool["name"].string, tool["state"].string.map { "(\($0))" }].compactMap { $0 }.joined(separator: " ")) }
            let text = entry["text"].string ?? ""
            switch entry["kind"].string {
            case "message": return (text.isEmpty ? [] : [AgentEntry(speaker: entry["role"].string == "user" ? .user : .agent, text: text)]) + entry["tools"].array.map(tool)
            case "tool": return [tool(entry)]
            case "error": return [AgentEntry(speaker: .status, text: text)]
            default: return text.isEmpty ? [] : [AgentEntry(speaker: entry["pending"].isTrue ? .question : .status, text: text)]
            }
        }
    }

    /// Orca takes a message for a chat only. A busy one keeps it until its turn is over.
    func send(_ text: String, to session: AgentSession) async throws -> AgentDelivery {
        let before = try await read(session).entries.filter { $0.speaker == .user && $0.text == text }.count
        _ = try await ask(["agent", "send", "--id", Self.address(session), "--text", text])
        if session.status == .working { return .queued }
        for _ in 0..<8 {
            try await Task.sleep(for: .milliseconds(300))
            if let now = try? await read(session).entries.filter({ $0.speaker == .user && $0.text == text }).count, now > before { return .arrived }
        }
        return .unconfirmed
    }

    private static func address(_ session: AgentSession) -> String { "orca_session_id:\(session.id)" }

    private func ask(_ arguments: [String]) async throws -> JSON {
        guard let app = Self.app else { throw AgentFailure("Orca is not open.") }
        let program = app.appendingPathComponent("Contents/Resources/bin/orca")
        guard FileManager.default.isExecutableFile(atPath: program.path) else { throw AgentFailure("This Orca has no command to ask. Update Orca.") }
        return try Self.result(JSON(data: try await programs.run(program, arguments + ["--json"], seconds: 10).output))
    }

    static func result(_ answer: JSON) throws -> JSON {
        guard answer["ok"].isTrue else { throw AgentFailure(answer["error"]["message"].string ?? "Orca did not answer.") }
        return answer["result"]
    }
}
