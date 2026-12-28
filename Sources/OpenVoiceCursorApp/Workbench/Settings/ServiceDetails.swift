import AppKit
import Providers
import SwiftUI

// MARK: Details of a service

struct KeyDetails: View {
    let service: ModelService
    @ObservedObject var model: AppModel
    @ObservedObject var board: ServiceBoard
    /// Off where the models stand right beside it.
    var offersModel = true
    let choose: () -> Void
    @State private var key = ""
    @State private var isReplacing = false

    private var state: ServiceBoard.State { board.state(service) }
    private var isInUse: Bool { model.draft.service == service }

    var body: some View {
        if state.isConnected, !isReplacing {
            Text(summary).foregroundStyle(Bench.muted)
            HStack(spacing: 8) {
                if !isInUse, offersModel {
                    if let first = service.models.first {
                        Button("Use \(first.name)") { Task { await board.use(.init(service: service, model: .init(id: first.id, name: first.name))) } }
                            .buttonStyle(BenchMainButton()).disabled(board.trying != nil)
                    } else { Button("Choose a Model", action: choose).buttonStyle(BenchMainButton()) }
                }
                if service.needsKey { Button("Replace Key") { isReplacing = true }.buttonStyle(BenchButton()) }
                if !board.isFromEnvironment(service) {
                    Button(service.isKnown ? "Disconnect" : "Remove") { board.disconnect(service) }.buttonStyle(BenchButton())
                }
            }
            .task { await board.list(service) }
        } else {
            if service == .openAI, model.foundKey {
                HStack(spacing: 8) {
                    Text("Found \(ProviderDraft.environmentName) in your shell.").fixedSize(horizontal: false, vertical: true)
                    Button("Use This Key") {
                        Task {
                            await model.useFoundKey()
                            board.refresh()
                        }
                    }
                    .buttonStyle(BenchButton()).disabled(model.vision == .checking)
                }
            }
            HStack(spacing: 8) {
                SecureField("\(service.name) API key", text: $key, prompt: mutedText("Paste your key")).modifier(BenchField()).accessibilityLabel("\(service.name) API key").onSubmit(connect)
                Button(state.isBusy ? "Checking…" : "Connect", action: connect).buttonStyle(BenchMainButton())
                    .disabled(state.isBusy || key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if isReplacing { Button("Cancel") { (isReplacing, key) = (false, "") }.buttonStyle(BenchButton()) }
            }
            HStack(spacing: 14) {
                if let page = service.keyPage { Link("Get a key ↗", destination: page) }
                Text("Kept in your Keychain, sent only to \(service.isKnown ? service.name : service.place).").foregroundStyle(Bench.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        if let problem = state.problem { ProblemText(words: problem) }
    }

    private var summary: String {
        let models = state.models.map { $0.isEmpty ? "It does not list its models" : $0.count == 1 ? "1 model" : "\($0.count) models" }
        let key = !service.needsKey ? "No key" : board.isFromEnvironment(service) ? "Key from \(service.keyName ?? "your shell")" : "Key saved in your Keychain"
        return [service.isKnown ? nil : service.place, models, key].compactMap { $0 }.joined(separator: " · ")
    }

    private func connect() {
        Task {
            await board.connect(service, key: key)
            if board.state(service).problem == nil { (isReplacing, key) = (false, "") }
        }
    }
}

struct ServerDetails: View {
    let service: ModelService
    @ObservedObject var board: ServiceBoard
    @State private var isMoving = false
    @State private var address = ""
    @State private var problem: String?

    private var app: URL? {
        let ids = service.id == ModelService.ollama.id ? ["com.electron.ollama"] : ["ai.elementlabs.lmstudio"]
        return ids.lazy.compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }.first
    }
    private var download: URL { URL(string: service.id == ModelService.ollama.id ? "https://ollama.com/download" : "https://lmstudio.ai/download")! }

    var body: some View {
        let state = board.state(service)
        Text(words(state)).foregroundStyle(Bench.muted).fixedSize(horizontal: false, vertical: true)
        HStack(spacing: 8) {
            if !state.isConnected {
                if let app { Button("Open \(service.name)") { NSWorkspace.shared.open(app) }.buttonStyle(BenchMainButton()) }
                else { Button("Get \(service.name) ↗") { NSWorkspace.shared.open(download) }.buttonStyle(BenchMainButton()) }
            }
            if !isMoving { Button("Change Address") { (isMoving, address) = (true, service.baseURL.absoluteString) }.buttonStyle(BenchButton()) }
        }
        if isMoving {
            HStack(spacing: 8) {
                TextField("Address", text: $address, prompt: mutedText("Empty for the usual one")).modifier(BenchField())
                    .accessibilityLabel("Address of \(service.name)").onSubmit(move)
                Button("Save", action: move).buttonStyle(BenchButton())
                Button("Cancel") { (isMoving, problem) = (false, nil) }.buttonStyle(BenchButton())
            }
        }
        if let problem { ProblemText(words: problem) }
    }

    private func words(_ state: ServiceBoard.State) -> String {
        guard let models = state.models else {
            return "Start its server and it shows up here by itself. Looking at \(service.place)."
        }
        let count = models.isEmpty ? "no model that can see pictures" : models.count == 1 ? "1 model that can see pictures" : "\(models.count) models that can see pictures"
        // Its usual room is too small for a screen, and nothing in its API can change that.
        let room = service.id == ModelService.ollama.id ? " Give it a context of at least 16,384 tokens in its settings." : ""
        return "Found at \(service.place), with \(count). No key needed.\(room)"
    }

    private func move() {
        problem = board.move(service, to: address)
        if problem == nil { isMoving = false }
    }
}

struct AddServer: View {
    @ObservedObject var board: ServiceBoard
    let added: (String) -> Void
    @State private var address = ""
    @State private var key = ""
    @State private var name = ""
    @State private var wire: ModelProtocol?
    @State private var showsAdvanced = false

    var body: some View {
        field("Address") { TextField("Address", text: $address, prompt: mutedText("https://example.com/v1")).modifier(BenchField()).onSubmit(add) }
        field("API key, if it needs one") { SecureField("API key", text: $key, prompt: mutedText("Kept in your Keychain")).modifier(BenchField()).onSubmit(add) }
        Button { showsAdvanced.toggle() } label: {
            Label("Advanced", systemImage: showsAdvanced ? "chevron.down" : "chevron.right").foregroundStyle(Bench.muted).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        if showsAdvanced {
            field("Name") { TextField("Name", text: $name, prompt: mutedText("Its address")).modifier(BenchField()) }
            field("Protocol") {
                BenchSegments(title: "Protocol", selection: $wire, options: [(nil, "Automatic"), (.chat, "Chat Completions"), (.responses, "Responses"), (.messages, "Messages")])
            }
        }
        if let problem = board.findProblem { ProblemText(words: problem) }
        Button(board.isFinding ? "Finding out how to talk to it…" : "Connect", action: add).buttonStyle(BenchMainButton())
            .disabled(board.isFinding || address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    private func field(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).foregroundStyle(Bench.muted)
            content()
        }
    }

    private func add() {
        Task { if let id = await board.add(address: address, name: name, key: key, wire: wire) { added(id) } }
    }
}
