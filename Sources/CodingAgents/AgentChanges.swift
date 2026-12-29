import os

/// Something in a session that the user may want to know: its work is over, or it cannot go on without them.
public struct AgentChange: Sendable, Equatable {
    public enum Kind: Sendable { case ended, needsUser }
    public let session: AgentSummary, kind: Kind
}

/// Finds what is new between two looks at the open sessions. What happens between two looks and is over again is missed.
public struct AgentChanges: Sendable {
    private var states: [String: AgentSummary.State] = [:]
    private var hasLooked = false

    public init() {}

    /// What is new, and the sessions for which older news no longer holds.
    public mutating func take(_ listings: [AgentApp: AgentListing]) -> (news: [AgentChange], settled: Set<String>) {
        var news = [AgentChange](), settled = Set<String>(), next = [String: AgentSummary.State]()
        for (app, listing) in listings {
            let before = states.filter { $0.key.hasPrefix(app.rawValue + ":") }
            // A list that could not be read says nothing about its sessions.
            if listing.sessions.isEmpty, listing.problem != nil { next.merge(before) { $1 }; continue }
            for session in listing.sessions {
                let old = before[session.id]
                // The state cannot be read for a moment, so what was known of it stays.
                let state = session.state == .unknown ? old ?? .unknown : session.state
                next[session.id] = state
                if state.needsUser {
                    if old?.needsUser != true, !session.isTwin { news.append(AgentChange(session: session, kind: .needsUser)) }
                } else if old?.needsUser == true || old != state && state == .working {
                    settled.insert(session.id)
                }
                if old == .working, state == .idle, !session.isTwin { news.append(AgentChange(session: session, kind: .ended)) }
            }
            settled.formUnion(before.filter { $0.value.needsUser && next[$0.key] == nil }.keys)
        }
        defer { (states, hasLooked) = (next, true) }
        // What was already so when the app was opened is not news.
        return (hasLooked ? news.sorted { $0.session.updated > $1.session.updated } : [], settled)
    }

    public var isAnyWorking: Bool { states.values.contains(.working) }
}

extension AgentSummary.State {
    public var needsUser: Bool { [.needsApproval, .hasQuestion, .needsUser].contains(self) }
}

/// The sessions Open Voice Cursor has given something to since it was opened, by voice or on the screen.
public final class AgentLedger: Sendable {
    public static let shared = AgentLedger()
    private let ids = OSAllocatedUnfairLock(initialState: Set<String>())

    public func contains(_ id: String) -> Bool { ids.withLock { $0.contains(id) } }
    func add(_ session: AgentSession) { _ = ids.withLock { $0.insert("\(session.app.rawValue):\(session.id)") } }
}
