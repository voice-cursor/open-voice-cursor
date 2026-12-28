import Foundation
import XCTest
@testable import Providers

final class FakeTransport: HTTPTransport, @unchecked Sendable {
    let status: Int
    let headers: [String: String]
    let chunks: [Data]
    let failure: Error?
    let openError: Error?
    let hang: Bool
    private let lock = NSLock()
    private var recorded: [URLRequest] = []

    init(status: Int = 200, headers: [String: String] = [:], chunks: [String] = [], failure: Error? = nil,
         openError: Error? = nil, hang: Bool = false) {
        self.status = status
        self.headers = headers
        self.chunks = chunks.map { Data($0.utf8) }
        self.failure = failure
        self.openError = openError
        self.hang = hang
    }

    convenience init(json: String, status: Int = 200, headers: [String: String] = [:]) {
        // Split the body in odd places to prove nothing depends on chunk boundaries.
        let mid = json.index(json.startIndex, offsetBy: json.count / 3)
        self.init(status: status, headers: headers, chunks: [String(json[..<mid]), String(json[mid...])])
    }

    var requests: [URLRequest] { lock.lock(); defer { lock.unlock() }; return recorded }

    func open(_ request: URLRequest) async throws -> (HTTPHead, AsyncThrowingStream<Data, Error>) {
        lock.withLock { recorded.append(request) }
        if let openError { throw openError }
        let (chunks, failure, hang) = (self.chunks, self.failure, self.hang)
        let stream = AsyncThrowingStream<Data, Error> { continuation in
            let task = Task {
                for chunk in chunks {
                    if Task.isCancelled { break }
                    continuation.yield(chunk)
                    await Task.yield()
                }
                if hang {
                    while !Task.isCancelled { try? await Task.sleep(nanoseconds: 5_000_000) }
                    continuation.finish(throwing: URLError(.cancelled))
                    return
                }
                if let failure { continuation.finish(throwing: failure) } else { continuation.finish() }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
        return (HTTPHead(status: status, headers: headers), stream)
    }
}

func sampleRequest() -> CheckRequest {
    CheckRequest(text: "Click the square. 8 x 6 pixels.", picture: Data([0xFF, 0xD8, 0xFF, 0xE0]))
}

func collect(_ stream: ModelStream) async -> ([ModelEvent], ProviderError?) {
    var events: [ModelEvent] = []
    do {
        for try await event in stream.events { events.append(event) }
        return (events, nil)
    } catch {
        return (events, error as? ProviderError ?? ProviderError.from(error))
    }
}

func jsonBody(_ request: URLRequest?) -> [String: Any] {
    guard let data = request?.httpBody, let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
    return object
}

func sse(_ type: String, _ fields: String = "") -> String {
    let extra = fields.isEmpty ? "" : "," + fields
    return "event: \(type)\ndata: {\"type\":\"\(type)\"\(extra)}\n\n"
}

let fakeKey = "sk-test-0123456789-secret"
