import AppKit
import Providers
import SwiftUI

struct SettingRow: View {
    let setting: Setting
    @ObservedObject var model: AppModel
    var showRecordings: () -> Void = {}
    var editFile: () -> Void = {}
    var show: (SettingsPage) -> Void = { _ in }
    @State private var isOpen = false
    @State private var asksReset = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 16) {
                SettingsText(title: setting.title, help: help)
                control
            }
            if setting == .instructions, isOpen { InstructionsEditor(model: model) { isOpen = false } }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    private var help: String {
        if setting == .switchMode, let chosen = Shortcut(model.preferences.shortcuts.switchMode), chosen.isTakenBySystem {
            return Shortcut.effective(chosen.text) == chosen ? "\(chosen.label) belongs to macOS. Choose another one."
                : "\(chosen.label) belongs to macOS on this Mac, so another one is used."
        }
        if setting == .readAloud { return "Speaks answers while the microphone is on, with \(model.voices.chosen == .openAI ? "OpenAI’s voice" : "this Mac’s voice")" }
        if setting == .startIn, !model.canSpeak { return "Typing, until a voice model is set up" }
        if setting == .agentReminders, !model.preferences.codingAgents { return "Turn on Coding Agents in Tools first" }
        return setting.help
    }

    private func binding<Value>(_ path: WritableKeyPath<Preferences, Value>) -> Binding<Value> {
        Binding(get: { model.preferences[keyPath: path] }, set: { value in model.change { $0[keyPath: path] = value } })
    }

    private func choice<Value: Hashable>(_ selection: Binding<Value>, _ options: [(Value, String)]) -> some View {
        BenchSegments(title: setting.title, selection: selection, options: options)
    }

    @ViewBuilder private var control: some View {
        switch setting {
        case .speed: choice(binding(\.actionSpeed), [(.fast, "Fast"), (.normal, "Normal"), (.slow, "Slow")])
        case .startIn: choice(binding(\.startIn), [(.last, "Last used"), (.voice, "Voice"), (.typing, "Typing")]).disabled(!model.canSpeak).opacity(model.canSpeak ? 1 : 0.5)
        case .readAloud: Toggle(setting.title, isOn: binding(\.readAloud)).labelsHidden().toggleStyle(.switch)
        case .agentReminders:
            choice(binding(\.agentReminders), [(.all, "All"), (.sent, "From here"), (.off, "Off")])
                .disabled(!model.preferences.codingAgents).opacity(model.preferences.codingAgents ? 1 : 0.5)
        case .theme: choice(binding(\.theme), [(.system, "System"), (.dark, "Dark"), (.light, "Light")])
        case .updates:
            UpdateStatus(updates: model.updates)
            Toggle(setting.title, isOn: binding(\.checkForUpdates)).labelsHidden().toggleStyle(.switch)
        case .switchMode: ShortcutField(text: binding(\.shortcuts.switchMode))
        case .pause: Text("Esc").foregroundStyle(Bench.muted)
        case .instructions:
            if !isOpen {
                Text(model.preferences.instructions.isEmpty ? "Not set" : "Set").foregroundStyle(Bench.muted)
                Button("Edit") { isOpen = true }.buttonStyle(BenchButton())
            }
        case .model:
            Text(model.board.name(model.draft)).foregroundStyle(Bench.muted).lineLimit(1)
            Button("Open") { show(.models) }.buttonStyle(BenchButton())
        case .providers: Button("Open") { show(.models) }.buttonStyle(BenchButton())
        case .effort:
            let all = model.draft.efforts, usual = all.count > 4 ? all.filter { [.automatic, .low, .medium, .high].contains($0) } : all
            BenchSegments(title: setting.title, selection: $model.draft.effort, options: usual.map { ($0, Self.name($0)) },
                          more: all.filter { !usual.contains($0) }.map { ($0, Self.name($0)) })
                .disabled(!model.canChangeEffort || model.board.trying != nil)
        case .fast: Toggle(setting.title, isOn: binding(\.fast)).labelsHidden().toggleStyle(.switch)
        case .speech:
            Text(model.canSpeak ? model.voices.chosen?.name ?? "" : "Not set up").foregroundStyle(Bench.muted)
            Button("Open") { show(.voice) }.buttonStyle(BenchButton())
        case .screen: permission(.screen)
        case .accessibility: permission(.accessibility)
        case .microphone: permission(.microphone)
        case .destination:
            let service = model.draft.service
            Text(!model.draft.isConnected(environment: model.environment) ? "No model connected" : service.isOnThisMac ? "Stays on this Mac" : service.isLocal ? service.place : service.name).foregroundStyle(Bench.muted)
        case .voiceDestination:
            Text(!model.canSpeak ? "Voice is off" : model.voices.chosen == .mac ? "Stays on this Mac" : model.voices.chosen?.name ?? "").foregroundStyle(Bench.muted)
        case .record:
            Toggle(setting.title, isOn: Binding(get: { model.isRecording }, set: { if $0 != model.isRecording { model.toggleRecording() } }))
                .labelsHidden().toggleStyle(.switch)
        case .recordings: Button("Show in Finder", action: showRecordings).buttonStyle(BenchButton())
        case .file:
            Button("Edit as JSON", action: editFile).buttonStyle(BenchButton())
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([model.preferencesFile()]) }.buttonStyle(BenchButton())
        case .reset:
            Button("Reset") { asksReset = true }.buttonStyle(BenchButton())
                .confirmationDialog("Put every setting back to its default?", isPresented: $asksReset) {
                    Button("Reset Settings", role: .destructive) { model.resetPreferences() }
                } message: { Text("Your instructions and the servers you added are removed too. Keys stay in the Keychain.") }
        case .source: Button("Open GitHub") { NSWorkspace.shared.open(Bench.repository) }.buttonStyle(BenchButton())
        case .report:
            Button("New Issue") { NSWorkspace.shared.open(Bench.repository.appendingPathComponent("issues/new")) }.buttonStyle(BenchButton())
        }
    }

    // MARK: Parts

    private static func name(_ effort: ReasoningEffort) -> String { effort == .xhigh ? "Extra high" : effort.rawValue.capitalized }

    @ViewBuilder private func permission(_ permission: Permission) -> some View {
        if model.permissions[permission] == true {
            Text("Allowed").foregroundStyle(Bench.good)
        } else if permission == .microphone, model.wasRefused(permission) {
            // macOS asks only once; from then on the answer is given in System Settings. The others are always given there.
            Text("Not allowed").foregroundStyle(Bench.muted)
            Button("Open System Settings") { model.openSettings(for: permission) }.buttonStyle(BenchButton())
        } else {
            Button("Allow") { Task { await model.check(permission, request: true) } }.buttonStyle(BenchButton())
        }
    }
}

/// The installed version, and what is known about a newer one.
private struct UpdateStatus: View {
    @ObservedObject var updates: UpdateCheck

    private var words: String {
        if let newer = updates.newer { return "\(newer.version) is out, you have \(updates.installed)" }
        switch updates.state {
        case .unknown: return "Version \(updates.installed)"
        case .checking: return "Checking…"
        case .current: return "\(updates.installed) is the newest"
        case .failed: return "GitHub could not be reached"
        }
    }

    var body: some View {
        Text(verbatim: words).foregroundStyle(updates.newer == nil ? Bench.muted : Bench.attention).fixedSize()
        if let newer = updates.newer {
            Button("Get It") { NSWorkspace.shared.open(newer.page) }.buttonStyle(BenchButton())
        } else {
            Button("Check Now") { Task { await updates.look() } }.buttonStyle(BenchButton()).disabled(updates.state == .checking)
        }
    }
}

/// Shows the shortcut, and takes the next keys pressed as the new one.
private struct ShortcutField: View {
    @Binding var text: String
    @State private var monitor: Any?
    @State private var problem = ""

    var body: some View {
        if !problem.isEmpty { Text(problem).font(Bench.small).foregroundStyle(Bench.attention) }
        Text(monitor != nil ? "Press the keys…" : Shortcut.effective(text)?.label ?? "Off").foregroundStyle(Bench.muted)
        if monitor == nil, !text.isEmpty { Button("Turn Off") { text = "" }.buttonStyle(BenchButton()) }
        Button(monitor == nil ? "Change" : "Cancel") { monitor == nil ? listen() : end() }.buttonStyle(BenchButton())
            .onDisappear(perform: end)
    }

    private func listen() {
        problem = ""
        ShortcutKeeper.letGo(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 { end() } else if let shortcut = Shortcut(event: event), !shortcut.isTakenBySystem {
                text = shortcut.text
                end()
            } else { problem = "Use ⌃, ⌥ or ⌘ with a key macOS does not use." }
            return nil
        }
    }

    private func end() {
        guard let monitor else { return }
        NSEvent.removeMonitor(monitor)
        (self.monitor, problem) = (nil, "")
        ShortcutKeeper.letGo(false)
    }
}
