import Foundation

/// What the model reads about sessions. The one place where their text leaves for the model.
enum AgentText {
    private static let secrets = try? NSRegularExpression(pattern:
        #"(sk-[\w-]{12,}|gh[pousr]_\w{20,}|github_pat_\w{20,}|AKIA\w{12,}|xox\w-[\w-]{10,}|eyJ[\w-]{15,}\.[\w.-]+"#
        + #"|-----BEGIN [A-Z ]*PRIVATE KEY-----[\s\S]*?-----END [A-Z ]*PRIVATE KEY-----"#
        + #"|(?i:(?:password|passwd|secret|token|api[_-]?key)\s*[=:]\s*)\S+)"#)

    /// Hides what looks like a key or password, and keeps the start and the end of a long text.
    static func clean(_ text: String, limit: Int) -> String {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let secrets { text = secrets.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "[hidden]") }
        guard text.count > limit else { return text }
        return text.prefix(limit / 3) + " … " + text.suffix(limit - limit / 3)
    }

    static func list(_ sessions: [AgentSession], past: [AgentSession] = [], notes: [String], now: Date = Date()) -> String {
        var lines = ["Coding agent sessions, newest first, at \(time(now)):"]
        lines += sessions.isEmpty ? ["(none open)"] : sessions.map(row)
        if !past.isEmpty { lines += ["Not open now, used in the last days:"] + past.map(row) }
        return (lines + notes).joined(separator: "\n")
    }

    static func row(_ session: AgentSession) -> String {
        var parts = [session.ref, session.place, "“\(clean(session.title, limit: 60))”", "folder \((session.folder as NSString).abbreviatingWithTildeInPath)",
                     session.status.rawValue, "started \(time(session.started))"]
        if let updated = session.updated { parts.append("last active \(time(updated))") }
        return parts.joined(separator: " | ")
    }

    /// The last entries, with more room for what the agent said last.
    static func reading(_ reading: AgentReading, of session: AgentSession) -> String {
        let shown = reading.entries.suffix(12), last = shown.lastIndex { $0.speaker == .agent }
        var lines = [row(session)]
        lines += shown.indices.map { "\(shown[$0].speaker.rawValue): \(clean(shown[$0].text, limit: $0 == last ? 4_000 : 500))" }
        if shown.isEmpty { lines.append("(nothing recorded yet)") }
        if session.status == .waitingForApproval { lines.append("Waits for approval: \(reading.approval.map { clean($0, limit: 400) } ?? "of something its own window shows")") }
        return lines.joined(separator: "\n")
    }

    static func delivery(_ delivery: AgentDelivery, to session: AgentSession) -> String {
        switch delivery {
        case .arrived: "arrived in “\(clean(session.title, limit: 60))”"
        case .joined: "taken into what “\(clean(session.title, limit: 60))” is doing now"
        case .queued: "waiting in the queue of “\(clean(session.title, limit: 60))”: \(session.status == .working ? "it comes up when the current work ends" : session.status == .closed ? "it runs once the Codex app has opened the session" : "the program that has it open takes it from there")"
        case .unconfirmed: "handed over, but not confirmed: the session does not show it yet. Do not send it again; read the session"
        case .refused(let reason): "not sent: \(reason)"
        }
    }

    /// Local time with the weekday, so that "yesterday's session" can be told from today's.
    static func time(_ date: Date, zone: TimeZone = .current) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = zone
        format.dateFormat = "yyyy-MM-dd EEE HH:mm"
        return format.string(from: date)
    }
}
