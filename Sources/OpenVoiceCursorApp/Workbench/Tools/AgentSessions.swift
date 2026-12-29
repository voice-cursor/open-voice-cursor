import AppKit
import CodingAgents
import SwiftUI

/// The Codex and Claude Code sessions that are open on this Mac. Looked up while the page is on the screen.
struct AgentSessions: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("Open sessions").font(.system(size: 16, weight: .semibold)).accessibilityAddTraits(.isHeader)
                if isOn, let found = model.agentSessions, !found.sessions.isEmpty {
                    Text("\(found.sessions.count)").foregroundStyle(Bench.muted)
                }
            }
            if !isOn {
                note("Turn on Coding Agents to see the sessions that are open on this Mac.")
            } else if let found = model.agentSessions {
                if !found.sessions.isEmpty {
                    list(found.sessions)
                    Text("Say “What are my agents doing?”, or tell one of them something by its name.").foregroundStyle(Bench.muted)
                } else if found.problems.isEmpty {
                    note("No open sessions. Open Codex or Claude Code as you always do, and it shows up here.")
                }
                ForEach(found.problems, id: \.self) { ProblemText(words: $0) }
            } else {
                note("Looking for sessions…")
            }
        }
        .task(id: isOn) {
            while isOn, !Task.isCancelled {
                if NSApp?.occlusionState.contains(.visible) == true { await model.lookForAgentSessions() }
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    private var isOn: Bool { model.preferences.codingAgents }

    private func note(_ words: String) -> some View {
        Text(words).foregroundStyle(Bench.muted).padding(16).frame(maxWidth: .infinity, alignment: .leading).modifier(AgentCard())
    }

    private func list(_ sessions: [OpenSession]) -> some View {
        VStack(spacing: 0) {
            ForEach(sessions) { session in
                if session.id != sessions.first?.id { Bench.line.frame(height: 1) }
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(session.title).font(Bench.strong).lineLimit(1)
                        Text("\(session.place)  ·  \(session.folder)").font(Bench.small).foregroundStyle(Bench.muted).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer(minLength: 12)
                    Circle().fill(session.state.color).frame(width: 7, height: 7).accessibilityHidden(true)
                    Text(session.state.words).font(Bench.small).fixedSize()
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
                .accessibilityElement(children: .combine)
            }
        }
        .modifier(AgentCard())
    }
}

private struct AgentCard: ViewModifier {
    func body(content: Content) -> some View {
        content.background(Bench.card, in: RoundedRectangle(cornerRadius: 12)).overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Bench.line))
    }
}

private extension OpenSession.State {
    var words: String {
        switch self {
        case .working: "Working"
        case .idle: "Idle"
        case .needsApproval: "Needs your approval"
        case .hasQuestion: "Has a question for you"
        case .unknown: "State unknown"
        }
    }

    var color: Color {
        switch self {
        case .working: Bench.good
        case .needsApproval, .hasQuestion: Bench.attention
        case .idle, .unknown: Bench.muted.opacity(0.5)
        }
    }
}
