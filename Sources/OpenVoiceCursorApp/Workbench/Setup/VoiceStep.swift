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
