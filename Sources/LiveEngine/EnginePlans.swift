import AppKit
import LiveExecution
import os

/// The loop's memory of what was said, and its one question to the model at a time: the words so far, the
/// newest picture, and what was already done. A round is asked when there is something new to ask about:
/// more words, a whole further instruction, or a screen the session's own input has changed. What the words
/// allow is the model's judgement. Nothing here reads their meaning.
@MainActor
internal final class EnginePlans {
    internal struct Feed {
        internal let text: String
        internal let batch: EngineDesktop.Batch
        internal let responses: EngineDesktopSocket.Responses
    }

    internal weak var desktop: EngineDesktop?
    /// The session as a conversation, shown to the model with every request.
    internal let dialogue = EngineDialogue()
    /// Where the session stands on the connection: the last reply that was carried out. The connection keeps
    /// everything up to it, the pictures and the model's own thinking included, so the next request sends
    /// only what is new. A new connection knows nothing: the session then starts again from `dialogue`.
    internal var chain: Chain?
    /// A session is started over from the shortened copy before it outgrows what the model can hold.
    internal static let chainPictures = 60
    private var utterance = DesktopUtterance()
    internal var hearing: DesktopHearing { utterance.hearing }
    /// Changes whenever the words heard change.
    internal var heard: Int { version }
    private var open = false
    private var launched = false
    /// Counts every change to the words heard.
    internal var version = 0
    internal var asked = -1
    internal var needsLook = true
    /// Since when no voice has been heard. Nil while the user is speaking.
    internal var quietSince: ContinuousClock.Instant?
    internal var typed = false
    /// The round being carried out, and one asked meanwhile for words that arrived after it.
    private var active: Round?
    private var spare: Round?
    private var unread = 0
    internal var failures = 0
    internal var rounds = 0
    internal var transport = false
    private var signals: [AsyncStream<Void>.Continuation] = []
    private var deadline: Task<Void, Never>?

    internal init(desktop: EngineDesktop) { self.desktop = desktop }

    nonisolated deinit {}

    /// The number of the round being carried out, for the record of the session.
    internal var current: String { active.map { "\($0.id)" } ?? "" }

    /// The command the model sent after the one being carried out, if it has arrived.
    internal var upcoming: DesktopStep? { active?.yielded.dropFirst().first }

    /// A new task. Nothing asked for earlier words survives.
    internal func begin(_ utterance: DesktopUtterance = .init()) {
        cancel()
        if let desktop, desktop.goals.current == nil { desktop.receipts = [] }
        self.utterance = utterance
        typed = false
        quietSince = nil
        open = true
        launched = false
        version += 1
        needsLook = true
        failures = 0
        unread = 0
    }

    /// The turn ended or was taken over. Stop asking and wake the loop so it can unwind.
    internal func close() {
        open = false
        cancel()
        wake()
    }

    /// A round that is over joins the conversation, unless all it did was ask for another look.
    private func record(_ round: Round?) {
        guard let round, !round.recorded, round.done.contains(where: { $0 != DesktopStep.observe.line }) else { return }
        round.recorded = true
        let receipts = desktop?.receipts ?? []
        let reported = receipts.count >= round.receiptsBefore
            ? Array(receipts.dropFirst(round.receiptsBefore)) : receipts
        dialogue.append(EngineExchange(request: round.text, picture: round.view.picture?.scene?.jpeg,
                                      reply: round.done.joined(separator: "\n"), results: reported))
        if let response = round.response, let channel = round.channel {
            let held = chain?.channel == channel ? (chain?.pictures ?? 0) : 0
            // The connection holds everything up to this reply. What the host did with the reply came
            // after it, so the next request reports from where this round was asked.
            chain = Chain(response: response, channel: channel, receipts: round.receiptsBefore,
                          pictures: held + 1)
        }
    }

    private func cancel() {
        record(active)
        active?.task?.cancel()
        active = nil
        spare?.task?.cancel()
        spare = nil
        deadline?.cancel()
        deadline = nil
    }

    private func changed() {
        version += 1
        speculate()
        update()
    }

    internal func decode(_ heard: String) {
        guard open, !hearing.confirmed else { return }
        let before = hearing.words
        utterance.decode(heard)
        if hearing.words != before { changed() }
    }

    /// The user stopped speaking. The last words can still be on their way from the recognizer, so the
    /// model is asked at once but told the user may not be done; the transcript, normally within a second,
    /// is what lets it finish.
    internal func boundary() {
        if quietSince == nil { quietSince = .now }
        guard open, utterance.end() else { return }
        deadline = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            guard let self, self.open, !self.hearing.confirmed else { return }
            EngineLog.log.notice("Desktop transcript late; last decode stands")
            self.confirm(self.hearing.text)
        }
        // A pause is not a change of mind. A reply already on its way was asked for these very words and
        // stays good; a reply takes about a second, and people pause more often than that.
        changed()
    }

    /// Speech started again: after a pause inside the instruction, or while the task it started runs.
    /// The words continue what was said and the running work goes on.
    internal func resume() -> Bool {
        quietSince = nil
        guard open, let desktop, utterance.resume() else { return false }
        deadline?.cancel()
        deadline = nil
        if !desktop.running { launched = false }
        return true
    }

    /// The transcript. The reply under way goes on; the next round is asked on these words.
    internal func confirm(_ final: String) {
        guard open, !final.isEmpty else { return }
        deadline?.cancel()
        deadline = nil
        utterance.confirm(final)
        EngineTrace.record("heard", ["text": hearing.text])
        // A second round asked while the user was still speaking can only answer "keep listening".
        // Waiting for it would hold the whole request back by one reply; ask on the final words now.
        if let held = spare, held.yielded.isEmpty {
            held.task?.cancel()
            spare = nil
        }
        changed()
    }

    /// The recognizer found no words in the speech that reopened the utterance.
    internal func forget() {
        guard open else { return }
        utterance.forget()
        changed()
    }

    /// A typed instruction is a whole, final utterance.
    internal func submit(_ text: String) {
        begin(.init(typed: text))
        typed = true
        launched = true
        wake()
    }

    internal func observed() { wake() }

    internal func recovered() {
        record(active)
        active?.task?.cancel()
        active = nil
        spare?.task?.cancel()
        spare = nil
        needsLook = true
        wake()
    }

    /// Start carrying the words out as soon as there are any. The loop then asks round after round.
    internal func update() {
        wake()
        guard open, let desktop, !launched, !desktop.running, !hearing.words.isEmpty else { return }
        launched = true
        desktop.launch(hearing.text)
    }

    /// While a round is on its way to the model the user keeps talking. One more round is asked for the
    /// words that arrived since, so its reply is already under way when the first one has been carried out.
    private func speculate() {
        guard open, let desktop, desktop.running, let active, spare == nil, !active.answered,
              version != asked, !hearing.words.isEmpty,
              let channel = desktop.channel, channel.isOpen,
              let view = try? EngineDesktopInput(desktop.window) else { return }
        spare = ask(view, channel: channel, desktop: desktop)
    }

    /// Wait until there is something to ask, ask it, and hand the reply over as it streams in.
    internal func next(_ token: UUID) async throws -> Feed {
        while true {
            guard let desktop, open else { throw CancellationError() }
            try desktop.validate(token)
            guard let channel = desktop.channel, channel.isOpen else {
                throw URLError(.networkConnectionLost)
            }
            if failures >= 3 {
                // Requests keep failing. A lost connection is reconnected; anything else is asked again.
                failures = 0
                if transport { throw URLError(.networkConnectionLost) }
            }
            if let feed = takeSpare() { return feed }
            guard !hearing.words.isEmpty, version != asked || needsLook else {
                await wait()
                continue
            }
            let view: EngineDesktopInput
            do {
                view = try EngineDesktopInput(desktop.window)
            } catch {
                if EngineDesktop.fault(error) == .blocked { throw error }
                // No picture this instant, as just after the picture moved to another display.
                unread += 1
                if unread > 40 {
                    unread = 0
                    EngineTrace.record("scene", ["at": "unread"])
                    throw EngineSubmission.Failure.unreadable
                }
                try await Task.sleep(for: .milliseconds(120))
                continue
            }
            unread = 0
            needsLook = false
            record(active)
            let round = ask(view, channel: channel, desktop: desktop)
            active = round
            return Feed(text: round.text, batch: .init(view: view), responses: round.pipe.stream)
        }
    }

    internal static func ends(_ step: DesktopStep) -> Bool {
        switch step {
        case .done, .answer, .unfinished, .ask, .cancel, .hangup: return true
        default: return false
        }
    }

    /// The round asked meanwhile is still good when nothing was sent since it was asked.
    private func takeSpare() -> Feed? {
        guard let ready = spare else { return nil }
        spare = nil
        if !needsLook {
            record(active)
            active = ready
            EngineTrace.record("spare", ["id": "\(ready.id)"])
            return Feed(text: ready.text, batch: .init(view: ready.view), responses: ready.pipe.stream)
        }
        ready.task?.cancel()
        if ready.stamp == asked { asked = -1 }
        return nil
    }

    /// The loop finished one command. `sent` is false when the host refused or skipped it.
    internal func acknowledge(sent: Bool, closed: Bool, finished: Bool) {
        guard let active, !active.yielded.isEmpty else { return }
        let step = active.yielded.removeFirst()
        active.done.append(step.line)
        guard !finished else { return }
        // The task did not end, also after an end command that was not taken: the next picture is due.
        needsLook = true
        if closed, !(sent && step.isInput) { wake() }
    }

    private func wait() async {
        let signal = AsyncStream<Void>.makeStream()
        signals.append(signal.continuation)
        for await _ in signal.stream { break }
    }

    internal func wake() {
        let waiters = signals
        signals = []
        for signal in waiters { signal.finish() }
    }
}
