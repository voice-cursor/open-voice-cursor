import Foundation
import Testing
@testable import CodingAgents

struct OrcaTests {
    private func agent(_ row: String) -> AgentSession? { Orca.session(JSON(text: row)) }

    @Test func readsWhatOrcaLists() throws {
        let chat = try #require(agent(#"{"orcaSessionId":"e726","kind":"chat","agent":"codex","state":"done","worktreeId":"r1::/w/app","workspace":"main","repo":"App","title":"Fix it","updatedAt":2000}"#))
        #expect(chat.status == .idle && chat.folder == "/w/app" && chat.place == "Codex chat in Orca" && chat.updated == Date(timeIntervalSince1970: 2))
        let terminal = try #require(agent(#"{"paneKey":"p1","kind":"terminal","agent":"gemini","state":"blocked","worktreeId":"folder:1","workspace":"Notes"}"#))
        #expect(terminal.status == .waitingForUser && terminal.folder == "Notes" && terminal.title == "Notes" && terminal.place == "Gemini terminal in Orca")
        #expect(AgentRules.refusal(for: chat) == nil)
        #expect(AgentRules.refusal(for: terminal) != nil && AgentRules.stopRefusal(for: chat) != nil)
        #expect(agent(#"{"orcaSessionId":"a","state":"new"}"#)?.status == .unknown)
        #expect(throws: AgentFailure("No such agent")) { try Orca.result(JSON(text: #"{"ok":false,"error":{"message":"No such agent"}}"#)) }
    }

    @Test func readsAConversation() {
        let reading = JSON(text: #"""
            {"entries":[{"kind":"message","role":"user","text":"Fix it"},{"kind":"message","role":"assistant","text":"Done.","tools":[{"name":"Bash","state":"completed"}]},
            {"kind":"error","text":"No credit"},{"kind":"question","pending":true,"text":"Which one?"}]}
            """#)
        #expect(Orca.entries(reading) == [.init(speaker: .user, text: "Fix it"), .init(speaker: .agent, text: "Done."), .init(speaker: .action, text: "Bash (completed)"),
                                          .init(speaker: .status, text: "No credit"), .init(speaker: .question, text: "Which one?")])
    }

    @Test func theModelSeesAnAgentOnce() {
        var chat = session(.orca, "e726", host: .orca(agent: "Codex", isChat: true)), terminal = chat
        terminal.host = .orca(agent: "Codex", isChat: false)
        #expect(AgentRules.onlyInOrca([chat, terminal], beside: []) == [chat])
        #expect(AgentRules.onlyInOrca([chat], beside: [session(host: .program("Orca"))]).isEmpty)
        chat.title = "Another"
        #expect(AgentRules.onlyInOrca([chat], beside: [session(host: .program("Orca"))]) == [chat])
    }

    @Test func namesAnEarlierClaudeConversation() throws {
        let start = [JSON(text: #"{"type":"user","cwd":"/w","entrypoint":"cli","message":{"content":"Fix the login"}}"#)]
        let end = [JSON(text: #"{"type":"ai-title","aiTitle":"Old"}"#), JSON(text: #"{"type":"ai-title","aiTitle":"Login fix"}"#)]
        let named = try #require(ClaudeCode.closed("a", start: start, end: end, updated: Date()))
        #expect(named.title == "Login fix" && named.folder == "/w" && named.status == .closed && named.host == .nowhere)
        #expect(ClaudeCode.closed("a", start: start, end: [], updated: Date())?.title == "Fix the login")
        #expect(ClaudeCode.closed("a", start: [], end: [], updated: Date()) == nil, "nothing was said")
        #expect(ClaudeCode.closed("a", start: [JSON(text: #"{"entrypoint":"sdk-cli"}"#)] + start, end: end, updated: Date()) == nil)
    }
}
