import Providers
import SwiftUI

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
