import Foundation

/// Status line and headers of an HTTP response. Header names are lowercased.
public struct HTTPHead: Sendable, Equatable {
    public let status: Int
    public let headers: [String: String]

    public init(status: Int, headers: [String: String] = [:]) {
        self.status = status
        self.headers = Dictionary(headers.map { ($0.key.lowercased(), $0.value) }, uniquingKeysWith: { a, _ in a })
    }
}

/// Sends one request and streams the body in arbitrary chunks. Replaceable in tests.
public protocol HTTPTransport: Sendable {
    func open(_ request: URLRequest) async throws -> (HTTPHead, AsyncThrowingStream<Data, Error>)
}

/// `URLSession` transport: ephemeral, no cache, no cookies, and every redirect refused so a request
/// (and its key) can never be forwarded to another origin. A server in the user's own network is asked without the proxy of the
/// system settings, which may not make an exception for it.
public final class URLSessionTransport: HTTPTransport, @unchecked Sendable {
    private let session: URLSession
    private let localSession: URLSession

    /// One process-wide transport, so checking the model again reuses its open TLS / HTTP/2 connection.
    public static let shared = URLSessionTransport()

    public init(timeout: TimeInterval = 60) {
        session = Self.session(timeout: timeout, isDirect: false)
        localSession = Self.session(timeout: timeout, isDirect: true)
    }

    private static func session(timeout: TimeInterval, isDirect: Bool) -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        if isDirect { configuration.connectionProxyDictionary = [:] }
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = max(timeout * 4, 120)
        configuration.waitsForConnectivity = false
        configuration.httpMaximumConnectionsPerHost = 4
        return URLSession(configuration: configuration, delegate: RedirectBlocker(), delegateQueue: nil)
    }

    deinit {
        session.finishTasksAndInvalidate()
        localSession.finishTasksAndInvalidate()
    }

    public func open(_ request: URLRequest) async throws -> (HTTPHead, AsyncThrowingStream<Data, Error>) {
        let session = ModelService.isLocal(request.url?.host ?? "") ? localSession : session
        let bytes: URLSession.AsyncBytes, response: URLResponse
        do {
            (bytes, response) = try await session.bytes(for: request)
        } catch let error as URLError where error.code == .networkConnectionLost {
            // A pooled connection can die unnoticed while idle. Nothing was answered, so one retry is safe.
            (bytes, response) = try await session.bytes(for: request)
        }
        guard let http = response as? HTTPURLResponse else {
            throw ProviderError.invalidResponse("The server did not answer with HTTP.")
        }
        var headers: [String: String] = [:]
        for (key, value) in http.allHeaderFields {
            if let k = key as? String, let v = value as? String { headers[k.lowercased()] = v }
        }
        let body = AsyncThrowingStream<Data, Error> { continuation in
            let task = Task {
                var chunk = Data()
                chunk.reserveCapacity(4096)
                do {
                    for try await byte in bytes {
                        chunk.append(byte)
                        if byte == 0x0A || chunk.count >= 16_384 {
                            continuation.yield(chunk)
                            chunk = Data()
                        }
                    }
                    if !chunk.isEmpty { continuation.yield(chunk) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
        return (HTTPHead(status: http.statusCode, headers: headers), body)
    }
}

/// Refuses every redirect, so a key or a picture never reaches another origin.
package final class RedirectBlocker: NSObject, URLSessionTaskDelegate {
    package func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                            newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

/// Collects a whole response body with a size cap.
func collectBody(_ body: AsyncThrowingStream<Data, Error>, limit: Int) async throws -> Data {
    var data = Data()
    for try await chunk in body {
        data.append(chunk)
        guard data.count <= limit else { throw ProviderError.invalidResponse("The response was too large.") }
    }
    try Task.checkCancellation()
    return data
}

/// Opens a request, maps a non-success status to `ProviderError`, and returns the body stream.
func openChecked(_ transport: any HTTPTransport, _ request: URLRequest) async throws -> AsyncThrowingStream<Data, Error> {
    let (head, body) = try await transport.open(request)
    guard head.status == 200 else {
        let data = (try? await collectBody(body, limit: 65_536)) ?? Data()
        throw ProviderError.from(status: head.status, headers: head.headers, body: data)
    }
    return body
}

/// Builds a JSON POST request that asks for a stream. The client adds the key.
func jsonRequest(_ url: URL, body: [String: Any], timeout: TimeInterval = 60) throws -> URLRequest {
    var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
    request.httpMethod = "POST"
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
    request.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
    return request
}
