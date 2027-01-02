import Foundation
import Testing
@testable import CodingAgents

struct AgentChangesTests {
    private func look(_ states: [(String, AgentSummary.State)], app: AgentApp = .codex) -> [AgentApp: AgentListing] {
        [app: AgentListing(states.map { AgentSummary(id: "\(app.rawValue):\($0)", app: app, title: $0, folder: "", place: "", state: $1, updated: Date(timeIntervalSince1970: 0)) })]
    }

    @Test func tellsWhenWorkEndsOrNeedsTheUser() {
        var changes = AgentChanges()
        #expect(changes.take(look([("a", .working), ("b", .needsApproval), ("c", .idle)])).news.isEmpty, "that was so before the first look")
        #expect(changes.isAnyWorking)
        let next = changes.take(look([("a", .idle), ("b", .working), ("c", .hasQuestion), ("d", .needsUser), ("e", .idle)]))
        #expect(Set(next.news.map { "\($0.session.title) \($0.kind)" }) == ["a ended", "c needsUser", "d needsUser"])
        #expect(next.settled == ["codex:b"])
        #expect(changes.take(look([("a", .idle), ("b", .working), ("c", .needsApproval), ("e", .idle)])) == ([], ["codex:d"]), "told once, and closed")
    }

    @Test func aStateOrAListThatCannotBeReadChangesNothing() {
        var changes = AgentChanges()
        _ = changes.take(look([("a", .working)]))
        #expect(changes.take(look([("a", .unknown)])).news.isEmpty)
        #expect(changes.take([.codex: AgentListing(problem: "No answer")]).settled.isEmpty)
        #expect(changes.take(look([("a", .idle)])).news.count == 1)
        _ = changes.take(look([("a", .working)]))
        #expect(changes.take(look([])).news.isEmpty, "the user has closed it")
    }

    @Test func aSessionInTwoListsIsToldOnce() {
        var changes = AgentChanges(), listing = look([("a", .working)], app: .orca)
        _ = changes.take(listing)
        listing = look([("a", .idle)], app: .orca)
        listing[.orca]?.sessions[0].isTwin = true
        #expect(changes.take(listing).news.isEmpty)
        let chat = session(.orca, "e1", host: .orca(agent: "Codex", isChat: true))
        #expect(!AgentRules.isTwin(chat, beside: []) && AgentRules.isTwin(chat, beside: [session(host: .program("Orca"))]))
        #expect(AgentRules.isTwin(session(.orca, "e2", host: .orca(agent: "Claude Code", isChat: false)), beside: []))
        #expect(!AgentRules.isTwin(session(.orca, "e3", host: .orca(agent: "Gemini", isChat: false)), beside: []))
    }

    @Test func knowsHowWorkEnded() {
        #expect(CodexThread.ending(JSON(text: #"{"status":"interrupted","completedAt":5}"#)) == .interrupted)
        #expect(CodexThread.ending(JSON(text: #"{"status":"completed"}"#)) == nil)
        let stopped = JSON(text: #"{"type":"user","message":{"content":[{"type":"text","text":"[Request interrupted by user for tool use]"}]}}"#)
        let failed = JSON(text: #"{"type":"assistant","isApiErrorMessage":true,"message":{"content":[]}}"#)
        #expect(ClaudeRecord.ending([failed, stopped, JSON(text: #"{"type":"system"}"#)]) == .interrupted)
        #expect(ClaudeRecord.ending([stopped, failed]) == .failed)
        #expect(ClaudeRecord.ending([JSON(text: #"{"type":"assistant","message":{}}"#)]) == nil)
    }
}
