import Providers
import SwiftUI

// MARK: The model

/// One page: the service, its key and the model. The button of the setup checks them all at once.
struct ModelStep: View {
    /// What the user has chosen on the page so far. Nothing of it holds before it is checked.
    struct Choice {
        /// Nil is the service in use.
        var service: String?
        var key = ""
        /// Nil is the usual one of the service.
        var model: String?

        var hasKey: Bool { !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    @ObservedObject var model: AppModel
    @ObservedObject var board: ServiceBoard
    @Binding var choice: Choice
    /// The same as the button of the setup.
    let goOn: () -> Void
    let useFoundKey: () -> Void

    static func service(_ choice: Choice, _ board: ServiceBoard, _ model: AppModel) -> ModelService? {
        board.services.first { $0.id == choice.service ?? model.draft.service.id }
    }

    /// The model that would be checked. Nil where the user has to pick one from what the service has.
    static func model(_ choice: Choice, _ service: ModelService, _ model: AppModel) -> String? {
        if let chosen = choice.model { return chosen }
        if service == model.draft.service, !model.draft.model.isEmpty { return model.draft.model }
        return service.models.first?.id
    }

    private var shown: ModelService? { Self.service(choice, board, model) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                StepHead(title: "Which model should work for you?", help: "It looks at your screen and decides what to click and type.")
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                    ForEach(board.others + board.local) { service in
                        ServicePick(service: service, isOn: service == shown, isConnected: board.state(service).isConnected) { show(service.id) }
                    }
                }
                if let shown { details(shown) } else { AddServer(board: board) { show($0) } }
                if shown != nil {
                    Button { show(ModelsPage.adding) } label: {
                        Label("Another server", systemImage: "plus").foregroundStyle(Bench.muted).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 28).padding(.vertical, 20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .disabled(board.isChecking)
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

    private func show(_ service: String) { choice = Choice(service: service) }

    @ViewBuilder private func details(_ service: ModelService) -> some View {
        let isConnected = board.state(service).isConnected
        if service.needsKey {
            KeyField(service: service, model: model, board: board, key: $choice.key, submit: goOn, useFoundKey: useFoundKey)
        } else if service.isKnown { ServerDetails(service: service, board: board) }
        if let first = service.models.first {
            HStack(spacing: 12) {
                Text("Model").frame(maxWidth: .infinity, alignment: .leading)
                Picker("Model", selection: Binding(get: { Self.model(choice, service, model) ?? first.id }, set: { choice.model = $0 })) {
                    ForEach(service.models) { Text($0.name).tag($0.id) }
                    // One typed by hand in Settings.
                    if service == model.draft.service, !service.models.contains(where: { $0.id == model.draft.model }) { Text(model.draft.model).tag(model.draft.model) }
                }
                .labelsHidden().fixedSize()
            }
        } else if isConnected {
            ModelList(model: model, board: board, only: service) {}.overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Bench.line))
        }
        if board.isChecking { StatusWord(words: "Checking the key, and that the model can find things on a screen…", color: Bench.attention) }
        else if let problem = board.problem(with: service) { ProblemText(words: problem) }
    }
}

private struct ServicePick: View {
    let service: ModelService
    let isOn: Bool, isConnected: Bool
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                ServiceMark(service: service)
                Text(service.name).lineLimit(1)
                Spacer(minLength: 2)
                if isConnected { Circle().fill(Bench.good).frame(width: 7, height: 7).accessibilityLabel("Connected") }
            }
            .padding(.horizontal, 9)
            .frame(height: 44)
            .background(isHovering ? Bench.hover : Bench.card, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(isOn ? Bench.text : Bench.line, lineWidth: isOn ? 1.5 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// The one place to paste the key of a service, also over a saved one.
struct KeyField: View {
    let service: ModelService
    @ObservedObject var model: AppModel
    @ObservedObject var board: ServiceBoard
    @Binding var key: String
    /// Stands beside the field where the page has no button of its own.
    var button: String?
    let submit: () -> Void
    let useFoundKey: () -> Void

    private var isRefused: Bool { model.isKeyRefused && model.draft.service == service }
    private var hint: String {
        if isRefused || !board.state(service).isConnected { return "Paste your key" }
        return board.isFromEnvironment(service) ? "Key from \(service.keyName ?? "your shell"). Paste another to use that" : "Key saved. Paste another to replace it"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                SecureField("\(service.name) API key", text: $key, prompt: mutedText(hint)).modifier(BenchField())
                    .accessibilityLabel("\(service.name) API key").onSubmit { if hasKey { submit() } }
                if let button { Button(button, action: submit).buttonStyle(BenchMainButton(height: 30)).disabled(!hasKey || board.isChecking) }
            }
            HStack(spacing: 14) {
                if let page = service.keyPage { Link("Get a key ↗", destination: page) }
                Text("Kept in your Keychain, sent only to \(service.isKnown ? service.name : service.place).").foregroundStyle(Bench.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if service == .openAI, model.foundKey, !model.draft.isConnected(environment: model.environment) {
                HStack(spacing: 8) {
                    Text("Found \(ProviderDraft.environmentName) in your shell.")
                    Button("Use This Key", action: useFoundKey).buttonStyle(BenchButton()).disabled(board.isChecking)
                }
            }
        }
    }

    private var hasKey: Bool { !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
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
