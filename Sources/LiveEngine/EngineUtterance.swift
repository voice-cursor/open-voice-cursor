import Foundation
import LiveExecution
import os

extension EngineDesktop {
    internal func validate(_ token: UUID) throws {
        try Task.checkCancellation()
        guard revision == token, running else { throw CancellationError() }
        try checkAccess(provider)
    }

    /// A revised decode of the open utterance from the streaming recognizer.
    internal func hear(_ words: String) {
        guard !words.isEmpty else { return }
        // Words that arrive when nothing is listening belong to speech that outlived the task it began in:
        // they open the next one instead of being lost. Exactly the words the last task was carried out on
        // are that task's, not new speech.
        if !live.listening {
            guard !Self.same(words, settledWords) else { return }
            receiveSpeechOnset()
        }
        guard live.listening else { return }
        live.metrics.record(.cloud)
        live.latest = words
        plans.decode(words)
    }

    /// The endpoint detector closed the utterance on its last decode.
    internal func speechBoundary() {
        guard live.listening else { return }
        live.metrics.record(.boundary)
        live.ended = true
        plans.boundary()
    }

    /// The final transcript. It replaces the last decode and releases what waited for exact words.
    internal func recognize(_ words: String) {
        guard !words.isEmpty else { return }
        // A transcript that arrives after its task ended: when it says other words than the task was
        // carried out on, the model is asked on them like on any speech.
        if !live.listening {
            guard !Self.same(words, settledWords) else { return }
            receiveSpeechOnset()
            guard live.listening else { return }
            live.latest = words
            plans.decode(words)
        }
        live.metrics.record(.transcript)
        live.latest = words
        plans.confirm(words)
    }

    /// A typed instruction is a whole utterance with final words.
    @discardableResult
    internal func submit(_ instruction: String) -> Task<Void, Error> {
        // A new task starts with no history of sent input. The first request must not show the last task's.
        if goals.current == nil { receipts = [] }
        plans.submit(instruction)
        return launch(instruction)
    }

    /// The same words, however the recognizer split them into lines.
    private static func same(_ words: String, _ settled: String?) -> Bool {
        guard let settled else { return false }
        func spaced(_ text: String) -> [Substring] { text.split(whereSeparator: \.isWhitespace) }
        return spaced(words) == spaced(settled)
    }

    /// One execution per utterance, from its first runnable command until the model ends the task.
    @discardableResult
    internal func launch(_ instruction: String) -> Task<Void, Error> {
        let token = beginTurn(instruction)
        onLiveOutput(.working)
        let work = Task<Void, Error> { [weak self] in
            guard let self else { throw CancellationError() }
            guard let goal = self.goals.current else { throw CancellationError() }
            do {
                try self.validate(token)
                try await self.drive(token)
                try Task.checkCancellation()
                guard self.revision == token, self.goals.finish(ifCurrent: goal) else { throw CancellationError() }
                self.execution = nil
                self.settledWords = self.plans.hearing.text
                let answer = self.answer
                self.endListening()
                self.onLiveOutput(.ready(answer, aloud: true))
            } catch {
                guard self.revision == token, !Task.isCancelled else { throw CancellationError() }
                self.execution = nil
                self.endListening()
                self.pauseGoal()
                if self.running { self.interrupt() }
                let reason = Self.fault(error).rawValue
                self.onLiveOutput(.interrupted(Self.stopText(Self.fault(error))))
                EngineLog.log.notice("Desktop paused reason=\(reason, privacy: .public)")
                EngineTrace.record("paused", ["reason": reason, "error": String(String(describing: error).prefix(200))])
                throw error
            }
        }
        execution = work
        return work
    }

    /// Why a task stopped, as the user reads it.
    private static func stopText(_ fault: DesktopRecovery.Failure) -> String {
        switch fault {
        case .transport:
            "Stopped: the connection to OpenAI was lost."
        case .response: "Stopped: a reply could not be read."
        case .blocked:
            "Stopped: the screen or a permission is no longer available."
        case .scene: "Stopped: the screen could not be read."
        }
    }

    private func endListening() {
        plans.close()
        live.listening = false
        live.latest = nil
    }

    // The isolated recording harness can join a running turn without submitting it twice.
    internal func run(_ instruction: String) async throws {
        if live.listening {
            recognize(instruction)
            // A task the words queued behind another starts when that one ends.
            while let work = execution { try await work.value }
            return
        }
        if settledWords?.utf8.elementsEqual(instruction.utf8) == true { return }
        try await submit(instruction).value
    }

    internal func recordEarlyInput(_ step: DesktopStep) {
        live.metrics.record(.post)
        let trace = "\(step.name) listening=\(!plans.hearing.ended)"
        EngineLog.log.notice("Desktop speech posted=\(trace, privacy: .public)")
    }
}
