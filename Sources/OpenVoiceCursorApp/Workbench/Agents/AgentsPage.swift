import AppKit
import CodingAgents
import SwiftUI

enum AgentFilter: String, CaseIterable {
    case open = "Open", active = "Active", all = "All"

    func takes(_ session: AgentSummary) -> Bool {
        switch self {
        case .open: session.state != .closed
        case .active: session.state == .working || session.state.needsUser
        case .all: true
        }
    }
}

extension AgentSummary.State {
    var needsUser: Bool { [.needsApproval, .hasQuestion, .needsUser].contains(self) }

    var words: String {
        switch self {
        case .working: "Working"
        case .idle: "Idle"
        case .needsApproval: "Needs your approval"
        case .hasQuestion: "Has a question"
        case .needsUser: "Waits for you"
        case .unknown: "State unknown"
        case .closed: "Not open"
        }
    }

    var color: Color {
        switch self {
        case .working: Bench.good
        case .needsApproval, .hasQuestion, .needsUser: Bench.attention
        case .idle, .unknown: Bench.muted.opacity(0.5)
        case .closed: .clear
        }
    }
}

/// Every session of the coding agents: a tab for each agent, and in it what waits for the user first.
struct AgentsPage: View {
    @ObservedObject var model: AppModel
    @ObservedObject var place: BenchPlace
    @ObservedObject var board: AgentBoard
    var now = Date()

    private var isOn: Bool { model.preferences.codingAgents }

    var body: some View {
        if isOn { sessions } else { off }
    }

    private var off: some View {
        VStack(spacing: 14) {
            Image(systemName: "terminal").font(.system(size: 30)).foregroundStyle(Bench.muted)
            Text("Your coding agents in one place").font(.system(size: 18, weight: .semibold))
            Text("See the Codex, Claude Code and Orca sessions of this Mac, and talk to them by voice.").foregroundStyle(Bench.muted)
            HStack(spacing: 8) {
                Button("Turn On") { model.change { $0.codingAgents = true } }.buttonStyle(BenchMainButton())
                Button("What It Can Access") { place.page = .tool(Tool.agents.id) }.buttonStyle(BenchButton())
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: The lists

    private var sessions: some View {
        let all = board.sessions(place.agent), matching = all.filter { $0.matches(place.agentSearch) }
        let shown = matching.filter(place.agentFilter.takes)
        return VStack(spacing: 0) {
            tabs
            HStack(spacing: 8) {
                ForEach(AgentFilter.allCases, id: \.self) { filter in
                    let count = matching.filter(filter.takes).count
                    // Of all there is only as many as were read.
                    let more = filter == .all && board.past[place.agent]?.hasMore == true
                    BenchPill(words: "\(filter.rawValue)  \(count)\(more ? "+" : "")", isOn: place.agentFilter == filter) { place.agentFilter = filter }
                }
                Spacer()
                SearchField(prompt: "Search titles and folders", text: $place.agentSearch)
                    .frame(width: 250)
                    .background(Bench.field, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Bench.line))
            }
            .padding(.horizontal, 24)
            .frame(height: 56)
            ForEach(board.problems(place.agent), id: \.self) { problem in
                Text(problem).foregroundStyle(Bench.muted).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 24).padding(.bottom, 12)
            }
            if shown.isEmpty {
                Text(nothing(all)).foregroundStyle(Bench.muted).multilineTextAlignment(.center).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else { list(groups(shown)) }
        }
        .task {
            while !Task.isCancelled {
                if NSApp?.occlusionState.contains(.visible) == true { await board.lookForOpen() }
                try? await Task.sleep(for: .seconds(5))
            }
        }
        .task(id: place.agent) {
            while !Task.isCancelled {
                if NSApp?.occlusionState.contains(.visible) == true { await board.lookForPast(place.agent) }
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    private func nothing(_ all: [AgentSummary]) -> String {
        if board.open == nil { return "Looking for sessions…" }
        if !place.agentSearch.isEmpty { return "No session matches." }
        switch place.agentFilter {
        case .active: return "Nothing is working or waiting for you."
        case .open: return "No open session." + (all.isEmpty ? "" : " Earlier ones are under All.")
        case .all: return board.problems(place.agent).isEmpty ? "No sessions yet. Use \(place.agent.name) as you always do, and they show up here." : ""
        }
    }

    private var tabs: some View {
        HStack(spacing: 22) {
            ForEach(AgentApp.allCases, id: \.self) { app in
                let isShown = place.agent == app, open = board.open?[app]?.sessions ?? []
                Button { place.agent = app } label: {
                    HStack(spacing: 7) {
                        Text(app.name).font(isShown ? Bench.strong : Bench.body)
                        if !open.isEmpty { Text("\(open.count)").font(Bench.small).foregroundStyle(Bench.muted) }
                        if open.contains(where: \.state.needsUser) { Circle().fill(Bench.attention).frame(width: 6, height: 6).accessibilityLabel("Waits for you") }
                    }
                    .foregroundStyle(isShown ? Bench.text : Bench.muted)
                    .frame(height: 44)
                    .overlay(alignment: .bottom) { (isShown ? Bench.text : .clear).frame(height: 2) }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isShown ? .isSelected : [])
            }
            Spacer()
        }
        .padding(.horizontal, 24)
        .overlay(alignment: .bottom) { Bench.line.frame(height: 1) }
    }

    private struct Group: Identifiable {
        var id: String { name }
        let name: String, sessions: [AgentSummary]
    }

    /// What waits for the user, what works, what is open, and then the rest by day.
    private func groups(_ sessions: [AgentSummary]) -> [Group] {
        let calendar = Calendar.current
        let open = [Group(name: "Waits for you", sessions: sessions.filter { $0.state.needsUser }), Group(name: "Working", sessions: sessions.filter { $0.state == .working }),
                    Group(name: "Open", sessions: sessions.filter { $0.state == .idle || $0.state == .unknown })]
        let days = Dictionary(grouping: sessions.filter { $0.state == .closed }) { calendar.startOfDay(for: $0.updated) }.sorted { $0.key > $1.key }
            .map { Group(name: "\(TasksPage.name($0, now: now, calendar: calendar)), not open", sessions: $1) }
        return open.filter { !$0.sessions.isEmpty } + days
    }

    private func list(_ groups: [Group]) -> some View {
        ScrollView {
            LazyVStack(spacing: 0, pinnedViews: .sectionHeaders) {
                Section {
                    ForEach(groups) { group in
                        Text(group.name).font(Bench.small).foregroundStyle(Bench.muted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(EdgeInsets(top: 12, leading: 24, bottom: 6, trailing: 24))
                            .overlay(alignment: .top) { Bench.line.frame(height: 1) }
                        ForEach(group.sessions) { session in AgentRowButton(session: session, now: now) { place.page = .agent(session.id) } }
                    }
                    if place.agentFilter == .all, place.agentSearch.isEmpty, board.past[place.agent]?.hasMore == true {
                        Button("Show More") { Task { await board.lookForPast(place.agent, more: true) } }.buttonStyle(BenchButton()).padding(16)
                    }
                } header: {
                    AgentRow(dot: .clear, cells: ["Session", "State", "Runs in", "Folder", "Last used"], isHead: true).frame(height: 30).background(Bench.background)
                }
            }
        }
        // Another choice is looked at from its top.
        .id(place.agent.rawValue + place.agentFilter.rawValue + place.agentSearch)
    }
}

extension AgentSummary {
    func matches(_ search: String) -> Bool {
        let words = search.split(separator: " ")
        return words.allSatisfy { "\(title) \(folder) \(place)".localizedCaseInsensitiveContains($0) }
    }

    /// The agent has a tab of its own, so its name is left out.
    var spot: String {
        if state == .closed { return "" }
        let start = "\(app.name) in "
        guard place.hasPrefix(start) else { return place.replacingOccurrences(of: " in Orca", with: "") }
        let spot = place.dropFirst(start.count)
        return spot.hasPrefix("a ") ? spot.dropFirst(2).capitalized : spot.hasPrefix("the ") ? spot.dropFirst(4).prefix(1).uppercased() + spot.dropFirst(5) : String(spot)
    }

    func used(_ now: Date) -> String {
        if updated.timeIntervalSince1970 <= 0 { return "" }
        return Calendar.current.isDate(updated, inSameDayAs: now) || state == .closed && now.timeIntervalSince(updated) < 6 * 86_400
            ? updated.formatted(date: .omitted, time: .shortened) : updated.formatted(.dateTime.month(.abbreviated).day().locale(Locale(identifier: "en_US")))
    }
}

private struct AgentRowButton: View {
    let session: AgentSummary
    let now: Date
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            AgentRow(dot: session.state.color, cells: [session.title.split(whereSeparator: \.isNewline).joined(separator: " "), session.state == .closed ? "" : session.state.words,
                                                       session.spot, session.folder, session.used(now)])
                .frame(height: 38)
                .background(isHovering ? Bench.hover : .clear)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
    }
}

private struct AgentRow: View {
    let dot: Color
    let cells: [String]
    var isHead = false

    var body: some View {
        HStack(spacing: 14) {
            Circle().fill(dot).frame(width: 7, height: 7)
            Text(verbatim: cells[0]).foregroundStyle(isHead ? Bench.muted : Bench.text).frame(maxWidth: .infinity, alignment: .leading)
            Text(verbatim: cells[1]).frame(width: 128, alignment: .leading)
            Text(verbatim: cells[2]).frame(width: 110, alignment: .leading)
            Text(verbatim: cells[3]).truncationMode(.middle).frame(width: 190, alignment: .leading)
            Text(verbatim: cells[4]).frame(width: 66, alignment: .trailing)
        }
        .font(isHead ? Bench.small : Bench.body)
        .foregroundStyle(Bench.muted)
        .lineLimit(1)
        .padding(.horizontal, 24)
        .frame(maxHeight: .infinity)
        .overlay(alignment: .top) { Bench.line.frame(height: 1) }
    }
}
