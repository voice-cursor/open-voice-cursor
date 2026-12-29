import CodingAgents
import Foundation
import LiveExecution
import Providers
import Testing
@testable import LiveEngine

private actor FakeDesk: AgentDesk {
    private(set) var asked: [String] = []
    private var held: CheckedContinuation<Void, Never>?
    private let holds: Bool

    init(holds: Bool = false) { self.holds = holds }

    private func answer(_ asked: String) async -> String {
        self.asked.append(asked)
        if holds { await withCheckedContinuation { held = $0 } }
        return "done \(self.asked.count)"
    }
    func release() { held?.resume() }
    var isHolding: Bool { held != nil }

    private(set) var computers: [String] = []
    func use(_ computers: [String]) { self.computers = computers }
    func list() async -> String { await answer("list") }
    func read(_ refs: [String]) async -> String { await answer("read \(refs.joined(separator: " "))") }
    func send(_ text: String, to ref: String) async -> String { await answer("send \(ref) \(text)") }
    func start(_ app: AgentApp, task: String, folder: String?) async -> String { await answer("start \(app) \(task) \(folder ?? "-")") }
    func stop(_ ref: String) async -> String { await answer("stop \(ref)") }
    func close() {}
}

struct EngineAgentsTests {
    private func desktop(_ desk: FakeDesk, isOn: Bool = true) -> EngineDesktop {
        var settings = EngineSettings(model: "gpt-6.1-terra", effort: "low")
        settings.codingAgents = isOn
        settings.agentComputers = ["devbox"]
        return EngineDesktop(provider: EngineProvider(ProviderConfig(model: "gpt-6.1-terra", apiKey: "test")), window: EngineWindow(), settings: settings, agents: desk)
    }

    @Test func theModelReadsWhatBecameOfEachCommand() async throws {
        let desk = FakeDesk(), desktop = desktop(desk)
        for command: DesktopStep.Agent in [.list, .send(ref: "codex:1", words: "go on"), .start(app: "claude", task: "Fix it", folder: nil), .start(app: "gemini", task: "x", folder: nil)] {
            try await desktop.consult(command, line: DesktopStep.agent(command).line)
        }
        #expect(await desk.computers == ["devbox"])
        #expect(await desk.asked == ["list", "send codex:1 go on", "start claude Fix it -"])
        #expect(desktop.receipts == [#"["agents"]: done 1"#, #"["agentSend","codex:1","go on"]: done 2"#, #"["agentStart","claude","Fix it"]: done 3"#,
                                     #"["agentStart","gemini","x"]: not done: the agents are codex and claude"#])
    }

    @Test func nothingIsReadOrSentWhileItIsOff() async throws {
        let desk = FakeDesk(), desktop = desktop(desk, isOn: false)
        try await desktop.consult(.list, line: "x")
        #expect(await desk.asked.isEmpty)
        #expect(desktop.receipts.last?.contains("not turned on") == true)
    }

    /// Esc frees the user at once. The message is on its way, and the model learns what became of it.
    @Test func aMessageOnItsWayIsNotCutOffAndIsReported() async throws {
        let desk = FakeDesk(holds: true), desktop = desktop(desk)
        let waiting = Task { try await desktop.consult(.send(ref: "codex:1", words: "go"), line: "send") }
        while await !desk.isHolding { await Task.yield() }
        waiting.cancel()
        await #expect(throws: CancellationError.self) { try await waiting.value }
        #expect(desktop.receipts == ["send under way"])
        await desk.release()
        while desktop.receipts.count < 2 { await Task.yield() }
        #expect(desktop.receipts == ["send under way", "send: done 1"])
    }

    @Test func theCommandsAreOnlyTaughtWhenTheyAreOn() {
        var settings = EngineSettings(model: "m", effort: "low")
        #expect(!EngineInstructions.text(settings).contains("agentSend"))
        #expect(!EngineInstructions.text(settings).contains("{agents}"))
        settings.codingAgents = true
        #expect(EngineInstructions.text(settings).contains("do not wait for the answer.\nA task ends with one of"))
        settings.agentComputers = ["devbox"]
        #expect(EngineInstructions.text(settings).contains("such as devbox:~/project, also to start a session in it.\nA task ends with one of"))
    }
}
