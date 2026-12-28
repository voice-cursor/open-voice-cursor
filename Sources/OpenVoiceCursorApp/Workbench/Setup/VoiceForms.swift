import Providers
import SwiftUI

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
