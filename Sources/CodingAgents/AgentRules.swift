import Foundation

/// What may be done with a session. Nothing here answers an approval or deletes a conversation.
enum AgentRules {
    enum Match: Equatable { case one(AgentSession), several([AgentSession]), none }

    /// A ref must name exactly one session. It is a listed ref, a whole id, or at least six characters of one.
    static func find(_ ref: String, in sessions: [AgentSession]) -> Match {
        let wanted = ref.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let exact = sessions.filter { $0.id.lowercased() == wanted || $0.ref.lowercased() == wanted }
        guard exact.isEmpty else { return match(exact) }
        let app = app(of: wanted), computer = computer(of: wanted), name = String(wanted.prefix { $0 != "@" })
        let part = app == nil ? name : String(name.drop { $0 != ":" }.dropFirst())
        guard part.count >= 6 else { return .none }
        return match(sessions.filter {
            (app == nil || app == $0.app) && (computer == nil || computer == $0.computer?.lowercased()) && $0.id.lowercased().contains(part)
        })
    }

    /// The agent a ref belongs to, when it says so.
    static func app(of ref: String) -> AgentApp? {
        ref.contains(":") ? AgentApp(rawValue: String(ref.prefix { $0 != ":" }).lowercased()) : nil
    }

    /// The other computer a ref is for, when it says so.
    static func computer(of ref: String) -> String? {
        ref.contains("@") ? String(ref.drop { $0 != "@" }.dropFirst()).trimmingCharacters(in: .whitespaces).lowercased() : nil
    }

    /// A folder on another computer is written `computer:folder`.
    static func place(_ path: String, among computers: [String]) -> (computer: String?, folder: String) {
        guard let computer = computers.first(where: { path.lowercased().hasPrefix($0.lowercased() + ":") }) else { return (nil, path) }
        let folder = String(path.dropFirst(computer.count + 1))
        return (computer, folder.isEmpty ? "~" : folder)
    }

    /// What the user typed, as one name for `ssh`. Nil when it could be taken for something else, such as an option.
    static func host(_ typed: String) -> String? {
        var name = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.hasPrefix("ssh ") { name = name.dropFirst(4).trimmingCharacters(in: .whitespaces) }
        let isPlain = name.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) || "@._-:[]%".unicodeScalars.contains($0) }
        return name.isEmpty || name.hasPrefix("-") || !isPlain ? nil : name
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
