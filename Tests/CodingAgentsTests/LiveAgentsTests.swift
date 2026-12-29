import Foundation
import Testing
@testable import CodingAgents

/// Talks to real sessions, so it runs only when it is given the ref of one that was opened for it:
/// `OVC_LIVE_AGENT=codex:1a2b3c4d swift test --filter LiveAgentsTests`, with `@computer` after the ref for one reached over ssh.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["OVC_LIVE_AGENT"] != nil))
struct LiveAgentsTests {
    @Test func listsReadsAndSends() async throws {
        let ref = try #require(ProcessInfo.processInfo.environment["OVC_LIVE_AGENT"]), agents = CodingAgents(), clock = ContinuousClock()
        if let computer = AgentRules.computer(of: ref) { await agents.use([computer]) }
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
