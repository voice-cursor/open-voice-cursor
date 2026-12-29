import Providers
import SwiftUI

/// What a session cannot start without, in the order it is asked for.
enum SetupStep: Int, CaseIterable, Identifiable {
    case model = 1, voice, access

    var id: Int { rawValue }
    var title: String {
        switch self {
        case .model: return "Connect a model"
        case .voice: return "Set up voice"
        case .access: return "Allow Mac access"
        }
    }
}

/// Stands over Home until there is a model to work with and the Mac lets it work. The user can close it, but nothing
/// starts before it is done.
struct SetupView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var place: BenchPlace
    let step: SetupStep
    @State var stage: ModelStep.Stage?
    @State var voiceStage: VoiceStep.Stage?
    /// The language chosen for macOS, before it is taken.
    @State private var language: String?

    private var voices: VoiceBoard { model.voices }
    /// Also when the user has chosen only to type.
    private var hasVoice: Bool { model.preferences.voice != nil && voices.trying == nil }
    private var isSkipping: Bool { step == .voice && VoiceStep.shown(voiceStage, model) == .skipped }
    private var hasModel: Bool { model.isModelReady && model.vision != .checking && model.board.trying == nil }

    var body: some View {
        ZStack {
            Bench.background.opacity(0.7)
            VStack(spacing: 0) {
                steps
                SettingsLine()
                Group {
                    switch step {
                    case .model: ModelStep(model: model, board: model.board, stage: $stage)
                    case .voice: VoiceStep(model: model, voices: model.voices, stage: $voiceStage, language: $language)
                    case .access: AccessStep(model: model)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                SettingsLine()
                footer
            }
            .frame(width: 580, height: 520)
            .background(Bench.background, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Bench.line))
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .shadow(color: .black.opacity(0.22), radius: 30, y: 12)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Set up Open Voice Cursor")
        .accessibilityAddTraits(.isModal)
    }

    // MARK: Where the user is

    private func isDone(_ step: SetupStep) -> Bool {
        switch step {
        case .model: return hasModel
        case .voice: return hasVoice
        case .access: return model.hasRequiredAccess
        }
    }

    /// A later step opens once those before it are done.
    private func isOpen(_ step: SetupStep) -> Bool { SetupStep.allCases.filter { $0.rawValue < step.rawValue }.allSatisfy(isDone) }

    private var steps: some View {
        HStack(spacing: 12) {
            ForEach(SetupStep.allCases) { entry in
                if entry != .model { Bench.line.frame(height: 1) }
                Button { place.setup = entry } label: {
                    HStack(spacing: 8) {
                        Group {
                            if isDone(entry) { Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)) } else { Text("\(entry.rawValue)").font(.system(size: 12, weight: .semibold)) }
                        }
                        .foregroundStyle(isDone(entry) || entry == step ? Bench.onPrimary : Bench.muted)
                        .frame(width: 22, height: 22)
                        .background(isDone(entry) ? Bench.good : entry == step ? Bench.primary : Bench.hover, in: Circle())
                        Text(entry.title).font(entry == step ? Bench.strong : Bench.body)
                            .foregroundStyle(entry == step ? Bench.text : Bench.muted).fixedSize()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!isOpen(entry))
                .accessibilityLabel("Step \(entry.rawValue), \(entry.title)\(isDone(entry) ? ", done" : "")")
                .accessibilityAddTraits(entry == step ? .isSelected : [])
            }
        }
        .padding(.leading, 28)
        .padding(.trailing, 60)
        .frame(height: 56)
        .overlay(alignment: .trailing) {
            Button { place.isSetupClosed = true } label: {
                Image(systemName: "xmark").font(.system(size: 12, weight: .semibold)).foregroundStyle(Bench.muted)
                    .frame(width: 28, height: 28).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .help("Close")
            .accessibilityLabel("Close")
            .padding(.trailing, 16)
        }
    }

    // MARK: On to the next

    /// The next step that is still to do. Nil when this is the last.
    private var next: SetupStep? { SetupStep.allCases.first { $0.rawValue > step.rawValue && !isDone($0) } }

    private var footer: some View {
        HStack(spacing: 14) {
            if let before = SetupStep(rawValue: step.rawValue - 1) { Button("Back") { place.setup = before }.buttonStyle(BenchButton()) }
            Text(note).font(Bench.small).foregroundStyle(Bench.muted).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if step == .voice, !hasVoice, !isSkipping {
                Button("Skip") { voiceStage = .skipped }.buttonStyle(BenchButton()).disabled(voices.trying != nil)
            }
            Button(next == nil && (isDone(step) || isSkipping) || step == .access ? "Get Started" : "Continue") { Task { await goOn() } }
                .buttonStyle(BenchMainButton(height: 34))
                .disabled(isSkipping ? voices.trying != nil : !isDone(step) || !isOpen(step))
        }
        .padding(.horizontal, 28)
        .frame(height: 66)
    }

    private func goOn() async {
        if isSkipping {
            if voices.macHears { guard await voices.useMac(language ?? voices.language) else { return } } else { voices.turnOff() }
            voiceStage = nil
        }
        place.setup = next
    }

    private var note: LocalizedStringKey {
        switch step {
        case .model: return destination
        case .access: return "It clicks and types without asking, and can send, delete or buy. **Esc** pauses it."
        case .voice:
            if isSkipping { return voices.macHears ? "Your voice stays on this Mac." : "You can set up voice later." }
            guard let service = voices.chosen, model.canSpeak else { return hasVoice ? "You can set up voice later." : "The microphone is only on while you are in voice." }
            return service == .mac ? "Your voice stays on this Mac." : "What you say goes to \(service.place), billed to your key."
        }
    }

    private var destination: LocalizedStringKey {
        let service = model.draft.service
        guard hasModel else { return "Your screen and words go only to the model you connect." }
        if service.isOnThisMac { return "Your screen stays on this Mac." }
        return "Your screen and words go to \(service.place)\(service.isLocal ? "." : ", billed to your key.")"
    }
}
