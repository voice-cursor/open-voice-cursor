import Foundation

/// Moves whole JSON messages to and from a coding agent. Blocking, and used by one thread at a time.
protocol Wire: AnyObject {
    func send(_ text: String) throws
    func receive() throws -> String
}

/// Requests and answers over a wire. Requests the other side makes, such as for an approval, are kept and never answered.
final class RPC {
    private let wire: any Wire
    private var last = 0
    private var asked: [JSON] = []

    init(_ wire: any Wire) { self.wire = wire }

    @discardableResult func call(_ method: String, _ parameters: [String: Any] = [:]) throws -> JSON {
        last += 1
        try write(["id": last, "method": method, "params": parameters])
        while true {
            let message = JSON(text: try wire.receive())
            if message["method"].string != nil {
                if !message["id"].isMissing { asked.append(message) }
            } else if message["id"].number == Double(last) {
                guard message["error"].isMissing else { throw AgentFailure(AgentText.clean(message["error"]["message"].string ?? "\(method) failed.", limit: 200)) }
                return message["result"]
            }
        }
    }

    func notify(_ method: String) throws { try write(["method": method]) }

    /// The first request of the other side that fits, now or as soon as it comes. Nil when none does in time.
    func request(where fits: (JSON) -> Bool) -> JSON? {
        if let found = asked.first(where: fits) { return found }
        while let text = try? wire.receive() {
            let message = JSON(text: text)
            if message["method"].string != nil, !message["id"].isMissing, fits(message) { return message }
        }
        return nil
    }

    private func write(_ message: [String: Any]) throws {
        let data = try JSONSerialization.data(withJSONObject: message.merging(["jsonrpc": "2.0"]) { old, _ in old })
        try wire.send(String(decoding: data, as: UTF8.self))
    }

    static let client = ["name": "open-voice-cursor", "version": "1"]
}

extension DispatchQueue {
    /// Runs blocking work here, so that it never holds up an actor.
    func run<Result: Sendable>(_ work: @escaping @Sendable () throws -> Result) async throws -> Result {
        try await withCheckedThrowingContinuation { done in async { done.resume(with: Swift.Result(catching: work)) } }
    }
}
