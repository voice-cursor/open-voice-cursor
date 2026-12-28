import AppKit
import SwiftUI

/// Quiet grays; color stands only for a state.
enum Bench {
    static let side = color(0xF5F5F5, 0x2A2A2A)
    static let background = color(0xFFFFFF, 0x0F0F0F)
    static let card = color(0xFAFAFA, 0x171717)
    static let field = color(0xFFFFFF, 0x1E1E1E)
    static let text = color(0x0A0A0A, 0xF0F0F0)
    static let muted = color(0x666666, 0xACACAC)
    static let line = color(0xE5E5E5, 0x262626)
    static let hover = color(0xE6E6E6, 0x383838)
    static let primary = color(0x171717, 0xE5E5E5)
    static let onPrimary = color(0xFAFAFA, 0x171717)
    static let good = color(0x147638, 0x86EFAC)
    static let attention = color(0x8A5D00, 0xEAB308)
    static let bad = color(0xC62A2F, 0xE5484D)

    static let small = Font.system(size: 12)
    static let body = Font.system(size: 13)
    static let strong = Font.system(size: 13, weight: .semibold)
    static let mono = Font.system(size: 12, design: .monospaced)

    static let repository = URL(string: "https://github.com/withalignai/open-voice-cursor")!

    private static func color(_ light: UInt32, _ dark: UInt32) -> Color {
        func solid(_ hex: UInt32) -> NSColor {
            NSColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        }
        let (light, dark) = (solid(light), solid(dark))
        return Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light })
    }
}

/// Where the workbench stands.
@MainActor final class BenchPlace: ObservableObject {
    enum Page: Equatable { case home, tasks, task(String), tools, tool(String), settings }
    enum Tab: String, CaseIterable { case commands = "Commands", prompts = "Prompts" }

    @Published var page = Page.home
    @Published var settings = SettingsPage.general
    @Published var tab = Tab.commands
    @Published var draft = ""
    @Published var filter: TaskFilter = .all
    @Published var search = ""
    /// The step of the setup that is open. It stays until the user presses its last button.
    @Published var setup: SetupStep?

    var title: String {
        switch page {
        case .home: return "Home"
        case .tasks, .task: return "Tasks"
        case .tools, .tool: return "Tools"
        case .settings: return "Settings"
        }
    }

    func show(_ page: SettingsPage) { (settings, self.page) = (page, .settings) }
}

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
    private var needed: SetupStep? { place.page == .home && !model.hasLive ? place.setup ?? model.setupNeeded : nil }

    var body: some View {
        bench
            .disabled(needed != nil)
            .accessibilityHidden(needed != nil)
            .overlay { if let needed { SetupView(model: model, place: place, step: needed) } }
            .font(Bench.body)
            .foregroundStyle(Bench.text)
            .ignoresSafeArea()
            .onChange(of: needed, initial: true) { if place.setup != needed { place.setup = needed } }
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
            StatusLine(model: model)
        }
        .background(Bench.side)
    }

    @ViewBuilder private var page: some View {
        switch place.page {
        case .home: HomePage(model: model, place: place, actions: actions)
        case .tasks: TasksPage(history: model.history, place: place)
        case .task(let id): TaskPage(history: model.history, place: place, id: id)
        case .tools: ToolsPage(place: place)
        case .tool(let id): if let tool = Tool.all.first(where: { $0.id == id }) { ToolPage(tool: tool, place: place) }
        case .settings: SettingsView(model: model, place: place, showRecordings: actions.showRecordings)
        }
    }

    private var rail: some View {
        VStack(spacing: 4) {
            RailButton(symbol: "house", name: "Home", isOn: place.page == .home) { place.page = .home }
            RailButton(symbol: "list.bullet", name: "Tasks", isOn: place.title == "Tasks") { place.page = .tasks }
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

// MARK: Home

/// Two ways to start, and nothing else to look at.
struct HomePage: View {
    @ObservedObject var model: AppModel
    @ObservedObject var place: BenchPlace
    let actions: Workbench.Actions

    private var canSend: Bool { !model.opening && !place.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(spacing: 22) {
            VikiCloudView(mood: .resting, size: 76)
            Text("What should I do on this Mac?").font(.system(size: 22, weight: .semibold)).accessibilityAddTraits(.isHeader)
            if model.hasLive { running } else {
                VoiceButton(words: model.opening ? (model.vision == .checking ? "Checking your key…" : "Starting…") : "Tap to start with voice", isOff: !model.canSpeak,
                            action: actions.voice)
                    .disabled(model.opening || !model.canSpeak)
                    .help(model.canSpeak ? "" : AppModel.needsVoice)
                if !model.canSpeak {
                    HStack(spacing: 6) {
                        Text("Set up a voice model to talk.").foregroundStyle(Bench.muted)
                        Button("Set Up Voice") { place.show(.voice) }.buttonStyle(.link)
                    }
                    .padding(.vertical, -10)
                }
                Text("or").font(Bench.small).foregroundStyle(Bench.muted).padding(.vertical, -6)
            }
            request
            if let notice = model.notice { news(notice) }
            hints
        }
        .frame(maxWidth: 600)
        .padding(.horizontal, 32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var request: some View {
        HStack(spacing: 10) {
            TextField("Request", text: $place.draft, prompt: Text("Type your request to start").foregroundStyle(Bench.muted))
                .textFieldStyle(.plain)
                .font(.system(size: 14))
                .onSubmit(send)
            Button(action: send) {
                Image(systemName: "arrow.up").font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(canSend ? Bench.onPrimary : Bench.muted)
                    .frame(width: 28, height: 28)
                    .background(canSend ? Bench.primary : Bench.hover, in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(!canSend)
            .accessibilityLabel("Send")
        }
        .padding(.leading, 18)
        .padding(.trailing, 10)
        .frame(height: 48)
        .background(Bench.field, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Bench.line))
    }

    private func send() { if canSend { actions.send(place.draft) } }

    /// The one row about now, only while a session is open.
    private var running: some View {
        Button(action: actions.resume) {
            HStack(spacing: 10) {
                Circle().fill(model.hud.isActive ? Bench.attention : Bench.good).frame(width: 7, height: 7)
                Text(model.history.tasks.first { $0.state == .working }?.said ?? (model.talking ? "Voice is on" : "Typing is on")).lineLimit(1)
                Spacer()
                Text(model.canStop && model.hud.isActive ? "Working" : "Show Viki").foregroundStyle(Bench.muted)
                Image(systemName: "chevron.right").font(.system(size: 10)).foregroundStyle(Bench.muted)
            }
            .padding(.horizontal, 14)
            .frame(height: 40)
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Bench.line))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Hides this window and goes back to the session.")
    }

    private var hints: some View {
        HStack(spacing: 22) {
            if let shortcut = Shortcut.effective(model.preferences.shortcuts.switchMode) { hint(shortcut.label, model.canSpeak ? "Voice or typing" : "Start typing") }
            hint("Esc", "Pause")
        }
    }

    private func hint(_ key: String, _ words: String) -> some View {
        HStack(spacing: 7) {
            Text(key).font(.system(size: 11)).padding(.horizontal, 6).frame(height: 18)
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Bench.line))
            Text(words).font(Bench.small)
        }
        .foregroundStyle(Bench.muted)
        .fixedSize()
    }

    private func news(_ words: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "info.circle").foregroundStyle(Bench.attention)
            Text(words).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            switch model.missing {
            case .model: Button("Open Settings") { place.show(.models) }.buttonStyle(BenchButton())
            case .voice: Button("Open Settings") { place.show(.voice) }.buttonStyle(BenchButton())
            case .access: Button("Open Settings") { place.show(.permissions) }.buttonStyle(BenchButton())
            case nil: Button("Dismiss", action: model.dismissNotice).buttonStyle(BenchButton())
            }
        }
        .font(Bench.small)
    }
}

private struct VoiceButton: View {
    let words: String
    /// There is nothing to hear the user, so it is gray. While a session opens it only fades.
    var isOff = false
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: isOff ? "mic.slash" : "mic").font(.system(size: 15, weight: .medium)).foregroundStyle(isOff ? Bench.muted : Bench.primary)
                    .frame(width: 32, height: 32).background(isOff ? Bench.background : Bench.onPrimary, in: Circle())
                Text(words).font(.system(size: 15, weight: .semibold)).foregroundStyle(isOff ? Bench.muted : Bench.onPrimary)
            }
            .padding(.leading, 8)
            .padding(.trailing, 22)
            .frame(height: 48)
            .background(isOff ? Bench.hover : Bench.primary, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .opacity(isOff ? 1 : !isEnabled ? 0.6 : isHovering ? 0.9 : 1)
        .onHover { isHovering = $0 }
    }
}

struct BenchButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration) }

    private struct Face: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var isEnabled
        @State private var isHovering = false

        var body: some View {
            configuration.label
                .font(Bench.body)
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(Bench.text)
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(isEnabled && (isHovering || configuration.isPressed) ? Bench.hover : .clear, in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Bench.line))
                .contentShape(Rectangle())
                .opacity(isEnabled ? 1 : 0.5)
                .onHover { isHovering = $0 }
        }
    }
}

/// A choice in a row of a few.
struct BenchPill: View {
    let words: String, isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(words)
                .foregroundStyle(isOn ? Bench.onPrimary : Bench.text)
                .padding(.horizontal, 11)
                .frame(height: 26)
                .background(isOn ? Bench.primary : .clear, in: Capsule())
                .overlay(Capsule().strokeBorder(Bench.line))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

struct SearchField: View {
    let prompt: String
    @Binding var text: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(Bench.small).foregroundStyle(Bench.muted)
            TextField(prompt, text: $text, prompt: Text(prompt).foregroundStyle(Bench.muted)).textFieldStyle(.plain)
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
    }
}
