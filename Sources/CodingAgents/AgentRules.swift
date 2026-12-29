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
        switch session.status {
        case .waitingForApproval: "it is waiting for the user's approval, which only the user can give, in \(session.place)"
        case .unknown: "its state cannot be read, so it may be waiting for an approval"
        case .working, .idle, .waitingForAnswer, .closed: nil
        }
    }

    /// Why a session cannot be stopped from here.
    static func stopRefusal(for session: AgentSession) -> String? {
        switch session.host {
        case .service, .background: nil
        case .program, .terminal, .claudeApp: "\(session.place) can only be stopped in its own window"
        }
    }
}
