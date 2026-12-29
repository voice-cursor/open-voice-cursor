import Foundation
import Testing
@testable import CodingAgents

/// Answers in the order it was told to.
private final class FakeWire: Wire {
    var answers: [String]
    private(set) var sent: [JSON] = []
    init(_ answers: [String]) { self.answers = answers }
    func send(_ text: String) { sent.append(JSON(text: text)) }
    func receive() throws -> String {
        guard !answers.isEmpty else { throw AgentFailure.timedOut }
        return answers.removeFirst()
    }
}

struct CodexTests {
    @Test func readsAThread() throws {
        let thread = JSON(text: #"{"id":"t1","name":"","preview":"Fix it","cwd":"/w","createdAt":10,"updatedAt":20}"#)
        let session = try #require(CodexThread.session(thread, status: .idle, host: .service))
        #expect(session.title == "Fix it" && session.folder == "/w" && session.updated == Date(timeIntervalSince1970: 20))
        #expect(CodexThread.session(JSON(text: #"{"id":"t2","parentThreadId":"t1"}"#), status: .idle, host: .service) == nil, "a helper of another session")
        #expect(CodexThread.status(JSON(text: #"{"type":"active","activeFlags":["waitingOnApproval"]}"#)) == .waitingForApproval)
        #expect(CodexThread.status(JSON(text: #"{"type":"active","activeFlags":[]}"#)) == .working)
        #expect(CodexThread.status(JSON(text: #"{"type":"new"}"#)) == .unknown)
    }

    private let turn = JSON(text: #"""
        {"status":"failed","startedAt":100,"error":{"message":"No credit"},"items":[
        {"type":"userMessage","content":[{"type":"text","text":"Fix it"}]},{"type":"commandExecution","command":"ls","status":"completed"},
        {"type":"fileChange","changes":[{"path":"a.swift"}]},{"type":"reasoning"},{"type":"agentMessage","text":"Done."}]}
        """#)

    @Test func readsATurn() {
        #expect(CodexThread.entries(turn) == [
            .init(speaker: .user, text: "Fix it"), .init(speaker: .action, text: "Command ls (completed)"), .init(speaker: .action, text: "Changed files: a.swift"),
            .init(speaker: .agent, text: "Done."), .init(speaker: .status, text: "This turn failed. No credit")])
        #expect(CodexThread.carries("Fix it", since: 100, turn))
        #expect(!CodexThread.carries("Fix it", since: 101, turn), "the same words, said before")
        #expect(!CodexThread.carries("Fix", since: 100, turn))
    }

    @Test func knowsWorkThatGoesOnInAnotherProgram() {
        func turn(_ rest: String) -> JSON { JSON(text: #"{"startedAt":100,"items":[],"# + rest + "}") }
        #expect(CodexThread.isUnderWay(turn(#""status":"inProgress""#), holderStarted: nil))
        let open = turn(#""status":"interrupted","completedAt":null"#)
        #expect(CodexThread.isUnderWay(open, holderStarted: 90))
        #expect(!CodexThread.isUnderWay(open, holderStarted: 200), "cut off when an earlier program quit")
        #expect(CodexThread.entries(open).isEmpty)
        #expect(!CodexThread.isUnderWay(turn(#""status":"interrupted","completedAt":110"#), holderStarted: 90), "the user stopped it")
        #expect(!CodexThread.isUnderWay(turn(#""status":"completed","completedAt":110"#), holderStarted: 90))
    }

    @Test func findsWhoHasASessionOpen() {
        let listing = "p21612\nf37\nn/h/thread-writer-locks/t1.lock\np45855\nf33\nn/h/thread-writer-locks/t2.lock\nn/h/thread-writer-locks/.tmp.lock\n"
        #expect(CodexThread.holders(listing) == ["t1": 21_612, "t2": 45_855])
        #expect(ProcessOwner.appName(inPath: "/Applications/Orca.app/Contents/Helper.app/x") == "Orca")
        #expect(ProcessOwner.appName(inPath: "/usr/local/bin/codex") == nil)
    }

    @Test func passesOverWhatIsNotTheAnswerAndNeverAnswersAQuestion() throws {
        let wire = FakeWire([#"{"method":"turn/started","params":{}}"#, #"{"id":0,"method":"item/commandExecution/requestApproval","params":{"threadId":"t1"}}"#,
                             #"{"id":1,"result":{"ok":true}}"#, #"{"id":2,"error":{"message":"No such thread"}}"#])
        let rpc = RPC(wire)
        #expect(try rpc.call("thread/resume")["ok"].isTrue)
        #expect(throws: AgentFailure("No such thread")) { try rpc.call("turn/start") }
        #expect(rpc.request { $0["params"]["threadId"].string == "t1" } != nil)
        #expect(rpc.request { $0["params"]["threadId"].string == "t2" } == nil)
        #expect(wire.sent.count == 2)
    }

    @Test func framesAreMaskedAndSized() {
        for (count, head) in [(5, 6), (200, 8), (70_000, 14)] {
            let content = Data((0..<count).map { UInt8($0 % 251) }), frame = [UInt8](SocketWire.frame(0x1, content))
            #expect(frame.count == count + head && frame[0] == 0x81 && frame[1] & 0x80 != 0)
            let mask = frame[(head - 4)..<head]
            #expect(frame[head...].enumerated().allSatisfy { $0.element ^ mask[mask.startIndex + $0.offset % 4] == content[$0.offset] })
        }
    }
}
