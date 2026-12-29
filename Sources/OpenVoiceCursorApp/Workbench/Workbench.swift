import AppKit
import SwiftUI

/// The app's one window: a slim rail, the page, and a line about what is going on.
struct Workbench: View {
    struct Actions {
        var voice: () -> Void = {}
        var send: (String) -> Void = { _ in }
        /// Back to the panel of the running session.
        var resume: () -> Void = {}
        var showRecordings: () -> Void = {}
    }

    @ObservedObject var model: AppModel
    @ObservedObject var place: BenchPlace
    var actions = Actions()

    /// Only Home is held back. A running session has all it needs.
    private var isHeld: Bool { place.page == .home && !model.hasLive && !place.isSetupClosed }
    /// Whoever has been through the setup is not sent there again because of a key.
    private var needsFix: Bool { isHeld && model.wasSetUp && model.preferences.voice != nil && (model.setupNeeded == .model || place.isFixing) }
    private var needed: SetupStep? { isHeld && !needsFix ? place.setup ?? model.setupNeeded : nil }

    var body: some View {
        bench
            .disabled(needed != nil || needsFix)
            .accessibilityHidden(needed != nil || needsFix)
            .overlay {
                if needsFix { FixModelView(model: model, place: place, board: model.board) }
                else if let needed { SetupView(model: model, place: place, board: model.board, step: needed) }
            }
            .font(Bench.body)
            .foregroundStyle(Bench.text)
            .ignoresSafeArea()
            .onChange(of: needed, initial: true) { if place.setup != needed { place.setup = needed } }
            .onChange(of: model.setupNeeded) { if model.setupNeeded == nil { place.isSetupClosed = false } }
            .frame(minWidth: 860, minHeight: 560)
            .task { await model.refreshPermissions() }
    }

    private var bench: some View {
        VStack(spacing: 0) {
            // The window's own buttons stand at the left of this row.
            Text(place.title).font(Bench.strong)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 84)
                .frame(height: 40)
                .overlay(alignment: .bottom) { Bench.line.frame(height: 1) }
            HStack(spacing: 0) {
                rail
                Bench.line.frame(width: 1)
                page.frame(maxWidth: .infinity, maxHeight: .infinity).background(Bench.background)
            }
            StatusLine(model: model, updates: model.updates)
        }
        .background(Bench.side)
    }

    @ViewBuilder private var page: some View {
        switch place.page {
        case .home: HomePage(model: model, place: place, actions: actions)
        case .tasks: TasksPage(history: model.history, place: place)
        case .task(let id): TaskPage(model: model, history: model.history, place: place, id: id, again: actions.send)
        case .agents: AgentsPage(model: model, place: place, board: model.agents)
        case .agent(let id): AgentPage(id: id, place: place, board: model.agents)
        case .tools: ToolsPage(model: model, place: place)
        case .tool(let id): if let tool = Tool.all.first(where: { $0.id == id }) { ToolPage(tool: tool, model: model, place: place) }
        case .settings: SettingsView(model: model, place: place, showRecordings: actions.showRecordings)
        }
    }

    private var rail: some View {
        VStack(spacing: 4) {
            RailButton(symbol: "house", name: "Home", isOn: place.page == .home) { place.page = .home }
            RailButton(symbol: "list.bullet", name: "Tasks", isOn: place.title == "Tasks") { place.page = .tasks }
            RailButton(symbol: "terminal", name: "Agents", isOn: place.title == "Agents") { place.page = .agents }
            RailButton(symbol: "puzzlepiece.extension", name: "Tools", isOn: place.title == "Tools") { place.page = .tools }
            Spacer()
            RailButton(symbol: "chevron.left.forwardslash.chevron.right", name: "Source on GitHub", isOn: false) { NSWorkspace.shared.open(Bench.repository) }
            RailButton(symbol: "slider.horizontal.3", name: "Settings", isOn: place.page == .settings) { place.page = .settings }
        }
        .padding(10)
        .frame(width: 56)
    }
}

private struct RailButton: View {
    let symbol: String, name: String, isOn: Bool
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 15))
                .foregroundStyle(isOn || isHovering ? Bench.text : Bench.muted)
                .frame(width: 36, height: 36)
                .background(isOn || isHovering ? Bench.hover : .clear, in: RoundedRectangle(cornerRadius: 9))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(name)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

private struct StatusLine: View {
    @ObservedObject var model: AppModel
    @ObservedObject var updates: UpdateCheck
    @Environment(\.colorScheme) private var scheme

    private var microphone: (words: String, isOpen: Bool) {
        if model.reconnecting { return ("Microphone reconnecting", false) }
        if model.talking { return ("Listening", true) }
        return (model.hasLive ? "Typing, microphone off" : "Microphone off", false)
    }

    private var route: String {
        let service = model.draft.service
        guard model.draft.isConnected(environment: model.environment) else { return "No model connected" }
        return service.isOnThisMac ? "The model runs on this Mac" : service.isLocal ? "Direct to \(service.place)" : "Direct to \(service.name) with your key"
    }

    var body: some View {
        HStack(spacing: 18) {
            HStack(spacing: 7) {
                Circle().fill(microphone.isOpen ? Bench.good : Bench.muted).frame(width: 7, height: 7)
                Text(microphone.words)
            }
            Text(route)
            Text(model.isRecording ? "Recording on, kept on this Mac" : "Tasks are kept until you quit")
            Spacer()
            if let newer = updates.newer {
                Button { NSWorkspace.shared.open(newer.page) } label: {
                    Label("Version \(newer.version) is out", systemImage: "arrow.down.circle").foregroundStyle(Bench.attention)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens its page on GitHub.")
            }
            Button { model.change { $0.theme = scheme == .dark ? .light : .dark } } label: {
                Label(scheme == .dark ? "Light" : "Dark", systemImage: "circle.lefthalf.filled")
            }
            .buttonStyle(.plain)
            .accessibilityHint("Changes the colors of this window.")
        }
        .font(Bench.small)
        .foregroundStyle(Bench.muted)
        .lineLimit(1)
        .padding(.horizontal, 14)
        .frame(height: 30)
        .overlay(alignment: .top) { Bench.line.frame(height: 1) }
    }
}
