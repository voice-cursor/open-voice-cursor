import Foundation
import XCTest
@testable import Providers

/// Answers by the end of the address.
private final class Pages: HTTPTransport, @unchecked Sendable {
    let pages: [String: (Int, String)]
    private let lock = NSLock()
    private var recorded: [URLRequest] = []
    var requests: [URLRequest] { lock.withLock { recorded } }

    init(_ pages: [String: (Int, String)]) { self.pages = pages }

    func open(_ request: URLRequest) async throws -> (HTTPHead, AsyncThrowingStream<Data, Error>) {
        lock.withLock { recorded.append(request) }
        let page = pages[request.url!.absoluteString] ?? (404, "{}")
        return try await FakeTransport(status: page.0, chunks: [page.1]).open(request)
    }
}

final class ServiceDirectoryTests: XCTestCase {
    private let list = #"{"object":"list","data":[{"id":"a"},{"id":"b"}]}"#

    private func failure(_ work: () async throws -> Void) async -> ProviderError? {
        do { try await work() } catch { return error as? ProviderError }
        return nil
    }

    func testEachServiceIsAskedAboutItsKeyInItsOwnWay() async throws {
        let pages = Pages(["https://openrouter.ai/api/v1/key": (200, "{}"), "https://api.anthropic.com/v1/models": (200, #"{"data":[]}"#)])
        try await ServiceDirectory(transport: pages).checkKey("k", for: .openRouter)
        try await ServiceDirectory(transport: pages).checkKey("k", for: .anthropic)
        XCTAssertEqual(pages.requests[0].value(forHTTPHeaderField: "Authorization"), "Bearer k")
        XCTAssertEqual(pages.requests[1].value(forHTTPHeaderField: "x-api-key"), "k")
        XCTAssertNil(pages.requests[1].value(forHTTPHeaderField: "Authorization"))
        // Google answers 400 to a wrong key, the others 401.
        for (service, status) in [(ModelService.gemini, 400), (.openAI, 401)] {
            let pages = Pages([service.baseURL.absoluteString + "/models": (status, "{}")])
            let problem = await failure { try await ServiceDirectory(transport: pages).checkKey("k", for: service) }
            XCTAssertEqual(problem, .unauthorized, service.name)
        }
        // A restricted OpenAI key may not list models and still work.
        try await ServiceDirectory(transport: Pages(["https://api.openai.com/v1/models": (403, "{}")])).checkKey("k", for: .openAI)
    }

    func testOnlyModelsThatMaySeeAreListed() async throws {
        let mixed = #"{"data":[{"id":"a","name":"A"},{"id":"b","architecture":{"input_modalities":["text","image"]}},{"id":"c","architecture":{"input_modalities":["text"]}}]}"#
        let router = Pages(["https://openrouter.ai/api/v1/models": (200, mixed)])
        let open = try await ServiceDirectory(transport: router).models(of: .openRouter, key: "k")
        XCTAssertEqual(open, [.init(id: "a", name: "A"), .init(id: "b")])
        let studio = Pages(["http://localhost:1234/v1/models": (200, list),
                            "http://localhost:1234/api/v0/models": (200, #"{"data":[{"id":"a","type":"llm"},{"id":"b","type":"vlm"}]}"#)])
        let seeing = try await ServiceDirectory(transport: studio).models(of: .lmStudio, key: nil)
        XCTAssertEqual(seeing.map(\.id), ["b"])
        for (capabilities, count) in [("vision", 2), ("completion", 0)] {
            let ollama = Pages(["http://localhost:11434/v1/models": (200, list), "http://localhost:11434/api/show": (200, #"{"capabilities":["\#(capabilities)"]}"#)])
            let found = try await ServiceDirectory(transport: ollama).models(of: .ollama, key: nil)
            XCTAssertEqual(found.count, count)
        }
        // An older server that does not say hides nothing.
        let old = try await ServiceDirectory(transport: Pages(["http://localhost:11434/v1/models": (200, list)])).models(of: .ollama, key: nil)
        XCTAssertEqual(old.count, 2)
    }

    func testAnUnknownServerShowsHowItWantsToBeAsked() async throws {
        func find(_ address: String, _ pages: [String: (Int, String)], key: String? = nil, wire: ModelProtocol? = nil) async throws -> ServiceDirectory.Found {
            try await ServiceDirectory(transport: Pages(pages)).find(address, name: nil, key: key, wire: wire)
        }
        let chat = try await find("example.com", ["https://example.com/v1/models": (200, list)], key: "k")
        XCTAssertEqual(chat.settings, ServiceSettings(protocol: .chat, baseURL: "https://example.com/v1", needsKey: true))
        XCTAssertEqual(chat.models.map(\.id), ["a", "b"])
        let bare = try await find("https://example.com/", ["https://example.com/models": (200, list)])
        XCTAssertEqual(bare.settings.baseURL, "https://example.com")
        let claude = try await find("https://example.com/v1/messages",
                                    ["https://example.com/v1/models": (200, #"{"data":[{"id":"c","type":"model","display_name":"C"}],"has_more":false}"#)])
        XCTAssertEqual(claude.settings.protocol, .messages)
        XCTAssertEqual(claude.models, [.init(id: "c", name: "C")])
        let told = try await find("https://example.com/v1", ["https://example.com/v1/models": (200, list)], wire: .responses)
        XCTAssertEqual(told.settings.protocol, .responses)
        let silent = try await find("https://example.com/v1", [:])
        XCTAssertEqual(silent.models, [], "the user names the model")
        let refused = await failure { _ = try await find("https://example.com/v1", ["https://example.com/v1/models": (401, "{}")], key: "k") }
        XCTAssertEqual(refused, .unauthorized)
        let asks = await failure { _ = try await find("https://example.com/v1", ["https://example.com/v1/models": (401, "{}")]) }
        XCTAssertEqual(asks?.errorDescription, "This server asks for a key.")
    }

    func testAnAddressIsTakenAsPeoplePasteIt() throws {
        XCTAssertEqual(try ServiceDirectory.address("localhost:8080").absoluteString, "http://localhost:8080/v1")
        XCTAssertEqual(try ServiceDirectory.address(" https://example.com/api/v1/chat/completions ").absoluteString, "https://example.com/api/v1")
        for bad in ["", "http://example.com/v1", "https://user:pw@example.com/v1", "ftp://example.com"] {
            XCTAssertThrowsError(try ServiceDirectory.address(bad), bad)
        }
    }

    /// The real vendors with a wrong key, and local servers. Runs only with OVC_LIVE_DIRECTORY set. Sends no real key.
    func testRealServices() async throws {
        guard ProcessInfo.processInfo.environment["OVC_LIVE_DIRECTORY"] != nil else { throw XCTSkip("Set OVC_LIVE_DIRECTORY to run") }
        await withTaskGroup(of: Void.self) { group in
            for service in ModelService.known where service.needsKey {
                group.addTask {
                    let problem = await self.failure { try await ServiceDirectory().checkKey("wrong", for: service) }
                    print("REAL", service.name, problem as Any)
                    XCTAssertEqual(problem, .unauthorized, service.name)
                }
            }
        }
        if let url = ProcessInfo.processInfo.environment["OVC_LIVE_URL"] {
            let ollama = try XCTUnwrap(ModelService.find("ollama", in: ["ollama": ServiceSettings(baseURL: url)]))
            let models = try await ServiceDirectory().models(of: ollama, key: nil)
            print("REAL Ollama", models.map(\.id))
            let found = try await ServiceDirectory().find(url.replacingOccurrences(of: "/v1", with: ""), name: nil, key: nil, wire: nil)
            print("REAL found", found.settings, found.models.count)
        }
    }
}
