import Foundation

/// What a recognizer says about an utterance. Each utterance has its own name, and they end in the order they were said.
public enum RecognizerEvent: Sendable, Equatable {
    /// More words, after those heard before.
    case more(String, of: String)
    /// Everything heard so far. It takes the place of what was heard before, as the recognizer may have changed its mind.
    case soFar(String, of: String)
    /// The utterance as it stays.
    case final(String, of: String)
    /// It could not be read to its end. What was heard before counts.
    case cutOff(of: String)
}

/// Turns sound into words while it comes in. The user of it says where an utterance ends.
public protocol Recognizer: Sendable {
    /// Returns when the service has taken the key and the model. Asking for news does it as well.
    func open() async throws
    /// 24 kHz mono 16-bit samples. The first ones after an end begin the next utterance.
    func hear(_ sound: Data) async throws
    func endUtterance() async throws
    /// Waits for news. Throws when the recognizer is gone.
    func news() async throws -> [RecognizerEvent]
    func close()
}

/// A recognizer behind a WebSocket. A connection the service ends in silence is replaced when the user speaks again; one lost
/// with words on their way ends the recognizer.
actor RemoteRecognizer: Recognizer {
    private struct Utterance {
        let id: String
        var sure = "", maybe = ""
        /// In seconds of sound sent over its connection.
        let startsAt: Double
        var endsAt: Double?
        var endedAt: ContinuousClock.Instant?
        var surely: ContinuousClock.Instant?

        var text: String { joined(sure, maybe) }
    }

    private struct Link {
        let number: Int
        let wire: any VoiceWire
        let opened = ContinuousClock.now
        var lastSent = ContinuousClock.now
        var seconds = 0.0
        var isLeaving = false
    }

    private let dialect: any VoiceDialect
    private let connect: @Sendable (URLRequest) -> any VoiceWire
    private let output = AsyncThrowingStream<[RecognizerEvent], Error>.makeStream()
    private var link: Link?
    private var opening: Task<Void, Error>?
    private var ready: CheckedContinuation<Void, Error>?
    private var links = 0, count = 0
    /// The last connection that said it was ready.
    private var isReady = 0
    /// Why the last connection ended.
    private var failure: Error?
    private var utterances: [Utterance] = []
    private var isSpeaking = false
    private var isOver = false
    private var tasks: [Task<Void, Never>] = []
    private var ticker: Task<Void, Never>?

    init(_ dialect: any VoiceDialect, connect: @escaping @Sendable (URLRequest) -> any VoiceWire = { VoiceSocket($0) }) {
        (self.dialect, self.connect) = (dialect, connect)
    }

    // MARK: Connection

    func open() async throws {
        guard !isOver else { throw ProviderError.cancelled }
        if link != nil, opening == nil { return }
        if opening == nil { opening = Task { try await self.connectNow() } }
        let attempt = opening
        defer { if opening == attempt { opening = nil } }
        try await attempt?.value
    }

    private func connectNow() async throws {
        links += 1
        let number = links, wire = connect(try dialect.request())
        link = Link(number: number, wire: wire)
        tasks.append(Task { [weak self] in
            while !Task.isCancelled {
                do {
                    let message = try await wire.receive()
                    try await self?.take(message, from: number)
                } catch { return await self?.lost(number, error) ?? () }
            }
        })
        if ticker == nil {
            ticker = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(100))
                    await self?.tick()
                }
            }
        }
        do {
            for frame in dialect.opening { try await wire.send(frame) }
            if dialect.saysReady {
                try await withCheckedThrowingContinuation { (waiting: CheckedContinuation<Void, Error>) in
                    // The answer may have come before anyone waited for it, or the connection may be gone.
                    if link?.number != number { waiting.resume(throwing: failure ?? ProviderError.streamEnded) }
                    else if isReady == number { waiting.resume() } else { ready = waiting }
                }
            } else { try await wire.reach() }
        } catch {
            let reason = failure ?? error
            drop()
            throw reason
        }
    }

    private func drop() {
        link?.wire.close()
        link = nil
    }

    private func lost(_ number: Int, _ error: Error) {
        guard !isOver, link?.number == number else { return }
        failure = error
        drop()
        if let ready {
            self.ready = nil
            ready.resume(throwing: error)
        } else if opening == nil, !utterances.isEmpty || isSpeaking { fail(error) }
    }

    private func fail(_ error: Error) {
        guard !isOver else { return }
        shut()
        output.continuation.finish(throwing: error)
    }

    private func shut() {
        isOver = true
        drop()
        ready?.resume(throwing: ProviderError.cancelled)
        ready = nil
        ticker?.cancel()
        tasks.forEach { $0.cancel() }
    }

    nonisolated func close() { Task { await stop() } }
    private func stop() {
        guard !isOver else { return }
        shut()
        output.continuation.finish()
    }

    private func send(_ frames: [VoiceFrame]) async throws {
        guard let wire = link?.wire else { throw failure ?? ProviderError.streamEnded }
        link?.lastSent = .now
        for frame in frames { try await wire.send(frame) }
    }

    // MARK: Sound

    func hear(_ sound: Data) async throws {
        if !isSpeaking {
            if let link, utterances.isEmpty, link.isLeaving || ContinuousClock.now - link.opened > dialect.lifetime { drop() }
            try await open()
            guard let link else { throw failure ?? ProviderError.streamEnded }
            isSpeaking = true
            count += 1
            utterances.append(Utterance(id: "\(count)", startsAt: link.seconds))
            // Its name comes first, so later news can only be about this one.
            output.continuation.yield([.soFar("", of: "\(count)")])
            try await send(dialect.begin())
        }
        link?.seconds += Double(sound.count) / 48_000
        try await send(dialect.sound(sound))
    }

    func endUtterance() async throws {
        guard isSpeaking, let last = utterances.indices.last else { return }
        isSpeaking = false
        (utterances[last].endsAt, utterances[last].endedAt) = (link?.seconds ?? 0, .now)
        try await send(dialect.end())
    }

    func news() async throws -> [RecognizerEvent] {
        if links == 0 { try await open() }
        for try await events in output.stream { return events }
        throw ProviderError.streamEnded
    }

    // MARK: Words

    private func take(_ message: String, from number: Int) throws {
        guard link?.number == number else { return }
        for news in try dialect.read(message) {
            switch news {
            case .ready:
                isReady = number
                ready?.resume()
                ready = nil
            case .leaving: link?.isLeaving = true
            case .maybe(let text, let at):
                guard let index = utterance(at), utterances[index].maybe != text else { continue }
                utterances[index].maybe = text
                tell(index)
            case .sure(let text, let at):
                guard let index = utterance(at) else { continue }
                utterances[index].sure = joined(utterances[index].sure, text)
                (utterances[index].maybe, utterances[index].surely) = ("", .now)
                tell(index)
            case .done(let at):
                guard let index = utterance(at), utterances[index].endedAt != nil else { continue }
                settle(through: index)
            }
        }
    }

    private func tell(_ index: Int) { output.continuation.yield([.soFar(utterances[index].text, of: utterances[index].id)]) }

    /// The one that was being said at that second, or without a time the oldest that is still open.
    private func utterance(_ at: Double?) -> Int? {
        guard let at else { return utterances.isEmpty ? nil : 0 }
        return utterances.firstIndex { utterance in at >= utterance.startsAt && utterance.endsAt.map { at <= $0 + 0.05 } ?? true }
    }

    private func settle(through index: Int) {
        for done in utterances[...index] { output.continuation.yield([.final(done.text, of: done.id)]) }
        utterances.removeFirst(index + 1)
    }

    private func tick() async {
        guard !isOver else { return }
        let now = ContinuousClock.now
        if let first = utterances.first, let ended = first.endedAt {
            // Final words from before the end may not be the last.
            if let surely = first.surely, surely >= ended, now - surely > dialect.linger { settle(through: 0) }
            else if now - ended > dialect.patience {
                if dialect.alwaysAnswers { return fail(ProviderError.timeout) }
                settle(through: 0)
            }
        }
        if let idle = dialect.idle, let link, opening == nil, !isSpeaking, now - link.lastSent > idle.every {
            try? await send([idle.frame])
        }
    }
}
