import Foundation
import Testing
@testable import CodingAgents

struct ClaudeCodeTests {
    private func session(_ row: String, _ registration: String = "{}") -> AgentSession? {
        ClaudeCode.session(JSON(text: row), registration: JSON(text: registration), updated: nil)
    }

    @Test func readsWhatClaudeListsAndRegisters() throws {
        let open = try #require(session(#"{"sessionId":"e1e3ca41-7730","pid":12,"cwd":"/w","name":"api","status":"busy","kind":"interactive","startedAt":1798514686360}"#,
                                        #"{"messagingSocketPath":"/run/12.sock","entrypoint":"cli"}"#))
        #expect(open.status == .working && open.host == .terminal && open.mailbox == "/run/12.sock" && open.title == "api")
        #expect(open.started.timeIntervalSince1970 == 1_798_514_686.36)
        #expect(session(#"{"sessionId":"a","status":"idle"}"#, #"{"entrypoint":"claude-desktop"}"#)?.host == .claudeApp)
        #expect(session(#"{"sessionId":"a","kind":"background"}"#)?.host == .background)
        #expect(session(#"{"sessionId":"a","status":"idle"}"#, #"{"spare":true}"#) == nil, "takes a message and never runs it")
    }

    @Test func aReasonItDoesNotKnowIsNotTakenForAQuestion() {
        #expect(session(#"{"sessionId":"a","status":"waiting","waitingFor":"permission prompt"}"#)?.status == .waitingForApproval)
        #expect(session(#"{"sessionId":"a","status":"waiting","waitingFor":"user input"}"#)?.status == .waitingForAnswer)
        #expect(session(#"{"sessionId":"a","status":"waiting","waitingFor":"something new"}"#)?.status == .unknown)
    }

    private let record = [
        #"{"type":"user","message":{"content":"Fix it"}}"#,
        #"{"type":"user","isMeta":true,"message":{"content":"a notice"}}"#,
        #"{"type":"assistant","isSidechain":true,"message":{"content":[{"type":"text","text":"a helper"}]}}"#,
        #"{"type":"assistant","message":{"content":[{"type":"text","text":" "},{"type":"tool_use","name":"Bash","input":{"command":"ls"}},{"type":"text","text":"Done."}]}}"#,
        #"{"type":"user","message":{"content":[{"type":"tool_result","content":"files"}]}}"#,
        #"{"type":"user","isMeta":true,"origin":{"kind":"peer","body":"Run the tests"},"message":{"content":"Another session sent: Run the tests"}}"#,
    ]

    @Test func tellsWhatWasSaidFromWhatIsOnlyWrittenDown() {
        #expect(ClaudeRecord.entries(record.map { JSON(text: $0) }) == [
            .init(speaker: .user, text: "Fix it"), .init(speaker: .action, text: "Bash ls"), .init(speaker: .agent, text: "Done."), .init(speaker: .user, text: "Run the tests")])
    }

    @Test func onlyTheRecordShowsThatAMessageArrived() {
        let queued = JSON(text: #"{"type":"queue-operation","operation":"enqueue","content":"<message>Run the tests</message>"}"#)
        let quoted = JSON(text: #"{"type":"assistant","message":{"content":[{"type":"text","text":"Run the tests"}]}}"#)
        #expect(ClaudeRecord.delivery(of: "Run the tests", in: [quoted]) == nil)
        #expect(ClaudeRecord.delivery(of: "Run the tests", in: [quoted, queued]) == .queued)
        #expect(ClaudeRecord.delivery(of: "Run the tests", in: [queued, JSON(text: record[5])]) == .arrived)
    }

    @Test func readsTheReceipt() {
        func answer(_ text: String) -> JSON { JSON(["content": [["type": "text", "text": text]]]) }
        #expect(ClaudeMailbox.refusal(in: answer(#"{"success":true,"message":"in the inbox"}"#)) == nil)
        #expect(ClaudeMailbox.refusal(in: answer(#"{"success":false,"message":"Failed to send."}"#)) == "Failed to send.")
        #expect(ClaudeMailbox.refusal(in: JSON(nil)) == "Claude Code gave no receipt")
    }

    /// A stand-in for `claude mcp serve` that counts what it was asked.
    @Test func keepsOneServerForAllMessages() async throws {
        let program = FileManager.default.temporaryDirectory.appendingPathComponent("claude-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: program) }
        try #"""
            #!/bin/sh
            count=0
            while read -r line; do
              case "$line" in *notifications*) continue;; esac
              count=$((count + 1))
              echo "{\"id\":$count,\"result\":{\"content\":[{\"text\":\"message $count\"}]}}"
            done
            """#.write(to: program, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: program.path)
        let mailbox = ClaudeMailbox()
        for expected in ["message 2", "message 3"] {
            #expect(try await mailbox.send("x", to: "/s", program: program, environment: ["PATH": "/bin"]) == expected)
        }
        mailbox.close()
        #expect(try await mailbox.send("x", to: "/s", program: program, environment: ["PATH": "/bin"]) == "message 2")
    }

    @Test func fillsInANewPageAndReadsAStartedID() {
        #expect(ClaudeCode.newPage("Fix it & test", folder: URL(fileURLWithPath: "/w"))?.absoluteString == "claude://code/new?q=Fix%20it%20%26%20test&folder=/w")
        #expect(ClaudeCode.startedID(in: "backgrounded · 1a2b3c4d · Fix it\n") == "1a2b3c4d")
        #expect(ClaudeCode.startedID(in: "error") == nil)
    }
}
