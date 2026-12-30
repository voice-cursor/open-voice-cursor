import Foundation

/// A coding agent this Mac can run.
public enum AgentApp: String, CaseIterable, Sendable {
    case codex, claude, orca

    public var name: String {
        switch self {
        case .codex: "Codex"
        case .claude: "Claude Code"
        case .orca: "Orca"
        }
    }
}

/// One conversation with a coding agent.
struct AgentSession: Sendable, Equatable {
    enum Status: String, Sendable {
        case working, idle
        case waitingForApproval = "waiting for the user's approval"
        case waitingForAnswer = "waiting for an answer"
        /// Blocked or waiting, and it does not say for what.
        case waitingForUser = "waiting for the user"
        /// Not open anywhere, but still there to read and to go on with.
        case closed
        case unknown = "state unknown"
    }

    /// Who runs it, which decides how it can be reached.
    enum Host: Sendable, Equatable {
        /// Codex's own background service.
        case service
        /// A program that runs a Codex of its own, by its name when it is known.
        case program(String?)
        case terminal, background, claudeApp
        /// One of the agents in an Orca workspace.
        case orca(agent: String, isChat: Bool)
        /// Only its record is there.
        case nowhere
    }

    let app: AgentApp
    let id: String
    var title: String
    var folder: String
    var status: Status
    var host: Host
    var started: Date
    var updated: Date?
    /// Where a Claude Code session takes messages.
    var mailbox: String?

    /// How the model names it.
    var ref: String { "\(app.rawValue):\(app == .codex ? id.suffix(8) : id.prefix(8))" }

    var place: String {
        switch host {
        case .service: "\(app.name) in a terminal"
        case .program(let name): name.map { "\(app.name) in \($0)" } ?? "\(app.name) in another app"
        case .terminal: "\(app.name) in a terminal"
        case .background: "\(app.name) in the background"
        case .claudeApp: "\(app.name) in the Claude app"
        case .orca(let agent, let isChat): "\(agent) \(isChat ? "chat" : "terminal") in Orca"
        case .nowhere: "\(app.name), not open"
        }
    }
}

/// One line of what was said and done in a session.
struct AgentEntry: Sendable, Equatable {
    enum Speaker: String, Sendable { case user, agent, action, question, status }
    let speaker: Speaker
    let text: String
}

/// The latest part of a session's own record.
struct AgentReading: Sendable, Equatable {
    var entries: [AgentEntry] = []
    /// What it wants to be allowed to do, when the record says so.
    var approval: String?
    var ending: AgentEnding?
}

/// What is known of a message after it was handed over.
enum AgentDelivery: Sendable, Equatable {
    /// It is in the session's record.
    case arrived
    /// The agent takes it into the work it is doing now.
    case joined
    /// It waits until the session is free.
    case queued
    /// Handed over, but the record does not show it.
    case unconfirmed
    case refused(String)
}

/// Why something could not be done, in words for the model. Never holds what a session says.
struct AgentFailure: Error, Equatable {
    let message: String
    init(_ message: String) { self.message = message }

    static func notInstalled(_ app: AgentApp) -> AgentFailure { .init("\(app.name) is not installed on this Mac, or was not found.") }
    static let timedOut = AgentFailure("It did not answer in time.")
    static let closed = AgentFailure("The connection closed.")
}
