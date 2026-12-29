import Foundation

/// What Codex says about a session, in this module's words.
enum CodexThread {
    static func session(_ thread: JSON, status: AgentSession.Status, host: AgentSession.Host) -> AgentSession? {
        // One with a parent is a helper of another session.
        guard let id = thread["id"].string, thread["parentThreadId"].string == nil else { return nil }
        let title = [thread["name"].string, thread["preview"].string].compactMap { $0 }.first { !$0.isEmpty }
        return AgentSession(app: .codex, id: id, title: title ?? "New session", folder: thread["cwd"].string ?? "", status: status, host: host,
                            started: Date(timeIntervalSince1970: thread["createdAt"].number ?? 0),
                            updated: thread["updatedAt"].number.map { Date(timeIntervalSince1970: $0) })
    }

    static func status(_ status: JSON) -> AgentSession.Status {
        let flags = status["activeFlags"].array.compactMap(\.string)
        if flags.contains("waitingOnApproval") { return .waitingForApproval }
        if flags.contains("waitingOnUserInput") { return .waitingForAnswer }
        return switch status["type"].string {
        case "active": .working
        case "idle": .idle
        default: .unknown
        }
    }

    static func entries(_ turn: JSON) -> [AgentEntry] {
        let entries = turn["items"].array.compactMap(entry)
        switch turn["status"].string {
        case "failed": return entries + [AgentEntry(speaker: .status, text: "This turn failed. " + (turn["error"]["message"].string ?? ""))]
        case "interrupted" where !turn["completedAt"].isMissing: return entries + [AgentEntry(speaker: .status, text: "This turn was stopped.")]
        default: return entries
        }
    }

    /// To a second server, work that goes on in another program looks interrupted, but without an end. So does work that was cut off
    /// when an earlier program quit, and that began before the one that has the session open now.
    static func isUnderWay(_ turn: JSON, holderStarted: Double?) -> Bool {
        if turn["status"].string == "inProgress" { return true }
        guard turn["status"].string == "interrupted", turn["completedAt"].isMissing, let start = turn["startedAt"].number else { return false }
        return start >= (holderStarted ?? 0)
    }

    static func ending(_ turn: JSON) -> AgentEnding? {
        switch turn["status"].string {
        case "failed": .failed
        case "interrupted" where !turn["completedAt"].isMissing: .interrupted
        default: nil
        }
    }

    private static func entry(_ item: JSON) -> AgentEntry? {
        switch item["type"].string {
        case "userMessage": AgentEntry(speaker: .user, text: text(item))
        case "agentMessage": item["questions"].isMissing ? AgentEntry(speaker: .agent, text: text(item)) : AgentEntry(speaker: .question, text: item["questions"].text)
        case "commandExecution": AgentEntry(speaker: .action, text: "Command \(item["command"].string ?? "") (\(item["status"].string ?? ""))")
        case "fileChange": AgentEntry(speaker: .action, text: "Changed files: " + item["changes"].array.compactMap { $0["path"].string }.joined(separator: ", "))
        default: nil
        }
    }

    private static func text(_ item: JSON) -> String { item["text"].string ?? item["content"].array.compactMap { $0["text"].string }.joined(separator: "\n") }

    /// Whether a turn that began since then was given this message.
    static func carries(_ message: String, since: Double, _ turn: JSON) -> Bool {
        turn["startedAt"].number ?? 0 >= since && turn["items"].array.contains { $0["type"].string == "userMessage" && text($0) == message }
    }

    /// Who writes which session, from `lsof -F pn` on the folder of locks.
    static func holders(_ listing: String) -> [String: Int32] {
        var holder: Int32?, held = [String: Int32]()
        for line in listing.split(separator: "\n") {
            if line.hasPrefix("p") { holder = Int32(line.dropFirst()) }
            let name = (line as NSString).lastPathComponent
            if line.hasPrefix("n"), name.hasSuffix(".lock"), !name.hasPrefix("."), let holder { held[String(name.dropLast(5))] = holder }
        }
        return held
    }
}
