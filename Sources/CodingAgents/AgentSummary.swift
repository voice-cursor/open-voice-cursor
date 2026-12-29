import Foundation

/// A session as the user sees it in a list.
public struct AgentSummary: Identifiable, Sendable, Equatable {
    /// `closed` is one that no program has open now.
    public enum State: Sendable { case working, idle, needsApproval, hasQuestion, needsUser, unknown, closed }

    public let id: String
    public let app: AgentApp
    public let title: String
    public let folder: String
    /// The agent and where it runs, such as "Codex in a terminal".
    public let place: String
    public let state: State
    public let updated: Date
    /// Orca shows it, and its own agent lists it as well.
    public var isTwin = false

    public init(id: String, app: AgentApp, title: String, folder: String, place: String, state: State, updated: Date) {
        (self.id, self.app, self.title, self.folder, self.place, self.state, self.updated) = (id, app, title, folder, place, state, updated)
    }
}

/// The sessions of one agent, or why they are not there.
public struct AgentListing: Sendable, Equatable {
    public var sessions: [AgentSummary]
    public var problem: String?
    /// There are older ones than those asked for.
    public var hasMore: Bool

    public init(_ sessions: [AgentSummary] = [], problem: String? = nil, hasMore: Bool = false) {
        (self.sessions, self.problem, self.hasMore) = (sessions, problem, hasMore)
    }
}

public enum AgentEnding: Sendable { case failed, interrupted }

/// What was said in a session last, and what can be done with it from here.
public struct AgentConversation: Sendable, Equatable {
    public struct Line: Sendable, Equatable {
        public enum Speaker: Sendable { case user, agent, action, question, status }
        public let speaker: Speaker, text: String
        public init(_ speaker: Speaker, _ text: String) { (self.speaker, self.text) = (speaker, text) }
    }

    public var lines: [Line]
    /// How its last work ended, when that was not by being done.
    public var ending: AgentEnding?
    /// Why it takes no message now.
    public var refusal: String?
    public var canStop: Bool
    /// The app that can show it.
    public var opensIn: String?
    /// What goes on with it in a terminal, for one that is not open.
    public var command: String?
    /// The session could not be found or read.
    public var problem: String?

    public init(_ lines: [Line] = [], ending: AgentEnding? = nil, refusal: String? = nil, canStop: Bool = false, opensIn: String? = nil, command: String? = nil, problem: String? = nil) {
        (self.lines, self.ending, self.refusal, self.canStop, self.opensIn, self.command, self.problem) = (lines, ending, refusal, canStop, opensIn, command, problem)
    }
}

/// The sessions as the user manages them on the screen. Nothing here goes to a model service.
public protocol AgentShelf: Sendable {
    /// Those a program has open now.
    func open() async -> [AgentApp: AgentListing]
    /// Those nobody has open, the last used first.
    func past(_ app: AgentApp, limit: Int) async -> AgentListing
    func conversation(_ id: String) async -> AgentConversation
    /// What became of a message, and whether it was handed over.
    func message(_ text: String, to id: String) async -> (isSent: Bool, words: String)
    func stop(_ id: String) async -> String
    func show(_ id: String) async
}

extension AgentSummary {
    init(_ session: AgentSession) {
        let state: State = switch session.status {
        case .working: .working
        case .idle: .idle
        case .waitingForApproval: .needsApproval
        case .waitingForAnswer: .hasQuestion
        case .waitingForUser: .needsUser
        case .unknown: .unknown
        case .closed: .closed
        }
        self.init(id: "\(session.app.rawValue):\(session.id)", app: session.app, title: AgentText.clean(session.title, limit: 90),
                  folder: (session.folder as NSString).abbreviatingWithTildeInPath, place: session.place, state: state, updated: session.updated ?? session.started)
    }
}
