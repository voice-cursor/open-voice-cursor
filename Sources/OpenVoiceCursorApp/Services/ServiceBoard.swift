import Foundation
import Providers

/// The services a model can run on, as the Models page shows them. A model is tried before it takes the place of the one in use,
/// so a choice that does not work changes nothing.
@MainActor final class ServiceBoard: ObservableObject {
    struct State: Equatable {
        /// It has its key, or its server answers.
        var isConnected = false
        var isBusy = false
        var problem: String?
        /// Nil until the service was asked for them.
        var models: [ServiceDirectory.Model]?
    }

    struct Choice: Equatable {
        let service: ModelService
        let model: ServiceDirectory.Model
    }

    @Published private(set) var states: [String: State] = [:]
    /// The model that is being checked.
    @Published private(set) var trying: Choice?
    /// Why the last choice was not taken.
    @Published private(set) var problem: String?
    /// Models that failed their check since launch, by `checkName`.
    @Published private(set) var missed: Set<String> = []
    @Published private(set) var isFinding = false
    @Published private(set) var findProblem: String?

    private unowned let model: AppModel
    private var backend: Backend { model.backend }
    private var latest = 0

    init(model: AppModel) { self.model = model }

    var services: [ModelService] { ModelService.all(in: model.preferences.services) }
    /// Services with a server of their own to start.
    var local: [ModelService] { services.filter { $0.isKnown && !$0.needsKey } }
    var others: [ModelService] { services.filter { !$0.isKnown || $0.needsKey } }
    var connected: [ModelService] { services.filter { state($0).isConnected } }

    func state(_ service: ModelService) -> State { states[service.id] ?? State() }
    private func set(_ service: ModelService, _ edit: (inout State) -> Void) { edit(&states[service.id, default: State()]) }

    // MARK: Keys

    func isFromEnvironment(_ service: ModelService) -> Bool { !backend.hasKey(service) && environmentKey(service) != nil }
    private func environmentKey(_ service: ModelService) -> String? { ProviderDraft(service: service, model: nil, effort: nil).resolvedKey(environment: model.environment) }
    private func key(_ service: ModelService) -> String? { backend.savedKey(service) ?? environmentKey(service) }

    /// Looks up which services have a key. Reads none of them and asks nobody.
    func refresh() {
        for service in others {
            let isConnected = !service.needsKey || backend.hasKey(service) || environmentKey(service) != nil
            if state(service).isConnected != isConnected { set(service) { $0.isConnected = isConnected } }
        }
    }

    /// Checks a key with its service and keeps it. When nothing works yet, the service's first model is taken right away.
    func connect(_ service: ModelService, key: String) async {
        guard await take(key, for: service) else { return }
        if service == model.draft.service { await model.verifyModel() }
        else if !model.draft.isConnected(environment: model.environment), let first = service.models.first {
            await use(Choice(service: service, model: .init(id: first.id, name: first.name)))
        }
        await list(service)
    }

    /// One press for all of it: a new key, if there is one, and then the model. Without a model it stops once the service
    /// has said what it has. Whether the model works now.
    @discardableResult
    func setUp(_ service: ModelService, key: String, model id: String?) async -> Bool {
        problem = nil
        if !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { guard await take(key, for: service) else { return false } }
        guard let id else {
            await list(service)
            return false
        }
        if service == model.draft.service, id == model.draft.model {
            if model.vision != .passed { await model.verifyModel() }
        } else { await use(Choice(service: service, model: .init(id: id, name: service.models.first { $0.id == id }?.name))) }
        return model.vision == .passed && model.draft.service == service && model.draft.model == id
    }

    private func take(_ key: String, for service: ModelService) async -> Bool {
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, !state(service).isBusy else { return false }
        set(service) { ($0.isBusy, $0.problem) = (true, nil) }
        do { try await backend.checkKey(key, for: service) } catch {
            let failure = ProviderError.from(error)
            set(service) { ($0.isBusy, $0.problem) = (false, failure == .unauthorized ? AppModel.refused(service) : Self.words(failure)) }
            return false
        }
        backend.saveKey(key, for: service)
        model.refreshVoice()
        set(service) { ($0.isBusy, $0.isConnected, $0.models) = (false, true, nil) }
        problem = nil
        if service == model.draft.service { model.draft.key = key }
        return true
    }

    /// A key or a model is being asked about.
    var isChecking: Bool { trying != nil || model.vision == .checking || states.values.contains(where: \.isBusy) }

    /// Why the service or the last model tried on it does not work.
    func problem(with service: ModelService) -> String? {
        if let own = state(service).problem ?? problem { return own }
        guard service == model.draft.service, case .failed(let words) = model.vision else { return nil }
        return words
    }

    /// The service has just answered with the model in use.
    func works(_ service: ModelService) {
        problem = nil
        if state(service).problem != nil { set(service) { $0.problem = nil } }
        refresh()
    }

    /// The only way a saved key goes. A service the user added goes with it.
    func disconnect(_ service: ModelService) {
        latest += 1
        trying = nil
        if service == model.draft.service, service.isKnown { model.forgetKey() } else { backend.deleteKey(service) }
        states[service.id] = nil
        if !service.isKnown {
            model.change {
                $0.services[service.id] = nil
                guard $0.provider == service.id else { return }
                let standard = Preferences()
                ($0.provider, $0.model, $0.effort) = (standard.provider, standard.model, standard.effort)
            }
            model.adopt()
        }
        refresh()
        model.refreshVoice()
    }

    // MARK: Models

    func list(_ service: ModelService) async {
        guard state(service).isConnected, state(service).models == nil else { return }
        do {
            let models = try await backend.models(of: service, key: service.models.isEmpty ? key(service) : nil)
            set(service) { ($0.models, $0.problem) = (models, nil) }
        } catch { set(service) { $0.problem = Self.words(.from(error)) } }
    }

    func listAll() async {
        await withTaskGroup(of: Void.self) { group in for service in connected { group.addTask { await self.list(service) } } }
    }

    /// Whether the servers on this Mac run, and what they have.
    func lookForServers() async {
        await withTaskGroup(of: Void.self) { group in
            for service in local {
                group.addTask { @MainActor in
                    let found = try? await self.backend.models(of: service, key: nil)
                    let next = State(isConnected: found != nil, models: found)
                    // Its address may have changed while it was asked.
                    if !Task.isCancelled, self.local.contains(service), self.state(service) != next { self.states[service.id] = next }
                }
            }
        }
    }

    func isMissed(_ service: ModelService, _ id: String) -> Bool { missed.contains(ProviderDraft(service: service, model: id, effort: nil).checkName) }

    /// Tries the model with the test picture, and goes over to it when it passes.
    func use(_ choice: Choice) async {
        latest += 1
        let request = latest, before = model.draft
        problem = nil
        var next = ProviderDraft(service: choice.service, model: choice.model.id, effort: nil)
        next.key = choice.service == before.service ? before.key : backend.savedKey(choice.service) ?? ""
        if next.service == before.service, next.model == before.model, model.vision == .passed { return trying = nil }
        switch next.config(environment: model.environment) {
        case .failure(let failure): (trying, problem) = (nil, failure.message)
        case .success(let config):
            trying = choice
            let result: Result<PictureGrid, ProviderError>
            do { result = .success(try await backend.checkVision(config)) } catch { result = .failure(.from(error)) }
            guard request == latest else { return }
            trying = nil
            // The settings file or another page chose something else meanwhile, and that counts.
            guard before == model.draft else { return }
            switch result {
            case .success(let grid):
                missed.remove(next.checkName)
                model.use(next, grid: grid)
            case .failure(let failure):
                // A refused key or a lost connection says nothing about the model.
                if ![.unauthorized, .network, .timeout].contains(failure) { missed.insert(next.checkName) }
                var why = "\(choice.model.name) was not chosen. \(Self.words(failure))"
                if case .visionCheckFailed = failure { why = "\(choice.model.name) did not find the target in the test picture, so it was not chosen." }
                problem = why + (model.vision == .passed ? " Still using \(name(before))." : "")
            }
        }
    }

    /// The advice to look in Settings is of no use there.
    static func words(_ failure: ProviderError) -> String {
        [.forbidden, .modelNotFound, .unauthorized].contains(failure) ? failure.errorDescription ?? failure.hint : failure.hint
    }

    /// The name a model is shown by.
    func name(_ draft: ProviderDraft) -> String {
        (state(draft.service).models ?? []).first { $0.id == draft.model }?.name
            ?? draft.service.models.first { $0.id == draft.model }?.name ?? (draft.model.isEmpty ? "No model" : draft.model)
    }

    // MARK: Servers

    /// Another address for a server on this Mac or in the same network. Empty goes back to the usual one. Says what is wrong with it.
    func move(_ service: ModelService, to address: String) -> String? {
        var url: String?
        if !address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            do { url = try ServiceDirectory.address(address).absoluteString } catch { return ProviderError.from(error).errorDescription }
        }
        model.change { $0.services[service.id] = url.map { ServiceSettings(baseURL: $0) } }
        model.adopt()
        states[service.id] = nil
        Task { [model] in await model.board.lookForServers() }
        return nil
    }

    /// Adds a server by its address. Returns its id once it answers.
    func add(address: String, name: String, key: String, wire: ModelProtocol?) async -> String? {
        guard !isFinding else { return nil }
        (isFinding, findProblem) = (true, nil)
        defer { isFinding = false }
        let (name, key) = (name.trimmingCharacters(in: .whitespacesAndNewlines), key.trimmingCharacters(in: .whitespacesAndNewlines))
        do {
            let found = try await backend.findService(address, name: name.isEmpty ? nil : name, key: key.isEmpty ? nil : key, wire: wire)
            guard let url = found.settings.baseURL.flatMap(URL.init(string:)) else { return nil }
            let place = (url.host ?? "server") + (url.port.map { ":\($0)" } ?? "")
            let taken = Set(services.map(\.id))
            let id = ([place] + (2...99).map { "\(place) \($0)" }).first { !taken.contains($0) } ?? UUID().uuidString
            model.change { $0.services[id] = found.settings }
            guard let service = services.first(where: { $0.id == id }) else { return nil }
            if !key.isEmpty { backend.saveKey(key, for: service) }
            states[id] = State(isConnected: true, models: found.models)
            return id
        } catch {
            let failure = ProviderError.from(error)
            findProblem = failure == .unauthorized ? "The server did not accept this key." : Self.words(failure)
            return nil
        }
    }
}
