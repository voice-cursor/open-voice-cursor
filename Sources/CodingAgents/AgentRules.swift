import Foundation

/// What may be done with a session. Nothing here answers an approval or deletes a conversation.
enum AgentRules {
    enum Match: Equatable { case one(AgentSession), several([AgentSession]), none }

    /// A ref must name exactly one session. It is a listed ref, a whole id, or at least six characters of one.
    static func find(_ ref: String, in sessions: [AgentSession]) -> Match {
        let wanted = ref.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let exact = sessions.filter { $0.id.lowercased() == wanted || $0.ref.lowercased() == wanted }
        guard exact.isEmpty else { return match(exact) }
        let app = app(of: wanted), part = app == nil ? wanted : String(wanted.drop { $0 != ":" }.dropFirst())
        guard part.count >= 6 else { return .none }
        return match(sessions.filter { (app == nil || app == $0.app) && $0.id.lowercased().contains(part) })
    }

    /// The agent a ref belongs to, when it says so.
    static func app(of ref: String) -> AgentApp? {
        ref.contains(":") ? AgentApp(rawValue: String(ref.prefix { $0 != ":" }).lowercased()) : nil
    }

    private static func match(_ found: [AgentSession]) -> Match {
        found.count > 1 ? .several(found) : found.first.map(Match.one) ?? .none
    }

    /// Why a session gets no message now. Words sent to one that waits for an approval could be taken as the answer.
    static func refusal(for session: AgentSession) -> String? {
        if case .orca(_, isChat: false) = session.host { return "Orca passes messages to its chats only, and this one runs in a terminal of Orca" }
        if session.app == .claude, session.host == .nowhere { return "it is not open. It can be opened again in a terminal with: claude --resume \(session.id)" }
        return switch session.status {
        case .waitingForApproval: "it is waiting for the user's approval, which only the user can give, in \(session.place)"
        case .waitingForUser: "it is waiting for the user, perhaps for an approval, in \(session.place)"
        case .unknown: "its state cannot be read, so it may be waiting for an approval"
        case .working, .idle, .waitingForAnswer, .closed: nil
        }
    }

    /// Orca's agents that the model does not see already as sessions of Codex or Claude Code. Those in a terminal are, and
    /// they take messages that way.
    static func onlyInOrca(_ agents: [AgentSession], beside own: [AgentSession]) -> [AgentSession] {
        agents.filter { agent in
            guard case .orca(_, isChat: true) = agent.host else { return false }
            return !own.contains { $0.host == .program("Orca") && $0.title == agent.title && $0.folder == agent.folder }
        }
    }

    /// Whether the agent's own list has this one of Orca's too. Codex and Claude Code list those in a terminal themselves.
    static func isTwin(_ agent: AgentSession, beside own: [AgentSession]) -> Bool {
        guard case .orca(let name, let isChat) = agent.host else { return false }
        return isChat ? onlyInOrca([agent], beside: own).isEmpty : [AgentApp.codex.name, AgentApp.claude.name].contains(name)
    }

    /// Why a session cannot be stopped from here.
    static func stopRefusal(for session: AgentSession) -> String? {
        switch session.host {
        case .service, .background: nil
        case .nowhere: "it is not open"
        case .program, .terminal, .claudeApp, .orca: "\(session.place) can only be stopped in its own window"
        }
    }
}
