import Foundation
import Testing
@testable import CodingAgents

/// Talks to real sessions, so it runs only when it is given the ref of one that was opened for it:
/// `OVC_LIVE_AGENT=codex:1a2b3c4d swift test --filter LiveAgentsTests`.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["OVC_LIVE_AGENT"] != nil))
struct LiveAgentsTests {
    @Test func listsReadsAndSends() async throws {
        let ref = try #require(ProcessInfo.processInfo.environment["OVC_LIVE_AGENT"]), agents = CodingAgents(), clock = ContinuousClock()
        func timed(_ name: String, _ work: () async -> String) async -> String {
            var answer = ""
            let took = await clock.measure { answer = await work() }
            print("\(name) (\(took.formatted(.units(allowed: [.milliseconds]))))\n\(answer)\n")
            return answer
        }
        let mine = await timed("list") { await agents.list().split(separator: "\n").filter { $0.contains(ref) }.joined() }
        #expect(mine.contains(ref))
        for word in ["mango", "papaya"] {
            let answer = await timed("send") { await agents.send("Reply with only the word \(word).", to: ref) }
            #expect(answer.contains("arrived") || answer.contains("queue") || answer.contains("taken into"))
        }
        try await Task.sleep(for: .seconds(12))
        #expect(await timed("read") { await agents.read([ref]) }.contains("agent: papaya"))
        await agents.close()
    }
}

/// Only looks, so it needs no session of its own: `OVC_LIVE_SHELF=1 swift test --filter LiveShelfTests`. It prints no titles.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["OVC_LIVE_SHELF"] != nil))
struct LiveShelfTests {
    @Test func listsWhatIsThere() async throws {
        let agents = CodingAgents(), clock = ContinuousClock()
        var open: [AgentApp: AgentListing] = [:]
        for _ in 0..<2 { print("open", await clock.measure { open = await agents.open() }) }
        for app in AgentApp.allCases {
            var past = AgentListing()
            let took = await clock.measure { past = await agents.past(app, limit: 50) }
            print(app, "open", open[app]?.sessions.map { "\($0.place), \($0.state)" } ?? [], open[app]?.problem ?? "", "earlier", past.sessions.count, past.hasMore, past.problem ?? "", took)
            #expect(Set(past.sessions.map(\.id)).count == past.sessions.count)
            guard let id = (open[app]?.sessions.first ?? past.sessions.first)?.id else { continue }
            var talk = AgentConversation()
            let read = await clock.measure { talk = await agents.conversation(id) }
            print(app, "read", talk.lines.count, "lines", talk.problem ?? "", talk.refusal != nil, talk.opensIn ?? "-", talk.command != nil, read)
            #expect(talk.problem == nil)
        }
        var text = ""
        let took = await clock.measure { text = await agents.list() }
        print("for the model", text.count, "characters", text.split(separator: "\n").count, "lines", took)
    }
}

/// Watches for a minute what changes: `OVC_LIVE_WATCH=<ref> swift test --filter LiveWatchTests`, with work under way there.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["OVC_LIVE_WATCH"] != nil))
struct LiveWatchTests {
    @Test func seesWorkEnd() async throws {
        let ref = try #require(ProcessInfo.processInfo.environment["OVC_LIVE_WATCH"]), agents = CodingAgents()
        var changes = AgentChanges(), states = [String]()
        for _ in 0..<20 {
            let listings = await agents.open(), (news, _) = changes.take(listings)
            states.append(listings.values.flatMap(\.sessions).first { $0.id.contains(ref) }.map { "\($0.state)" } ?? "-")
            if let change = news.first(where: { $0.session.id.contains(ref) }) {
                print(states, change.kind, await agents.conversation(change.session.id).lines.last?.text ?? "")
                #expect(change.kind == .ended)
                return
            }
            try await Task.sleep(for: .seconds(2))
        }
        Issue.record("Nothing was seen: \(states)")
    }
}
