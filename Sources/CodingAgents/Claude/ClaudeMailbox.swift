import Foundation

/// The one `claude mcp serve` of a computer during a live session. Only its SendMessage tool is ever called. It is kept between messages:
/// starting it takes most of the time that sending one does.
final class ClaudeMailbox: @unchecked Sendable {
    /// Guards everything below.
    private let queue = DispatchQueue(label: "claude-mailbox", qos: .userInitiated)
    private var open: (wire: LineWire, rpc: RPC)?

    /// Nil when the message was taken, else why not.
    func send(_ text: String, to address: String, on computer: Computer) async throws -> String? {
        try await queue.run { [self] in
            let rpc = try connect(computer)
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

    private func connect(_ computer: Computer) throws -> RPC {
        if let open, open.wire.isRunning { return open.rpc }
        let wire = LineWire(try computer.open(#"exec "$claude" mcp serve"#, seconds: 15)), rpc = RPC(wire)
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
