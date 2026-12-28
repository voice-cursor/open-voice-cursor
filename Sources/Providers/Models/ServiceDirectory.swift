import Foundation

/// What a service says about itself: whether it takes a key, which models it has, and which protocol an unknown one speaks.
/// None of it costs anything, and no picture is sent.
public struct ServiceDirectory: Sendable {
    public struct Model: Sendable, Equatable, Identifiable {
        public let id: String
        public let name: String

        public init(id: String, name: String? = nil) { (self.id, self.name) = (id, name ?? id) }
    }

    /// A server the user gave only an address for.
    public struct Found: Sendable, Equatable {
        public let settings: ServiceSettings
        /// Empty when the server does not list its models.
        public let models: [Model]

        public init(settings: ServiceSettings, models: [Model]) { (self.settings, self.models) = (settings, models) }
    }

    private let transport: any HTTPTransport

    public init() { self.init(transport: URLSessionTransport.shared) }
    init(transport: any HTTPTransport) { self.transport = transport }

    // MARK: A known service

    /// Throws when the service does not take the key.
    public func checkKey(_ key: String, for service: ModelService) async throws {
        do {
            // OpenRouter lists its models for anyone, so there the key itself is asked about.
            _ = try await get(service.baseURL.appendingPathComponent(service.id == ModelService.openRouter.id ? "key" : "models"), service.wire, key: key)
        } catch ProviderError.badRequest(status: 400) {
            // This is how Google says it.
            throw ProviderError.unauthorized
        } catch ProviderError.forbidden where service == .openAI {
            // Its keys can be limited to requests. The check of the model shows whether it is any good.
        }
    }

    /// The models to choose from, without those known not to see pictures. The vendor's own list is long and mostly of other kinds,
    /// so where the app offers some by name, only those are shown.
    public func models(of service: ModelService, key: String?) async throws -> [Model] {
        if !service.models.isEmpty { return service.models.map { Model(id: $0.id, name: $0.name) } }
        let listed = try read(try await get(service.baseURL.appendingPathComponent("models"), service.wire, key: key)).models
        let seeing = await seeingModels(of: service, listed: listed.map(\.id), key: key)
        return listed.filter { $0.sees ?? seeing?[$0.id] ?? true }.map { Model(id: $0.id, name: $0.display_name ?? $0.name) }
    }

    /// Ollama and LM Studio say in their own API which of their models can see. Nil when this one does not.
    private func seeingModels(of service: ModelService, listed: [String], key: String?) async -> [String: Bool]? {
        let root = service.baseURL.deletingLastPathComponent()
        switch service.id {
        case ModelService.ollama.id:
            struct Details: Decodable { let capabilities: [String]? }
            return await withTaskGroup(of: (String, Bool?).self) { group in
                for id in listed {
                    group.addTask {
                        guard var request = try? jsonRequest(root.appendingPathComponent("api/show"), body: ["model": id], timeout: 5) else { return (id, nil) }
                        ServiceWire.sign(&request, service.wire, key: key)
                        let known = (try? await fetch(request)).flatMap { try? JSONDecoder().decode(Details.self, from: $0) }?.capabilities
                        return (id, known?.contains("vision"))
                    }
                }
                return await group.reduce(into: [:]) { $0[$1.0] = $1.1 }
            }
        case ModelService.lmStudio.id:
            struct List: Decodable {
                struct Entry: Decodable {
                    let id: String
                    let type: String
                }
                let data: [Entry]
            }
            guard let data = try? await get(root.appendingPathComponent("api/v0/models"), service.wire, key: key, timeout: 5),
                  let list = try? JSONDecoder().decode(List.self, from: data) else { return nil }
            return Dictionary(list.data.map { ($0.id, $0.type == "vlm") }) { first, _ in first }
        default: return nil
        }
    }

    // MARK: An unknown server

    /// Finds out how to talk to a server from the list of its models. `wire` is the user's own word for it.
    public func find(_ address: String, name: String?, key: String?, wire: ModelProtocol?) async throws -> Found {
        let bases = try Self.bases(address)
        let hasKey = key?.isEmpty == false
        func found(_ base: URL, _ wire: ModelProtocol, _ models: [Model]) -> Found {
            Found(settings: ServiceSettings(name: name, protocol: wire, baseURL: base.absoluteString, needsKey: hasKey), models: models)
        }
        var failure: ProviderError?
        for base in bases {
            // The Anthropic protocol has its own header for the key, so it is asked for by its own request.
            for asked in wire.map({ [$0] }) ?? [.chat, .messages] {
                do {
                    let list = try read(try await get(base.appendingPathComponent("models"), asked, key: key))
                    let spoken = wire ?? (list.isAnthropic ? .messages : .chat)
                    return found(base, spoken, list.models.filter { $0.sees != false }.map { Model(id: $0.id, name: $0.display_name ?? $0.name) })
                } catch {
                    let problem = ProviderError.from(error)
                    // Nothing is there at all, so asking in another way only takes longer.
                    if [.network, .timeout, .cancelled].contains(problem) { throw problem }
                    // A refused key says more than a page that is not there.
                    if failure == nil || problem == .unauthorized { failure = problem }
                }
            }
        }
        // Some servers answer requests but list nothing. The user then names the model, and the check of it tells the rest.
        if failure == .modelNotFound || failure == .badRequest(status: 405), let base = bases.first { return found(base, wire ?? .chat, []) }
        if failure == .unauthorized, !hasKey { throw ProviderError.invalidConfig("This server asks for a key.") }
        throw failure ?? .network
    }

    /// The address of a server that need not be running yet.
    public static func address(_ text: String) throws -> URL { try bases(text)[0] }

    /// The addresses to try. People paste what the vendor's page shows, which can be a whole endpoint or only the host.
    static func bases(_ address: String) throws -> [URL] {
        var text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.contains("://") {
            let host = URL(string: "http://" + text)?.host ?? ""
            text = (ModelService.isLocal(host) ? "http://" : "https://") + text
        }
        while text.hasSuffix("/") { text.removeLast() }
        for end in ["/chat/completions", "/responses", "/messages", "/models"] where text.hasSuffix(end) { text.removeLast(end.count) }
        guard let url = URL(string: text) else { throw ProviderError.invalidConfig("This is not an address. Use a form such as https://example.com/v1.") }
        let service = ModelService(id: "new", name: "the server", wire: .chat, baseURL: url)
        if let problem = service.problem { throw ProviderError.invalidConfig(problem) }
        return url.path.isEmpty ? [url.appendingPathComponent("v1"), url] : [url]
    }

    // MARK: Requests

    private struct List {
        struct Model: Decodable {
            struct Capabilities: Decodable {
                struct Flag: Decodable { let supported: Bool }
                let image_input: Flag?
            }
            struct Architecture: Decodable { let input_modalities: [String]? }
            let id: String
            let type: String?
            let name: String?
            let display_name: String?
            let capabilities: Capabilities?
            let architecture: Architecture?

            private enum Key: String, CodingKey { case id, type, name, display_name, capabilities, architecture }
            init(from decoder: Decoder) throws {
                let values = try decoder.container(keyedBy: Key.self)
                id = try values.decode(String.self, forKey: .id)
                // Only the id is the same everywhere. What another server means by the rest is left alone.
                type = try? values.decode(String.self, forKey: .type)
                name = try? values.decode(String.self, forKey: .name)
                display_name = try? values.decode(String.self, forKey: .display_name)
                capabilities = try? values.decode(Capabilities.self, forKey: .capabilities)
                architecture = try? values.decode(Architecture.self, forKey: .architecture)
            }

            var sees: Bool? { capabilities?.image_input?.supported ?? architecture?.input_modalities?.contains("image") }
        }
        let models: [Model]
        /// In Anthropic's own list each entry says it is a model, and the list does not call itself one.
        let isAnthropic: Bool
    }

    private func read(_ data: Data) throws -> List {
        struct Raw: Decodable {
            let object: String?
            let data: [List.Model]?
        }
        guard let raw = try? JSONDecoder().decode(Raw.self, from: data), let models = raw.data else {
            throw ProviderError.invalidResponse("The list of models could not be read.")
        }
        return List(models: models, isAnthropic: raw.object == nil && !models.isEmpty && models.allSatisfy { $0.type == "model" })
    }

    private func get(_ url: URL, _ wire: ModelProtocol, key: String?, timeout: TimeInterval = 30) async throws -> Data {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        ServiceWire.sign(&request, wire, key: key)
        return try await fetch(request)
    }

    private func fetch(_ request: URLRequest) async throws -> Data {
        try await collectBody(try await openChecked(transport, request), limit: 16 << 20)
    }
}
