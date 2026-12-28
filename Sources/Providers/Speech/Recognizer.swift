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

/// OpenAI's realtime transcription.
public final class OpenAIRecognizer: Recognizer, @unchecked Sendable {
    private let socket: any TranscriptionSocket
    private let setup: String
    private let lock = NSLock()
    private var isSetUp = false

    public init(socket: any TranscriptionSocket, model: String = VoiceService.openAI.model, hints: RecognizerHints = .init()) {
        self.socket = socket
        setup = TranscriptionProtocol.sessionUpdate(model: model, serverTurns: false, prompt: hints.prompt, languages: hints.prompt == nil ? hints.languages : [],
                                                    keywords: [], simplified: false)
    }

    private struct Event: Decodable {
        struct Failure: Decodable { let code: String? }
        let type: String
        let item_id: String?
        let delta: String?
        let transcript: String?
        let error: Failure?
    }

    /// Before anything else, whoever comes first.
    private func setUp() async throws {
        guard lock.withLock({ let first = !isSetUp; isSetUp = true; return first }) else { return }
        try await socket.send(setup)
    }

    public func open() async throws {
        try await setUp()
        while true {
            let event = try? JSONDecoder().decode(Event.self, from: Data(try await socket.receive().utf8))
            if event?.type == "session.updated" { return }
            guard event?.type == "error" else { continue }
            switch event?.error?.code {
            case "model_not_found": throw ProviderError.modelNotFound
            case "insufficient_quota": throw ProviderError.quotaExceeded
            case "invalid_api_key": throw ProviderError.unauthorized
            default: throw ProviderError.invalidResponse("The service did not accept the model.")
            }
        }
    }

    public func hear(_ sound: Data) async throws {
        try await setUp()
        try await socket.send(TranscriptionProtocol.append(sound))
    }

    public func endUtterance() async throws { try await socket.send(TranscriptionProtocol.commit) }
    public func news() async throws -> [RecognizerEvent] {
        try await setUp()
        return Self.read(try await socket.receive())
    }
    public func close() { socket.close() }

    static func read(_ message: String) -> [RecognizerEvent] {
        guard let event = try? JSONDecoder().decode(Event.self, from: Data(message.utf8)), let item = event.item_id,
              event.type.hasPrefix(TranscriptionProtocol.eventPrefix) else { return [] }
        switch event.type.dropFirst(TranscriptionProtocol.eventPrefix.count) {
        case "delta": return event.delta.map { [.more($0, of: item)] } ?? []
        case "completed": return event.transcript.map { [.final($0, of: item)] } ?? []
        case "failed": return [.cutOff(of: item)]
        default: return []
        }
    }
}

// MARK: Other services

enum VoiceFrame: Sendable, Equatable { case text(String), sound(Data) }

/// One connection to a service. Replaceable in tests.
protocol VoiceWire: Sendable {
    func send(_ frame: VoiceFrame) async throws
    func receive() async throws -> String
    /// Returns once the other side has answered.
    func reach() async throws
    func close()
}

/// How a service wants to be spoken to over its socket.
protocol VoiceDialect: Sendable {
    func request() throws -> URLRequest
    /// Sent as soon as the connection is there.
    var opening: [VoiceFrame] { get }
    /// Whether the service says that it is ready. Without it, being reached is enough.
    var saysReady: Bool { get }
    func begin() -> [VoiceFrame]
    func sound(_ samples: Data) -> [VoiceFrame]
    func end() -> [VoiceFrame]
    /// Keeps a silent connection open, and how often. Without it a connection that ends in silence is replaced with the next words.
    var idle: (frame: VoiceFrame, every: Duration)? { get }
    /// The age at which a connection is replaced between two utterances.
    var lifetime: Duration { get }
    /// After the final words of an ended utterance, how long to wait for more of them.
    var linger: Duration { get }
    /// Without an answer for this long after the end of an utterance, there is none.
    var patience: Duration { get }
    /// The end of an utterance is always answered, so silence means the connection is dead.
    var alwaysAnswers: Bool { get }
    func read(_ message: String) throws -> [VoiceNews]
}

enum VoiceNews: Equatable {
    case ready
    /// What the service takes the words not yet final for. `at` is the second of sound they were said at, where the service says so.
    case maybe(String, at: Double?)
    case sure(String, at: Double?)
    /// The utterance has all its words.
    case done(at: Double?)
    /// The connection will not last.
    case leaving
}

extension VoiceDialect {
    var idle: (frame: VoiceFrame, every: Duration)? { nil }
    var lifetime: Duration { .seconds(3_600) }
    var linger: Duration { .milliseconds(400) }
    var patience: Duration { .seconds(3) }
    var alwaysAnswers: Bool { false }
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

/// Puts two stretches of a transcript together. Languages written without spaces get none.
func joined(_ first: String, _ second: String) -> String {
    let first = first.trimmingCharacters(in: .whitespacesAndNewlines), second = second.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let end = first.unicodeScalars.last, let start = second.unicodeScalars.first else { return first + second }
    func isSpaced(_ scalar: Unicode.Scalar) -> Bool { !(0x2E80...0x9FFF ~= scalar.value || 0xF900...0xFAFF ~= scalar.value || 0xFF00...0xFFEF ~= scalar.value) }
    return first + (isSpaced(end) || isSpaced(start) ? " " : "") + second
}
