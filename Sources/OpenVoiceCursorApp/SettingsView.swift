import AppKit
import Providers
import OpenVoiceCursorCore
import SwiftUI

enum SettingsPage: String, CaseIterable {
    case general = "General", models = "Models", voice = "Voice"
    case permissions = "Permissions", privacy = "Privacy", advanced = "Advanced"

    var symbol: String {
        switch self {
        case .general: return "slider.horizontal.3"
        case .models: return "cube"
        case .voice: return "mic"
        case .permissions: return "checkmark.shield"
        case .privacy: return "lock"
        case .advanced: return "chevron.left.forwardslash.chevron.right"
        }
    }

    /// What the page shows, from top to bottom. The Models page and the voice model draw themselves; their rows are here for the search.
    var sections: [(name: String?, rows: [Setting])] {
        switch self {
        case .general: return [("How it works for you", [.startIn, .speed, .instructions]), ("Shortcuts", [.switchMode, .pause]), ("Appearance", [.theme])]
        case .models: return [("Models", [.model, .effort, .fast, .providers])]
        case .voice: return [(nil, [.speech, .microphone, .readAloud])]
        case .permissions: return [(nil, [.screen, .accessibility, .microphone])]
        case .privacy: return [(nil, [.destination, .voiceDestination, .record, .recordings])]
        case .advanced: return [(nil, [.file, .reset]), ("Project", [.source, .report])]
        }
    }
}

/// Every row of the settings, so the search finds what the pages show.
enum Setting: CaseIterable, Hashable {
    case startIn, speed, instructions, switchMode, pause, theme
    case model, effort, fast, providers
    case speech, microphone, readAloud
    case screen, accessibility
    case destination, voiceDestination, record, recordings
    case file, reset, source, report

    var title: String {
        switch self {
        case .startIn: return "Start in"
        case .speed: return "Action speed"
        case .instructions: return "Your instructions"
        case .switchMode: return "Start, or switch voice and typing"
        case .pause: return "Pause"
        case .theme: return "Theme"
        case .model: return "Model"
        case .effort: return "Thinking"
        case .fast: return "Fast replies"
        case .providers: return "Providers"
        case .speech: return "Voice model"
        case .microphone: return "Microphone"
        case .readAloud: return "Read answers aloud"
        case .screen: return "Screen Recording"
        case .accessibility: return "Accessibility"
        case .destination: return "Where your screen goes"
        case .voiceDestination: return "Where your voice goes"
        case .record: return "Record sessions"
        case .recordings: return "Recordings"
        case .file: return "Settings file"
        case .reset: return "Reset settings"
        case .source: return "Source code"
        case .report: return "Report a problem"
        }
    }

    var help: String {
        switch self {
        case .startIn: return "What the shortcut opens when no session runs"
        case .speed: return "The pause between two actions"
        case .instructions: return "Sent with every request, such as “Use Safari for links”"
        case .switchMode: return "Works in any app"
        case .pause: return "Press twice to end the task"
        case .theme: return "Colors of this window"
        case .model: return "Sees the screen and decides each action"
        case .effort: return "More is steadier on hard tasks, and slower"
        case .fast: return "OpenAI charges more for them"
        case .providers: return "API keys, local models and your own servers"
        case .speech: return "Turns what you say into words"
        case .microphone: return "Only on while you are in voice"
        case .readAloud: return "Speaks answers while the microphone is on"
        case .screen: return "To see your displays"
        case .accessibility: return "To click and type, and to notice Esc"
        case .destination: return "Only to the provider of the model in use"
        case .voiceDestination: return "Only while you are in voice"
        case .record: return "Keeps screenshots, your words and every command on this Mac"
        case .recordings: return "Never uploaded. Delete a session's folder to forget it."
        case .file: return "Every setting in one text file. Keys are never in it."
        case .reset: return "Puts every setting back to its default. Keys stay."
        case .source: return "MIT License"
        case .report: return "Opens a GitHub issue. Nothing is attached for you."
        }
    }

    static func found(_ words: String) -> [Setting] {
        let words = words.trimmingCharacters(in: .whitespaces)
        return allCases.filter { ($0.title + " " + $0.help).localizedCaseInsensitiveContains(words) }
    }
}

struct SettingsView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var place: BenchPlace
    var showRecordings: () -> Void = {}
    @State var search = ""
    @State var editsFile = false
    /// What is open on the Models page at first.
    var opened: String?
    var choosing = false

    private var isSearching: Bool { !search.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Bench.line.frame(width: 1)
            ScrollViewReader { view in ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    HStack {
                        Text(isSearching ? "Search results" : editsFile ? "config.json" : place.settings.rawValue)
                            .font(.system(size: 22, weight: .semibold)).accessibilityAddTraits(.isHeader)
                        Spacer()
                        if editsFile, !isSearching { Button("Back to Settings") { editsFile = false }.buttonStyle(BenchButton()) }
                    }
                    if let problem = model.preferencesProblem, !editsFile {
                        Label("config.json cannot be read, so changes here are not saved. \(problem)", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(Bench.attention).fixedSize(horizontal: false, vertical: true)
                    }
                    page { part in
                        // Its new size is only known after the next layout.
                        DispatchQueue.main.async { withAnimation(.easeOut(duration: 0.2)) { view.scrollTo(part) } }
                    }
                }
                .padding(.horizontal, 32)
                .padding(.vertical, 32)
                .frame(maxWidth: 724)
                .frame(maxWidth: .infinity)
            } }
        }
        .task { model.board.refresh() }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            SearchField(prompt: "Search settings", text: $search).background(Bench.hover, in: RoundedRectangle(cornerRadius: 8)).padding(.bottom, 10)
            ForEach(SettingsPage.allCases, id: \.self) { page in
                let isOn = place.settings == page && !isSearching && !editsFile
                Button { (place.settings, search, editsFile) = (page, "", false) } label: {
                    HStack(spacing: 10) {
                        Image(systemName: page.symbol).font(.system(size: 13)).foregroundStyle(Bench.muted).frame(width: 18)
                        Text(page.rawValue)
                        Spacer(minLength: 0)
                        if needsAttention(page) { Circle().fill(Bench.attention).frame(width: 7, height: 7).accessibilityLabel("Needs attention") }
                    }
                    .padding(.horizontal, 10).frame(height: 34)
                    .background(isOn ? Bench.hover : .clear, in: RoundedRectangle(cornerRadius: 8))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(width: 216)
    }

    /// Something a session cannot start without.
    private func needsAttention(_ page: SettingsPage) -> Bool {
        switch page {
        case .models: return !model.draft.isConnected(environment: model.environment)
        case .permissions: return !model.permissions.isEmpty && !model.hasRequiredAccess
        default: return false
        }
    }

    @ViewBuilder private func page(reveal: @escaping (String) -> Void) -> some View {
        if isSearching {
            let rows = Setting.found(search)
            if rows.isEmpty { Text("No setting matches your search.").foregroundStyle(Bench.muted) } else { card(nil, rows) }
        } else if editsFile { FileEditor(model: model) } else if place.settings == .models {
            ModelsPage(model: model, board: model.board, open: opened, choosing: choosing, reveal: reveal)
        } else {
            if place.settings == .voice { VoicePage(model: model, voices: model.voices) }
            ForEach(place.settings.sections, id: \.rows) { card($0.name, $0.rows.filter { place.settings != .voice || $0 != .speech }) }
            switch place.settings {
            case .permissions: note("It clicks and types without asking, and can send, delete or buy. **Esc** pauses it.")
            default: EmptyView()
            }
        }
    }

    private func note(_ words: LocalizedStringKey) -> some View {
        Text(words).foregroundStyle(Bench.muted).fixedSize(horizontal: false, vertical: true).padding(.top, -8)
    }

    private func card(_ title: String?, _ rows: [Setting]) -> some View {
        SettingsCard(title: title) {
            ForEach(rows, id: \.self) { row in
                if row != rows.first { SettingsLine() }
                SettingRow(setting: row, model: model, showRecordings: showRecordings, editFile: { (editsFile, search) = (true, "") },
                           show: { (place.settings, search) = ($0, "") })
            }
        }
    }
}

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
        case .theme: choice(binding(\.theme), [(.system, "System"), (.dark, "Dark"), (.light, "Light")])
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

private struct InstructionsEditor: View {
    @ObservedObject var model: AppModel
    let close: () -> Void
    @State private var text = ""

    private var fits: Bool { text.utf8.count <= Preferences.instructionLimit }

    var body: some View {
        VStack(alignment: .trailing, spacing: 8) {
            PlainEditor(text: $text, font: Bench.body).frame(height: 180).onAppear { text = model.preferences.instructions }
            HStack {
                if !fits { Text("Custom instructions can hold at most 32,768 bytes.").foregroundStyle(Bench.bad) }
                Spacer()
                Button("Cancel", action: close).buttonStyle(BenchButton())
                Button("Save") {
                    model.change { $0.instructions = text.trimmingCharacters(in: .whitespacesAndNewlines) }
                    close()
                }
                .buttonStyle(BenchButton()).disabled(!fits)
            }
        }
    }
}

private struct PlainEditor: View {
    @Binding var text: String
    let font: Font

    var body: some View {
        TextEditor(text: $text).font(font).scrollContentBackground(.hidden).padding(8)
            .background(Bench.card, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Bench.line))
    }
}

/// The settings file itself.
private struct FileEditor: View {
    @ObservedObject var model: AppModel
    @State private var text = ""
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("~/.config/open-voice-cursor/config.json").font(Bench.mono).foregroundStyle(Bench.muted).textSelection(.enabled)
            PlainEditor(text: $text, font: Bench.mono).frame(height: 330)
            HStack {
                if let problem { Text(problem).foregroundStyle(Bench.bad).fixedSize(horizontal: false, vertical: true) }
                Spacer()
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([model.preferencesFile()]) }.buttonStyle(BenchButton())
                Button("Save") { problem = model.savePreferences(text) }.buttonStyle(BenchButton())
            }
            Text("Saving applies it, here or in your own editor. Your API key stays in the Keychain and is never written here.").foregroundStyle(Bench.muted)
        }
        .onAppear(perform: read)
        .onChange(of: model.preferences) { read() }
    }

    private func read() {
        // The file as it stands, also when it cannot be read as settings yet.
        text = (try? String(contentsOf: model.preferencesFile(), encoding: .utf8)) ?? model.preferences.text
        problem = model.preferencesProblem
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
