import Foundation
import Providers

/// The user's own access to the service that runs the model, and to the voice that reads answers aloud. A key goes nowhere but
/// into the header of the requests to its own service.
@MainActor
final class EngineProvider {
    enum Failure: Error { case unavailable, rejected, malformed }

    private static let endpoint = URL(string: "wss://api.openai.com/v1/responses")!
    private let config: ProviderConfig
    var service: ModelService { config.service }
    /// An OpenAI key, where OpenAI reads the answers.
    private let voiceKey: String?
    /// A redirect would take the key along, so none is followed.
    private let client = URLSession(configuration: .ephemeral, delegate: RedirectBlocker(), delegateQueue: nil)
    private(set) var isCurrent = true

    init(_ config: ProviderConfig, voiceKey: String? = nil) { (self.config, self.voiceKey) = (config, voiceKey) }

    nonisolated deinit {}

    /// The way to the model that suits its service.
    func open() throws -> any EngineLink {
        guard isCurrent else { throw Failure.unavailable }
        return config.service.keepsSession ? EngineDesktopSocket(try connect()) : try EngineServiceLink(config)
    }

    func connect() throws -> URLSessionWebSocketTask {
        guard isCurrent else { throw Failure.unavailable }
        var request = URLRequest(url: Self.endpoint, timeoutInterval: 20)
        request.setValue("Bearer " + (config.apiKey ?? ""), forHTTPHeaderField: "Authorization")
        let socket = client.webSocketTask(with: request)
        socket.maximumMessageSize = 8_388_608
        socket.resume()
        Self.keepOpen(socket)
        return socket
    }

    /// A connection nothing goes over is closed after a minute or two, and the next request would wait for a new one.
    private static func keepOpen(_ socket: URLSessionWebSocketTask) {
        Task { [weak socket] in
            while true {
                try? await Task.sleep(for: .seconds(20))
                guard let socket, socket.state == .running else { return }
                socket.sendPing { _ in }
            }
        }
    }

    /// The words as 24 kHz mono 16-bit speech, in pieces of a tenth of a second.
    func speech(_ text: String) -> AsyncThrowingStream<Data, Error> {
        let client = client, request = Self.speechRequest(text, key: voiceKey ?? "")
        return AsyncThrowingStream { continuation in
            let load = Task.detached {
                do {
                    let (bytes, response) = try await client.bytes(for: request)
                    guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Failure.rejected }
                    var piece = Data()
                    for try await byte in bytes {
                        piece.append(byte)
                        guard piece.count == 4_800 else { continue }
                        continuation.yield(piece)
                        piece = Data()
                    }
                    if piece.count >= 2 { continuation.yield(piece.prefix(piece.count / 2 * 2)) }
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in load.cancel() }
        }
    }

    /// At most the first 2,000 characters are spoken; all of them are on the screen.
    static func speechRequest(_ text: String, key: String) -> URLRequest {
        let words = String(String.UnicodeScalarView(text.unicodeScalars.prefix(2_000)))
        var request = URLRequest(url: URL(string: "https://api.openai.com/v1/audio/speech")!, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONEncoder().encode(["model": "gpt-4o-mini-tts", "voice": "alloy", "input": words, "response_format": "pcm"])
        return request
    }

    func close() {
        isCurrent = false
        client.invalidateAndCancel()
    }

    /// Opens nothing more. What is open stays open.
    func finish() {
        isCurrent = false
        client.finishTasksAndInvalidate()
    }
}
