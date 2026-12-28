import AppKit
import Providers
import SwiftUI

/// Which model works, and the services it can come from.
struct ModelsPage: View {
    @ObservedObject var model: AppModel
    @ObservedObject var board: ServiceBoard
    /// The service whose details are open, or `adding`.
    @State var open: String?
    @State var choosing = false
    /// Brings a part of the page into view.
    var reveal: (String) -> Void = { _ in }

    static let adding = "+"
    static let top = "in use"

    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            inUse.id(Self.top)
            SettingsCard(title: "Providers") { rows(board.others) }
            SettingsCard(title: "On this Mac", note: "Your screen stays here. Slower than cloud models.") { rows(board.local) }
            SettingsCard(title: "Your own") {
                Disclosure(isOpen: open == Self.adding, toggle: { toggle(Self.adding) }) {
                    Image(systemName: "plus").frame(width: 28, height: 28).background(Bench.hover, in: RoundedRectangle(cornerRadius: 7))
                    SettingsText(title: "Add another provider", help: "Any server with an OpenAI or Anthropic compatible API")
                } details: { AddServer(board: board) { open = $0 } }
                .id(Self.adding)
            }
        }
        .onChange(of: open) { if let open { reveal(open) } }
        // Words about a problem are added at the end, which can be out of view.
        .onChange(of: open.flatMap { $0 == Self.adding ? board.findProblem : board.states[$0]?.problem }) { _, problem in
            if let open, problem != nil { reveal(open) }
        }
        .onChange(of: choosing) { if choosing { reveal(Self.top) } }
        .task {
            board.refresh()
            await model.lookForKey()
            // While the page is open, a server that is started shows up by itself.
            while !Task.isCancelled {
                await board.lookForServers()
                try? await Task.sleep(for: .seconds(4))
            }
        }
    }

    private func toggle(_ id: String) { open = open == id ? nil : id }

    // MARK: The model in use

    private var inUse: some View {
        SettingsCard(title: "In use") {
            let service = board.trying?.service ?? model.draft.service
            Button { choosing.toggle() } label: {
                HStack(spacing: 12) {
                    ServiceMark(service: service)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(board.trying?.model.name ?? board.name(model.draft)).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                        standing(service)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Text(choosing ? "Close" : "Change").padding(.horizontal, 10).frame(height: 28)
                        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Bench.line))
                }
                .padding(14)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Shows the models you can choose.")
            if let problem = board.problem ?? failure { ProblemText(words: problem).padding([.horizontal, .bottom], 14) }
            if choosing {
                SettingsLine()
                ModelList(model: model, board: board) { choosing = false }
            }
            SettingsLine()
            SettingRow(setting: .effort, model: model)
            if service == .openAI {
                SettingsLine()
                SettingRow(setting: .fast, model: model)
            }
        }
    }

    private var failure: String? { if case .failed(let problem) = model.vision, board.trying == nil { return problem } else { return nil } }

    @ViewBuilder private func standing(_ service: ModelService) -> some View {
        let place = service.isOnThisMac ? "\(service.name) on this Mac" : service.name
        if board.trying != nil || model.vision == .checking { StatusWord(words: "Checking that it can find things on a screen…", color: Bench.attention) }
        else if !model.draft.isConnected(environment: model.environment) { StatusWord(words: "Not connected", color: Bench.muted) }
        else if model.vision == .passed { StatusWord(words: "Ready · \(place)") }
        else { StatusWord(words: "Checked at the next start · \(place)", color: Bench.muted) }
    }

    // MARK: Services

    private func rows(_ services: [ModelService]) -> some View {
        ForEach(services) { service in
            if service != services.first { SettingsLine() }
            let state = board.state(service)
            let canOpen = state.isConnected || !service.needsKey || open == service.id
            Disclosure(isOpen: open == service.id, showsArrow: canOpen, toggle: { toggle(service.id) }) {
                ServiceMark(service: service)
                SettingsText(title: service.name)
                if state.isBusy { StatusWord(words: "Checking…", color: Bench.attention) }
                else if service.isKnown, !service.needsKey { StatusWord(words: state.isConnected ? "Running" : "Not running", color: state.isConnected ? Bench.good : Bench.muted) }
                else if state.isConnected { StatusWord(words: "Connected") }
                else if !canOpen { Button("Connect") { open = service.id }.buttonStyle(BenchButton()) }
            } details: {
                if service.isKnown, !service.needsKey { ServerDetails(service: service, board: board) } else {
                    KeyDetails(service: service, model: model, board: board) { choosing = true }
                }
            }
            .id(service.id)
        }
    }
}

private func hint(_ words: String) -> Text { Text(verbatim: words).foregroundStyle(Bench.muted) }

/// A row that opens to show more. The whole row can be pressed.
struct Disclosure<Head: View, Details: View>: View {
    let isOpen: Bool
    /// A row with its own button to open it needs no arrow.
    var showsArrow = true
    let toggle: () -> Void
    @ViewBuilder let head: Head
    @ViewBuilder let details: Details

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                head
                if showsArrow {
                    Button(action: toggle) {
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .medium)).foregroundStyle(Bench.muted)
                            .rotationEffect(.degrees(isOpen ? 90 : 0)).frame(width: 16, height: 28).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isOpen ? "Hide details" : "Show details")
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .contentShape(Rectangle())
            .onTapGesture(perform: toggle)
            if isOpen {
                VStack(alignment: .leading, spacing: 10) { details }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(EdgeInsets(top: 2, leading: 54, bottom: 16, trailing: 14))
            }
        }
    }
}

// MARK: Choosing a model

struct ModelList: View {
    @ObservedObject var model: AppModel
    @ObservedObject var board: ServiceBoard
    /// Nil shows the models of every connected service.
    var only: ModelService?
    let close: () -> Void
    @State private var search = ""

    private var words: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func models(_ service: ModelService) -> [ServiceDirectory.Model] {
        var all = board.state(service).models ?? []
        // One typed by hand is not in any list.
        if service == model.draft.service, !model.draft.model.isEmpty, !all.contains(where: { $0.id == model.draft.model }) {
            all.insert(.init(id: model.draft.model), at: 0)
        }
        return words.isEmpty ? all : all.filter { ($0.name + " " + $0.id).localizedCaseInsensitiveContains(words) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SearchField(prompt: "Search, or type the name of any model", text: $search).padding(.horizontal, 4)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(only.map { [$0] } ?? board.connected) { service in group(service) }
                    if only == nil, board.connected.isEmpty { Text("Connect a provider below first.").foregroundStyle(Bench.muted).padding(10) }
                }
                .padding(6)
            }
            .frame(height: only == nil ? 260 : 190)
        }
        .task(id: board.connected) { await board.listAll() }
    }

    @ViewBuilder private func group(_ service: ModelService) -> some View {
        let found = models(service)
        Text(service.name).font(Bench.small).foregroundStyle(Bench.muted).padding(EdgeInsets(top: 8, leading: 10, bottom: 3, trailing: 10))
        if board.state(service).models == nil {
            Text(board.state(service).problem ?? "Looking for models…").foregroundStyle(Bench.muted).padding(.horizontal, 32).padding(.vertical, 5)
        }
        // Two services can have a model of the same name.
        ForEach(found.map { Listed(service: service.id, model: $0) }) { listed in
            let entry = listed.model
            ModelEntry(name: entry.name, note: note(service, entry), isOn: service == model.draft.service && entry.id == model.draft.model) {
                choose(service, entry)
            }
        }
        if !words.isEmpty, !found.contains(where: { $0.id == words }) {
            ModelEntry(name: "Use “\(words)”", note: "", isOn: false) { choose(service, .init(id: words)) }
        }
    }

    private struct Listed: Identifiable {
        let service: String, model: ServiceDirectory.Model
        var id: String { service + " " + model.id }
    }

    private func note(_ service: ModelService, _ entry: ServiceDirectory.Model) -> String {
        if board.isMissed(service, entry.id) { return "Failed its check" }
        return service == .openAI && entry.id == ProviderDraft.defaultModel ? "Recommended" : ""
    }

    private func choose(_ service: ModelService, _ entry: ServiceDirectory.Model) {
        close()
        Task { await board.use(.init(service: service, model: entry)) }
    }
}

private struct ModelEntry: View {
    let name: String, note: String, isOn: Bool
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: "checkmark").font(.system(size: 10, weight: .semibold)).opacity(isOn ? 1 : 0).frame(width: 12)
                Text(name).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 8)
                Text(note).foregroundStyle(Bench.muted).fixedSize()
            }
            .padding(.horizontal, 10).frame(height: 30)
            .background(isHovering ? Bench.hover : .clear, in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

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
                SecureField("\(service.name) API key", text: $key, prompt: hint("Paste your key")).modifier(BenchField()).accessibilityLabel("\(service.name) API key").onSubmit(connect)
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
                TextField("Address", text: $address, prompt: hint("Empty for the usual one")).modifier(BenchField())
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
        field("Address") { TextField("Address", text: $address, prompt: hint("https://example.com/v1")).modifier(BenchField()).onSubmit(add) }
        field("API key, if it needs one") { SecureField("API key", text: $key, prompt: hint("Kept in your Keychain")).modifier(BenchField()).onSubmit(add) }
        Button { showsAdvanced.toggle() } label: {
            Label("Advanced", systemImage: showsAdvanced ? "chevron.down" : "chevron.right").foregroundStyle(Bench.muted).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        if showsAdvanced {
            field("Name") { TextField("Name", text: $name, prompt: hint("Its address")).modifier(BenchField()) }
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
