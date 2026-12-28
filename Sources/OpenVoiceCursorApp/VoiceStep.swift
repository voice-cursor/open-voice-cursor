import Providers
import SwiftUI

/// The step of the setup that gives the app its ears. It can be skipped: then macOS listens, or the user types.
struct VoiceStep: View {
    enum Stage: Equatable { case pick, service(String), skipped, chosen }

    @ObservedObject var model: AppModel
    @ObservedObject var voices: VoiceBoard
    /// Nil until the user goes somewhere: then what is known already decides.
    @Binding var stage: Stage?
    /// What macOS will listen for. Nil until the user picks another than the likely one.
    @Binding var language: String?

    static func shown(_ stage: Stage?, _ model: AppModel) -> Stage {
        stage ?? (model.canSpeak || model.preferences.voice?.provider == VoiceSettings.off ? .chosen : .pick)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                switch Self.shown(stage, model) {
                case .pick: pick
                case .service(let id): if let service = VoiceService.find(id) { details(service) } else { pick }
                case .skipped: skipped
                case .chosen: chosen
                }
            }
            .padding(.horizontal, 28).padding(.vertical, 22)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onChange(of: voices.trying) { old, new in
            // Fetching a language shows its progress where the user chose it.
            if let new, new != VoiceService.mac.id { stage = .chosen } else if new == nil, let old, old != VoiceService.mac.id {
                stage = voices.problem == nil ? .chosen : .service(old)
            }
        }
        .task { await voices.look() }
    }

    // MARK: Which service

    @ViewBuilder private var pick: some View {
        let same = voices.sameAsModel, main = model.draft.service
        StepHead(title: "How should it hear you?",
                 help: same == nil ? "A voice model turns what you say into words. \(main.name) has none, so choose one for voice." : "A voice model turns what you say into words.")
        if let same {
            HStack(spacing: 12) {
                VoiceMark(service: same)
                SettingsText(title: "Use \(same.name) for voice too", help: "Same key as your model · \(same.model)")
                Button("Use \(same.name)") { choose(same) }.buttonStyle(BenchMainButton())
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            .background(Bench.card, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Bench.line))
            Text("Or use another service").foregroundStyle(Bench.muted)
        }
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible())], spacing: 10) {
            ForEach(VoiceService.vendors.filter { $0 != same }) { service in
                let hasKey = model.hasVoiceKey(service)
                ServiceTile(mark: VoiceMark(service: service), name: service.name, note: hasKey ? "Key saved" : service == .openAI ? "Recommended" : "With your key",
                            isConnected: hasKey) { if hasKey { choose(service) } else { stage = .service(service.id) } }
            }
        }
    }

    private func choose(_ service: VoiceService) { Task { await voices.use(service) } }

    // MARK: One service

    @ViewBuilder private func details(_ service: VoiceService) -> some View {
        BackHead(title: "Connect \(service.name)", help: "It is checked with \(service.model) before it is kept. No sound is sent for that.") { stage = .pick }
        VoiceKeyForm(service: service, model: model, voices: voices)
    }

    // MARK: Skipped

    @ViewBuilder private var skipped: some View {
        if voices.macHears {
            BackHead(title: "macOS will listen instead", help: "Its own speech recognition is free, and your voice stays on this Mac. It hears one language at a time and is less accurate than a voice model.") { stage = .pick }
            MacLanguageRow(voices: voices, language: Binding(get: { language ?? voices.language }, set: { language = $0 }))
                .padding(.horizontal, 14).padding(.vertical, 12)
                .background(Bench.card, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Bench.line))
        } else {
            BackHead(title: "You will only be able to type", help: "This Mac has no speech recognition of its own, so voice stays off. You can set up a voice model later in Settings → Voice.") { stage = .pick }
        }
    }

    // MARK: The choice

    @ViewBuilder private var chosen: some View {
        let isChecking = voices.trying != nil
        if let service = voices.trying.flatMap(VoiceService.find) ?? voices.chosen {
            StepHead(title: isChecking ? "Checking the voice model…" : "Voice is ready", help: isChecking ? "It has to take your key and the model. No sound is sent." : "You can change it later in Settings.")
            HStack(spacing: 12) {
                VoiceMark(service: service)
                VStack(alignment: .leading, spacing: 2) {
                    Text(service.name).font(.system(size: 15, weight: .semibold))
                    Text(service == .mac ? VoiceBoard.name(of: voices.language) : model.preferences.voice?.model ?? service.model).foregroundStyle(Bench.muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if isChecking { ProgressView().controlSize(.small).accessibilityLabel("Checking") }
                else { Image(systemName: "checkmark.circle.fill").font(.system(size: 18)).foregroundStyle(Bench.good).accessibilityLabel("Ready") }
            }
            .padding(16)
            .background(Bench.card, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Bench.line))
        } else {
            StepHead(title: "You type your requests", help: "Voice is off. You can set up a voice model now, or later in Settings.")
        }
        Button(isChecking || voices.chosen != nil ? "Choose Another" : "Set Up Voice") { stage = .pick }.buttonStyle(BenchButton()).disabled(isChecking)
    }
}

// MARK: Parts

struct VoiceMark: View {
    let service: VoiceService

    var body: some View {
        if let account = service.account { ServiceMark(service: account) } else {
            Image(systemName: "laptopcomputer").font(.system(size: 14)).frame(width: 28, height: 28)
                .background(Bench.hover, in: RoundedRectangle(cornerRadius: 7)).accessibilityHidden(true)
        }
    }
}

struct VoiceKeyForm: View {
    let service: VoiceService
    @ObservedObject var model: AppModel
    @ObservedObject var voices: VoiceBoard
    @State private var key = ""

    private var isBusy: Bool { voices.trying == service.id }

    var body: some View {
        HStack(spacing: 8) {
            SecureField("\(service.name) API key", text: $key, prompt: Text("Paste your key").foregroundStyle(Bench.muted)).modifier(BenchField())
                .accessibilityLabel("\(service.name) API key").onSubmit(connect)
            Button(isBusy ? "Checking…" : "Connect", action: connect).buttonStyle(BenchMainButton())
                .disabled(isBusy || key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            if model.hasVoiceKey(service) {
                Button("Use Saved Key") { Task { await voices.use(service) } }.buttonStyle(BenchButton()).disabled(isBusy)
            }
        }
        HStack(spacing: 14) {
            if let page = service.keyPage { Link("Get a key ↗", destination: page) }
            Text("Kept in your Keychain, sent only to \(service.name).").foregroundStyle(Bench.muted).fixedSize(horizontal: false, vertical: true)
        }
        if let problem = voices.problem, problem.service == service.id { ProblemText(words: problem.words) }
    }

    private func connect() {
        guard !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        Task { if await voices.use(service, key: key) { key = "" } }
    }
}

/// The one language macOS listens for.
struct MacLanguageRow: View {
    @ObservedObject var voices: VoiceBoard
    @Binding var language: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                SettingsText(title: "Language", help: "macOS gets it from Apple if it is not there yet.")
                Picker("Language", selection: $language) {
                    ForEach(voices.languages.sorted { VoiceBoard.name(of: $0) < VoiceBoard.name(of: $1) }, id: \.self) { Text(VoiceBoard.name(of: $0)).tag($0) }
                }
                .labelsHidden().fixedSize().disabled(voices.trying != nil)
            }
            if voices.trying == VoiceService.mac.id {
                ProgressView(value: voices.fetched ?? 0) { Text("Getting the language…").font(Bench.small).foregroundStyle(Bench.muted) }
            }
            if let problem = voices.problem, problem.service == VoiceService.mac.id { ProblemText(words: problem.words) }
        }
    }
}

// MARK: Settings

/// The voice model in Settings.
struct VoicePage: View {
    @ObservedObject var model: AppModel
    @ObservedObject var voices: VoiceBoard
    @State var open: String?

    private var isOff: Bool { model.preferences.voice?.service == nil }

    var body: some View {
        SettingsCard(title: "Voice model", note: "Turns what you say into words.") {
            ForEach(VoiceService.vendors) { service in
                if service != VoiceService.vendors.first { SettingsLine() }
                vendor(service)
            }
            SettingsLine()
            mac
            if !isOff {
                SettingsLine()
                HStack(spacing: 16) {
                    SettingsText(title: "Only type", help: "Turns every way into voice off")
                    Button("Turn Off Voice") { voices.turnOff() }.buttonStyle(BenchButton())
                }
                .padding(.horizontal, 14).padding(.vertical, 12)
            }
        }
        .task { await voices.look() }
    }

    private func toggle(_ id: String) { open = open == id ? nil : id }

    private func isInUse(_ service: VoiceService) -> Bool { voices.chosen == service && model.canSpeak }

    private func vendor(_ service: VoiceService) -> some View {
        let hasKey = model.hasVoiceKey(service)
        return Disclosure(isOpen: open == service.id, showsArrow: hasKey || open == service.id, toggle: { toggle(service.id) }) {
            VoiceMark(service: service)
            SettingsText(title: service.name, help: voices.chosen == service ? model.preferences.voice?.model ?? service.model : service.model)
            if voices.trying == service.id { StatusWord(words: "Checking…", color: Bench.attention) }
            else if isInUse(service) { StatusWord(words: "In use") }
            else if hasKey { Button("Use") { Task { if await !voices.use(service) { open = service.id } } }.buttonStyle(BenchButton()).disabled(voices.trying != nil) }
            else if open != service.id { Button("Connect") { open = service.id }.buttonStyle(BenchButton()) }
        } details: {
            VoiceKeyForm(service: service, model: model, voices: voices)
            if voices.canForget(service) { Button("Remove Key") { voices.forget(service) }.buttonStyle(BenchButton()) }
            else if hasKey, service.account?.isKnown == true { Text("Its key is the one on the Models page.").foregroundStyle(Bench.muted) }
        }
    }

    private var mac: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                VoiceMark(service: .mac)
                SettingsText(title: "This Mac", help: voices.macHears ? "Free, and your voice stays here. One language at a time, and less accurate." : "Needs macOS 26 or later on a Mac with speech recognition")
                if isInUse(.mac) { StatusWord(words: "In use") } else {
                    Button("Use") { Task { await voices.useMac(voices.language) } }.buttonStyle(BenchButton()).disabled(!voices.macHears || voices.trying != nil)
                }
            }
            if voices.macHears, isInUse(.mac) || voices.trying == VoiceService.mac.id || voices.problem?.service == VoiceService.mac.id {
                MacLanguageRow(voices: voices, language: Binding(get: { voices.language }, set: { next in Task { await voices.useMac(next) } })).padding(.leading, 40)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
    }
}
