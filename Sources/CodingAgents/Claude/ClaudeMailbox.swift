import Foundation

/// The one `claude mcp serve` of a live session. Only its SendMessage tool is ever called. It is kept between messages:
/// starting it takes most of the time that sending one does.
final class ClaudeMailbox: @unchecked Sendable {
    /// Guards everything below.
    private let queue = DispatchQueue(label: "claude-mailbox", qos: .userInitiated)
    private var open: (wire: ProcessWire, rpc: RPC)?

    /// Nil when the message was taken, else why not.
    func send(_ text: String, to address: String, program: URL, environment: [String: String]) async throws -> String? {
        try await queue.run { [self] in
            let rpc = try connect(program, environment)
            do {
                let answer = try rpc.call("tools/call", ["name": "SendMessage", "arguments": [
                    "to": "uds:\(address)", "summary": "Message from the user", "message": text]])
                return Self.refusal(in: answer)
            } catch {
                open = nil
                throw error
            }
        }
    }

    func close() { queue.async { [self] in open = nil } }

    private func connect(_ program: URL, _ environment: [String: String]) throws -> RPC {
        if let open, open.wire.isRunning { return open.rpc }
        let wire = try ProcessWire(program, ["mcp", "serve"], environment: environment, seconds: 15), rpc = RPC(wire)
        try rpc.call("initialize", ["protocolVersion": "2025-06-18", "capabilities": [String: String](), "clientInfo": RPC.client])
        try rpc.notify("notifications/initialized")
        open = (wire, rpc)
        return rpc
    }

    static func refusal(in answer: JSON) -> String? {
        let text = answer["content"].array.compactMap { $0["text"].string }.joined(), receipt = JSON(text: text)
        if receipt["success"].isTrue { return nil }
        return AgentText.clean(receipt["message"].string ?? (text.isEmpty ? "Claude Code gave no receipt" : text), limit: 200)
    }
}
