import AppKit
import CoreImage
import Foundation
import LiveExecution
import Providers
import Testing
@testable import LiveEngine

/// A service that keeps nothing, without a network.
struct EngineServiceLinkTests {
    nonisolated private struct Server: HTTPTransport {
        var status = 200
        var words: [String] = []
        func open(_ request: URLRequest) async throws -> (HTTPHead, AsyncThrowingStream<Data, Error>) {
            let events = try words.map { try JSONSerialization.data(withJSONObject: ["choices": [["delta": ["content": $0]]]]) }
            return (HTTPHead(status: status), AsyncThrowingStream { stream in
                for event in events { stream.yield(Data("data: ".utf8) + event + Data("\n\n".utf8)) }
                stream.yield(Data("data: [DONE]\n\n".utf8))
                stream.finish()
            })
        }
    }

    private func body() -> EngineDesktopRequest {
        let context = EngineDesktopRequest.Context(request: "x", task: nil, prior: [], results: [], notes: [], width: 100, height: 100)
        var options = EngineDesktopRequest.Options(model: "m")
        options.earlier = (1...4).map { EngineExchange(request: "\($0)", picture: Data([UInt8($0)]), reply: #"["observe"]"#, results: []) }
        return EngineDesktopRequest(context: context, overview: Data([9]), options: options)
    }

    private func link(_ server: Server) throws -> EngineServiceLink {
        try EngineServiceLink(ProviderConfig(model: "m", effort: .automatic, service: .ollama), transport: server)
    }

    @Test func handsOverCommandsAndNotTheWrapping() async throws {
        let link = try link(Server(words: ["<think>\n[\"click\",1", ",1]\n</think>\n```json\n[\"click\",10,", "20]\nnot a command\n[\"observe\"]", ""]))
        var unread: [String] = [], lines: [String] = [], isWhole = false
        await link.serve(onUnread: { unread.append($0) }, onClose: { _ in })
        for try await output in try await link.request(body()) {
            switch output {
            case .command(let step): lines.append(step.line)
            case .completed(let id): isWhole = id.isEmpty
            }
        }
        #expect(lines == [#"["click",10,20]"#, #"["observe"]"#])
        #expect(isWhole)
        #expect(unread.count == 1 && unread[0].contains("not a command"))
    }

    @Test func aRefusalEndsTheSessionAndAnOverloadDoesNot() async throws {
        for (status, isFinal) in [(401, true), (404, true), (400, true), (429, false), (503, false)] {
            let link = try link(Server(status: status))
            var closed: [Error] = [], thrown: Error?
            await link.serve(onUnread: { _ in }, onClose: { closed.append($0) })
            do { for try await _ in try await link.request(body()) {} } catch { thrown = error }
            await Task.yield()
            #expect((thrown is EngineServiceRefusal) == isFinal)
            #expect((thrown is URLError) == !isFinal)
            for _ in 0..<50 where closed.isEmpty && isFinal { try await Task.sleep(for: .milliseconds(5)) }
            #expect(closed.count == (isFinal ? 1 : 0))
        }
    }

    /// Anthropic, with one answer for each request.
    nonisolated private final class Threads: HTTPTransport, @unchecked Sendable {
        private let lock = NSLock()
        private var answers: [String?]
        private(set) var bodies: [[String: Any]] = []
        /// The id of a reply, or nil for a thread that is lost.
        init(_ answers: [String?]) { self.answers = answers }

        func open(_ request: URLRequest) async throws -> (HTTPHead, AsyncThrowingStream<Data, Error>) {
            let body = try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any] ?? [:]
            let answer = lock.withLock { () -> String? in
                bodies.append(body)
                return answers.removeFirst()
            }
            let lines = answer.map { id in [#"{"type":"message_start","message":{"id":"\#(id)"}}"#,
                                            #"{"type":"content_block_delta","delta":{"type":"text_delta","text":"[\"observe\"]"}}"#, #"{"type":"message_stop"}"#] }
            let text = lines?.map { "data: \($0)\n\n" }.joined() ?? #"{"error":{"details":{"error_code":"thread_not_found"}}}"#
            return (HTTPHead(status: answer == nil ? 404 : 200), AsyncThrowingStream { stream in
                stream.yield(Data(text.utf8))
                stream.finish()
            })
        }
    }

    /// The id the next request can go on from, or nil when the session has to be sent again.
    private func ask(_ link: EngineServiceLink, after previous: String?) async throws -> String? {
        var options = body().options
        options.previous = previous
        if previous != nil { options.earlier = [] }
        do {
            for try await output in try await link.request(EngineDesktopRequest(context: body().context, overview: Data([9]), options: options)) {
                if case .completed(let id) = output { return id }
            }
        } catch is EngineDesktopSocket.SessionGone {}
        return nil
    }

    @Test func aThreadCarriesOnlyWhatIsNew() async throws {
        let server = Threads(["a", "b", nil, "c", "d"])
        let link = try EngineServiceLink(ProviderConfig(model: "claude-opus-5-6", apiKey: "k", service: .anthropic), transport: server)
        #expect(!link.branches)
        #expect(try await ask(link, after: nil) == "a")
        #expect(try await ask(link, after: "a") == "b")
        #expect(try await ask(link, after: "b") == nil, "lost, so the session is sent again")
        #expect(try await ask(link, after: nil) == "c")
        #expect(try await ask(link, after: "c") == "d")
        #expect(server.bodies.map { ($0["thread"] as? [String: String])?["type"] } == ["create", "continue", "continue", "create", "continue"])
        #expect(server.bodies.map { ($0["messages"] as? [Any])?.count } == [9, 1, 1, 9, 1])
    }

    @Test func aServiceThatKeepsNoThreadIsAskedWithout() async throws {
        // Refused at the start, and then the same request goes out as a plain one.
        let server = Threads([nil, "a"])
        let link = try EngineServiceLink(ProviderConfig(model: "claude-opus-5-6", apiKey: "k", service: .anthropic), transport: server)
        #expect(try await ask(link, after: nil) == "")
        #expect(server.bodies.map { $0["thread"] == nil } == [false, true])
        // Lost again right after a new one.
        let short = Threads(["a", nil, "b", nil, "c"])
        let other = try EngineServiceLink(ProviderConfig(model: "claude-opus-5-6", apiKey: "k", service: .anthropic), transport: short)
        for previous in [nil, "a", nil, "b", nil] { _ = try await ask(other, after: previous) }
        #expect(short.bodies.last?["thread"] == nil)
    }

    @Test func aLocalModelIsShownOnlyTheLastPictures() {
        func pictures(_ limit: Int?) -> Int {
            body().turns(earlierPictures: limit).flatMap(\.parts).filter { if case .picture = $0 { true } else { false } }.count
        }
        #expect(pictures(nil) == 5)
        #expect(pictures(2) == 3)
        #expect(body().turns(earlierPictures: 2).count == 9)
    }

    /// There a pixel is a thousandth, so a model that counts in thousandths names the right place.
    @Test func aScreenInThousandthsStandsInTheTopLeftOfASquare() throws {
        let red = CIImage(color: .red).cropped(to: CGRect(x: 0, y: 0, width: 1600, height: 900))
        let scene = try #require(EngineScene(red, context: CIContext(), grid: .thousandths))
        #expect(scene.size == CGSize(width: 1000, height: 563) || scene.size == CGSize(width: 1000, height: 562))
        let picture = try #require(NSBitmapImageRep(data: scene.jpeg))
        #expect(picture.pixelsWide == 1000 && picture.pixelsHigh == 1000)
        #expect(try #require(picture.colorAt(x: 500, y: 300)).redComponent > 0.8)
        #expect(try #require(picture.colorAt(x: 500, y: 800)).redComponent < 0.2)
        let plain = try #require(EngineScene(red, context: CIContext()))
        #expect(plain.size == CGSize(width: 1280, height: 720))
    }

    private nonisolated static let real = ProcessInfo.processInfo.environment["OVC_LIVE_PICTURE"]

    @MainActor private final class Counts: EngineTraceSink {
        let isOn = true
        func record(_ kind: String, _ fields: [String: String]) { if kind == "usage" { print("REAL", kind, fields.sorted { $0.key < $1.key }) } }
        func picture(_ jpeg: Data) -> String { "" }
    }

    /// A real server with the real instructions and a picture of a screen. It prints the commands and sends no input.
    @Test(.enabled(if: real != nil)) func aRealServer() async throws {
        let env = ProcessInfo.processInfo.environment
        let id = env["OVC_LIVE_SERVICE"] ?? "ollama", model = env["OVC_LIVE_MODEL"] ?? ""
        let own = env["OVC_LIVE_URL"].map { [id: ServiceSettings(protocol: env["OVC_LIVE_PROTOCOL"].flatMap(ModelProtocol.init(rawValue:)), baseURL: $0)] } ?? [:]
        let service = try #require(ModelService.find(id, in: own))
        let effort = env["OVC_LIVE_EFFORT"].flatMap(ReasoningEffort.init(rawValue:)) ?? ModelChoice.standardEffort(for: model, of: service)
        let link = try EngineProvider(ProviderConfig(model: model, apiKey: env["OVC_LIVE_KEY"], effort: effort, service: service)).open()
        let file = try #require(Self.real)
        let screen = try #require(CIImage(contentsOf: URL(fileURLWithPath: file)))
        let grid = env["OVC_LIVE_GRID"].flatMap(PictureGrid.init(rawValue:)) ?? .pixels
        let scene = try #require(EngineScene(screen, context: CIContext(), grid: grid))
        let picture = scene.jpeg
        var context = EngineDesktopRequest.Context(request: env["OVC_LIVE_TASK"] ?? "Open the Apple menu", task: nil, prior: [], results: [], notes: [],
                                                   width: Int(scene.size.width), height: Int(scene.size.height))
        context.languages = ["English"]
        let request = EngineDesktopRequest(context: context, overview: picture, options: .init(model: model, effort: effort.rawValue))
        await link.serve(onUnread: { print("REAL unread", $0) }, onClose: { print("REAL closed", $0) })
        let counts = Counts()
        EngineTrace.sink = counts
        var name = ""
        let start = ContinuousClock.now
        for try await output in try await link.request(request) {
            print("REAL", start.duration(to: .now), output)
            if case .completed(let id) = output { name = id }
        }
        // Where the service keeps the session, a second request carries only the picture.
        if !name.isEmpty {
            var options = request.options
            (options.previous, options.round) = (name, 1)
            for try await output in try await link.request(EngineDesktopRequest(context: context, overview: picture, options: options)) {
                print("REAL next", start.duration(to: .now), output)
            }
        }
        try await Task.sleep(for: .milliseconds(200))
        withExtendedLifetime(counts) {}
    }
}
