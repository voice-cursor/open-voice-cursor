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

/// Stands over Home until there is a model to work with and the Mac lets it work. It has no way around it.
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
        .padding(.horizontal, 28)
        .frame(height: 56)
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

struct StepHead: View {
    let title: String, help: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 18, weight: .semibold)).accessibilityAddTraits(.isHeader)
            Text(help).foregroundStyle(Bench.muted).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The head of a page one level in.
struct BackHead: View {
    let title: String, help: String
    let back: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Button(action: back) {
                Image(systemName: "chevron.left").font(.system(size: 12, weight: .semibold)).frame(width: 26, height: 26)
                    .background(Bench.hover, in: Circle()).contentShape(Circle())
            }
            .buttonStyle(.plain).accessibilityLabel("Back to all providers")
            StepHead(title: title, help: help)
        }
    }
}

// MARK: The model

struct ModelStep: View {
    enum Stage: Equatable { case pick, service(String), chosen }

    @ObservedObject var model: AppModel
    @ObservedObject var board: ServiceBoard
    /// Nil until the user goes somewhere: then what is known already decides.
    @Binding var stage: Stage?

    private var shown: Stage { stage ?? (model.draft.service.needsKey && model.draft.isConnected(environment: model.environment) || model.isModelReady ? .chosen : .pick) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                switch shown {
                case .pick: pick
                case .service(ModelsPage.adding):
                    back("Another server", help: "Any server with an OpenAI or Anthropic compatible API")
                    AddServer(board: board) { stage = .service($0) }
                case .service(let id): if let service = board.services.first(where: { $0.id == id }) { details(service) } else { pick }
                case .chosen: chosen
                }
            }
            .padding(.horizontal, 28).padding(.vertical, 22)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onChange(of: board.trying) { old, new in
            // A model that did not pass leaves the user with the others of its service.
            if new != nil { stage = .chosen } else if let old, !model.isModelReady { stage = .service(old.service.id) }
        }
        .onChange(of: model.vision) { if model.vision == .checking { stage = .chosen } }
        .task {
            board.refresh()
            await model.lookForKey()
            // A server that is started shows up by itself.
            while !Task.isCancelled {
                await board.lookForServers()
                try? await Task.sleep(for: .seconds(4))
            }
        }
    }

    // MARK: Which service

    @ViewBuilder private var pick: some View {
        StepHead(title: "Which model should work for you?", help: "It looks at your screen and decides what to click and type.")
        if model.foundKey, !model.draft.isConnected(environment: model.environment) {
            HStack(spacing: 12) {
                Image(systemName: "key").foregroundStyle(Bench.good).frame(width: 28)
                SettingsText(title: "An OpenAI key is in your shell", help: "\(ProviderDraft.environmentName) is checked, then kept in your Keychain.")
                Button("Use This Key") { Task { await model.useFoundKey(); board.refresh() } }.buttonStyle(BenchMainButton())
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(Bench.card, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Bench.line))
        }
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible())], spacing: 10) {
            ForEach(board.others + board.local) { service in ServiceTile(mark: ServiceMark(service: service), name: service.name, note: note(service), isConnected: board.state(service).isConnected) { stage = .service(service.id) } }
        }
        Button { stage = .service(ModelsPage.adding) } label: {
            Label("Another server", systemImage: "plus").foregroundStyle(Bench.muted).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func note(_ service: ModelService) -> String {
        let isConnected = board.state(service).isConnected
        if service.isKnown, !service.needsKey { return isConnected ? "Running on this Mac" : "On this Mac, no key needed" }
        return isConnected ? "Connected" : service == .openAI ? "Recommended" : "With your key"
    }

    // MARK: One service

    private func back(_ title: String, help: String) -> some View { BackHead(title: title, help: help) { stage = .pick } }

    @ViewBuilder private func details(_ service: ModelService) -> some View {
        if board.state(service).isConnected {
            back("Choose a model", help: service.name)
            if let problem = board.problem { ProblemText(words: problem) }
            ModelList(model: model, board: board, only: service) {}
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Bench.line))
            if service.needsKey || !service.isKnown { KeyDetails(service: service, model: model, board: board, offersModel: false) {} } else { ServerDetails(service: service, board: board) }
        } else {
            back("Connect \(service.name)", help: service.needsKey ? "Paste a key. It is checked before it is kept." : "It runs the model on this Mac. Slower than cloud models.")
            if service.isKnown, !service.needsKey { ServerDetails(service: service, board: board) } else { KeyDetails(service: service, model: model, board: board) {} }
        }
    }

    // MARK: The model that was chosen

    @ViewBuilder private var chosen: some View {
        let isChecking = board.trying != nil || model.vision == .checking
        let service = board.trying?.service ?? model.draft.service
        let failure: String? = if case .failed(let words) = model.vision, board.trying == nil { words } else { nil }
        StepHead(title: isChecking ? "Checking the model…" : failure == nil ? "Your model is ready" : "This model does not work yet",
                 help: isChecking ? "It gets a test picture and has to find a target in it." : failure == nil ? "You can change it later in Settings." : "Change the key, or choose another model.")
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                ServiceMark(service: service)
                VStack(alignment: .leading, spacing: 2) {
                    Text(board.trying?.model.name ?? board.name(model.draft)).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                    Text(service.name).foregroundStyle(Bench.muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if isChecking { ProgressView().controlSize(.small).accessibilityLabel("Checking") }
                else if failure == nil { Image(systemName: "checkmark.circle.fill").font(.system(size: 18)).foregroundStyle(Bench.good).accessibilityLabel("Ready") }
            }
            if let failure { ProblemText(words: failure) }
        }
        .padding(16)
        .background(Bench.card, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Bench.line))
        HStack(spacing: 8) {
            if failure != nil { Button("Try Again") { Task { await model.verifyModel() } }.buttonStyle(BenchMainButton()) }
            Button(failure == nil ? "Change Model" : "Change Key or Model") { stage = .service(service.id) }.buttonStyle(BenchButton())
            Button("Other Providers") { stage = .pick }.buttonStyle(BenchButton())
        }
        .disabled(isChecking)
    }
}

struct ServiceTile<Mark: View>: View {
    let mark: Mark
    let name: String, note: String, isConnected: Bool
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                mark
                VStack(alignment: .leading, spacing: 1) {
                    Text(name).font(.system(size: 14)).lineLimit(1)
                    Text(note).font(Bench.small).foregroundStyle(isConnected ? Bench.good : Bench.muted)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .medium)).foregroundStyle(Bench.muted)
            }
            .padding(.horizontal, 12)
            .frame(height: 50)
            .background(isHovering ? Bench.hover : Bench.card, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Bench.line))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
    }
}

// MARK: Permissions

private struct AccessStep: View {
    @ObservedObject var model: AppModel

    private var next: Permission? { Permission.required.first { model.permissions[$0] != true } }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            StepHead(title: next == nil ? "Everything is allowed" : "Let it see and use this Mac",
                     help: next == nil ? "You can take it back at any time in System Settings." : "Each button opens the right place in System Settings and shows what to do there.")
            VStack(alignment: .leading, spacing: 0) {
                // Who only types is not asked for the microphone.
                ForEach(Permission.allCases.filter { $0 != .microphone || model.canSpeak }) { permission in
                    if permission != .screen { SettingsLine() }
                    row(permission)
                }
            }
            .background(Bench.card, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Bench.line))
        }
        .padding(.horizontal, 28).padding(.vertical, 22)
        .task {
            // The window may stand beside System Settings while the user turns a switch there.
            while !Task.isCancelled {
                await model.refreshPermissions()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func row(_ permission: Permission) -> some View {
        HStack(spacing: 14) {
            Image(systemName: permission.symbol).font(.system(size: 15)).frame(width: 32, height: 32)
                .background(Bench.hover, in: RoundedRectangle(cornerRadius: 8)).accessibilityHidden(true)
            SettingsText(title: permission.title, help: permission.purpose)
            if model.permissions[permission] == true {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 18)).foregroundStyle(Bench.good).accessibilityLabel("Allowed")
            } else if permission == .microphone, model.wasRefused(permission) {
                Button("Open System Settings") { model.openSettings(for: permission) }.buttonStyle(BenchButton())
            } else if permission == next {
                Button("Allow") { ask(permission) }.buttonStyle(BenchMainButton())
            } else {
                Button("Allow") { ask(permission) }.buttonStyle(BenchButton())
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
    }

    private func ask(_ permission: Permission) { Task { await model.check(permission, request: true) } }
}
