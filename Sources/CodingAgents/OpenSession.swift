import Foundation

/// An open session as the user sees it in a list.
public struct OpenSession: Identifiable, Sendable, Equatable {
    public enum State: Sendable { case working, idle, needsApproval, hasQuestion, unknown }

    public let id: String
    public let title: String
    public let folder: String
    /// The agent and where it runs, such as "Codex in a terminal".
    public let place: String
    public let state: State

    public init(id: String, title: String, folder: String, place: String, state: State) {
        (self.id, self.title, self.folder, self.place, self.state) = (id, title, folder, place, state)
    }
}

extension OpenSession {
    /// Nil for a session that is not open anywhere.
    init?(_ session: AgentSession) {
        let state: State
        switch session.status {
        case .working: state = .working
        case .idle: state = .idle
        case .waitingForApproval: state = .needsApproval
        case .waitingForAnswer: state = .hasQuestion
        case .unknown: state = .unknown
        case .closed: return nil
        }
        self.init(id: "\(session.app.rawValue):\(session.id)", title: AgentText.clean(session.title, limit: 90),
                  folder: (session.folder as NSString).abbreviatingWithTildeInPath, place: session.place, state: state)
    }
}
