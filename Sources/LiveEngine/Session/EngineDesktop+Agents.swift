import CodingAgents
import Foundation
import LiveExecution

extension EngineDesktop {
    /// Carries out a command for a coding agent. Its result is in the next message, like everything that is not input.
    /// When the user interrupts, only the waiting ends: a message half handed over is worse than one that arrived.
    internal func consult(_ command: DesktopStep.Agent, line: String) async throws {
        guard settings.codingAgents else {
            receipts.append("\(line) not done: the user has not turned on Coding Agents in Tools")
            return
        }
        let desk = agents, computers = settings.agentComputers, pending = "\(line) under way", index = receipts.count
        let wait = Wait()
        receipts.append(pending)
        Task {
            await desk.use(computers)
            let result = "\(line): \(await Self.answer(command, desk))"
            wait.isDone = true
            if !wait.isGivenUp, receipts.indices.contains(index), receipts[index] == pending {
                receipts[index] = result
            } else if command.changesSomething {
                // The model has been told that it was under way.
                receipts.append(result)
            }
        }
        defer { wait.isGivenUp = !wait.isDone }
        while !wait.isDone { try await Task.sleep(for: .milliseconds(20)) }
    }

    private final class Wait {
        var isDone = false, isGivenUp = false
        nonisolated deinit {}
    }

    private static func answer(_ command: DesktopStep.Agent, _ desk: any AgentDesk) async -> String {
        switch command {
        case .list: await desk.list()
        case .read(let refs): await desk.read(refs)
        case .send(let ref, let words): await desk.send(words, to: ref)
        case .stop(let ref): await desk.stop(ref)
        case .start(let app, let task, let folder):
            if let app = AgentApp(rawValue: app) { await desk.start(app, task: task, folder: folder) } else {
                "not done: the agents are \(AgentApp.allCases.map(\.rawValue).joined(separator: " and "))"
            }
        }
    }
}

extension DesktopStep.Agent {
    nonisolated fileprivate var changesSomething: Bool {
        switch self {
        case .list, .read: false
        case .send, .start, .stop: true
        }
    }
}
