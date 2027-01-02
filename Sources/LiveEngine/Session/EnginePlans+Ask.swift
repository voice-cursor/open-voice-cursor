import AppKit
import LiveExecution

extension EnginePlans {
    /// One question to the model and its reply as it streams in.
    internal final class Round {
        let id: Int
        /// What had been heard when it was asked.
        let stamp: Int
        let text: String
        let view: EngineDesktopInput
        let pipe = EngineDesktopSocket.Responses.makeStream()
        /// Commands received and not yet carried out, oldest first.
        var yielded: [DesktopStep] = []
        var answered = false
        /// Commands of this reply the loop has dealt with, as the model wrote them.
        var done: [String] = []
        var receiptsBefore = 0
        var recorded = false
        /// The finished reply, by which the connection can continue the session from it.
        var response: String?
        var channel: ObjectIdentifier?
        var task: Task<Void, Never>?
        /// Ends the wait for a reply that goes on after a command that closes it.
        var closing: Task<Void, Never>?

        init(id: Int, stamp: Int, text: String, view: EngineDesktopInput) {
            (self.id, self.stamp, self.text, self.view) = (id, stamp, text, view)
        }
    }

    /// The last reply that was carried out, the connection that holds it, and how much that connection
    /// has of the session: the receipts reported to it and the pictures it keeps.
    internal struct Chain {
        internal let response: String
        internal let channel: ObjectIdentifier
        internal let receipts: Int
        internal let pictures: Int
    }

    internal func ask(_ view: EngineDesktopInput, channel: any EngineLink, desktop: EngineDesktop) -> Round {
        asked = version
        rounds += 1
        let round = Round(id: rounds, stamp: version, text: hearing.text, view: view)
        round.receiptsBefore = desktop.receipts.count
        round.channel = ObjectIdentifier(channel)
        let body = request(for: round, view: view, channel: channel, desktop: desktop)
        desktop.live.metrics.record(.prediction)
        round.task = Task { [weak self, weak round] in
            do {
                guard self != nil else { return }
                let responses = try await channel.request(body)
                var count = 0
                for try await output in responses {
                    guard let self, let round, !Task.isCancelled else { return }
                    guard self.take(output, round: round, count: &count) else { return }
                }
                round?.pipe.continuation.finish()
            } catch is EngineDesktopSocket.SessionGone {
                guard let self, let round, !Task.isCancelled else { return }
                self.restart(round)
            } catch {
                guard let self, let round, !Task.isCancelled else { return }
                self.failed(round, error: error)
            }
        }
        return round
    }

    /// The request of one round: what the host hears and sees now, and the session it continues.
    private func request(for round: Round, view: EngineDesktopInput, channel: any EngineLink,
                         desktop: EngineDesktop) -> EngineDesktopRequest {
        // What the host hears, as it is: whether a voice is sounding now, for how long it has been quiet,
        // and whether the words are still the recognizer's first reading.
        let speaking = !typed && quietSince == nil
        // The host learns of a silence once it has lasted 360 ms.
        let silent = typed ? nil : quietSince.map { Int($0.duration(to: .now) / .milliseconds(1)) + 360 }
        var held = chain
        if let current = held, current.channel != ObjectIdentifier(channel) || current.pictures >= Self.chainPictures {
            held = nil
            chain = nil
        }
        // Another request already goes on from that reply. This one carries the session itself.
        if let current = held, !channel.branches, !usedUp.insert(current.response).inserted { held = nil }
        var context = held.map {
            desktop.context(for: view, continuingFrom: $0.receipts <= desktop.receipts.count ? $0.receipts : 0)
        } ?? desktop.context(for: view)
        context.request = round.text
        context.task = desktop.understood
        context.aloud = desktop.readsAloud
        context.speaking = typed ? nil : speaking
        context.silentMs = silent
        context.provisional = typed ? nil : !hearing.confirmed
        context.displays = desktop.window.displayList()
        desktop.measureRoundTrip()
        var options = EngineDesktopRequest.Options(model: desktop.settings.model, tier: desktop.tier)
        options.instructions = EngineInstructions.text(desktop.settings)
        options.round = round.id
        options.effort = desktop.effort
        options.purpose = .execution
        if let held {
            options.previous = held.response
        } else {
            options.previous = desktop.prepared
            options.earlier = dialogue.exchanges
        }
        options.thumbnails = desktop.window.otherThumbnails()
        if view.picture?.scene != nil { desktop.memory.attach(to: &options) }
        if let detail = desktop.detail { options.detail = view.picture?.scene?.detail(detail) }
        // A magnified view is for the next picture only.
        desktop.detail = nil
        let body = EngineDesktopRequest(context: context, overview: view.picture?.scene?.jpeg, options: options)
        if EngineTrace.enabled {
            EngineTrace.record("plan", ["id": "\(round.id)", "request": round.text, "listening": "\(speaking)",
                                       "silent": "\(silent ?? -1)",
                                       "continues": held == nil ? "" : "session", "effort": options.effort,
                                       "model": options.model, "message": context.text,
                                       "app": NSWorkspace.shared.frontmostApplication?.localizedName ?? "",
                                       "results": context.results.joined(separator: " | "),
                                       "picture": EngineTrace.picture(view.picture?.scene?.jpeg)])
        }
        return body
    }

    /// One piece of the reply as it streams in. False when this round takes no more of it.
    private func take(_ output: EngineDesktopSocket.Output, round: Round, count: inout Int) -> Bool {
        switch output {
        case .command(var step):
            // The model has not seen the words heard since this round was asked. Ending the task here
            // would drop them: the next reply is asked on all of them instead.
            if Self.ends(step), self.version != round.stamp { step = .observe }
            count += 1
            round.answered = true
            EngineTrace.record("command", ["id": "\(round.id)", "step": String(describing: step), "line": step.line])
            round.yielded.append(step)
            round.pipe.continuation.yield(.command(step))
            if round.closing == nil, Self.closes(step) { round.closing = closing(round) }
            return true
        case .completed(let identifier):
            self.failures = 0
            round.closing?.cancel()
            round.closing = nil
            round.task = nil
            if !identifier.isEmpty { round.response = identifier }
            if count == 0 {
                // An empty reply still has to move the turn: read the screen again.
                round.yielded.append(.observe)
                round.pipe.continuation.yield(.command(.observe))
            }
            round.answered = true
            round.pipe.continuation.yield(.completed(identifier))
            round.pipe.continuation.finish()
            return false
        }
    }

    /// Nothing the model writes after a command that closes its reply is carried out, yet the next round
    /// is asked only once the reply is over. A reply nearly always ends at once there: in 6,162 recorded
    /// ones half ended within 2 ms and 99.9% within 3 s. A few go on for minutes with text that is no command,
    /// and the task waits with them. So the wait ends a moment after the closing command. Without the reply's
    /// name the next request carries the session from the client's copy, as after a restart.
    internal static let closingGrace = Duration.seconds(3)

    internal static func closes(_ step: DesktopStep) -> Bool { step.closesReply || ends(step) }

    private func closing(_ round: Round) -> Task<Void, Never> {
        Task { [weak self, weak round] in
            do { try await Task.sleep(for: Self.closingGrace) } catch { return }
            guard let self, let round, let reading = round.task, !reading.isCancelled else { return }
            EngineTrace.record("cut", ["id": "\(round.id)", "after": "\(Self.closingGrace)"])
            reading.cancel()
            round.task = nil
            round.closing = nil
            self.chain = nil
            round.answered = true
            round.pipe.continuation.yield(.completed(""))
            round.pipe.continuation.finish()
        }
    }

    private func restart(_ round: Round) {
        // Not a fault: nothing was answered. The session starts again from the client's copy.
        self.chain = nil
        self.desktop?.forgetPrepared()
        self.needsLook = true
        EngineTrace.record("session", ["at": "restart", "id": "\(round.id)"])
        round.yielded.append(.observe)
        round.pipe.continuation.yield(.command(.observe))
        round.answered = true
        round.pipe.continuation.yield(.completed(""))
        round.pipe.continuation.finish()
    }

    private func failed(_ round: Round, error: Error) {
        self.failures += 1
        self.transport = error is URLError || self.desktop?.channel?.isOpen != true
        self.needsLook = true
        EngineTrace.record("planfail", ["id": "\(round.id)", "error": String(String(describing: error).prefix(300))])
        round.pipe.continuation.finish(throwing: error)
    }
}
