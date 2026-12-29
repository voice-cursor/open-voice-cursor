import Foundation
import LiveExecution
import Providers

/// The session's ear. Sound goes to a streaming recognizer, which returns the words while they are said. Silence ends a stretch of speech here; what the words mean is not judged.
final class EngineEar {
    enum Failure: Error { case closed }

    private struct Segment {
        var id: String?
        var heard = ""
        var final: String?
        /// Began while the session's own voice sounded and is not yet known to be the user's.
        var doubt: String?
    }

    var onSpeech: () -> Void = {}
    var onPreview: (String) -> Void = { _ in }
    var onEnding: () -> Void = {}
    var onCommand: (String) -> Void = { _ in }
    /// There was sound, but no words in it.
    var onIncomplete: () -> Void = {}
    /// Why the recognizer is gone, or nil for the microphone, and whether the recognizer had worked before.
    var onFailure: (ProviderError?, _ hadAnswered: Bool) -> Void = { _, _ in }
    var onLevel: (Double) -> Void = { _ in }
    /// What the session's own voice is saying now. The microphone hears it too. Speech that does not match it is the user
    /// talking over the reply.
    var sounding: String?
    var onBargeIn: () -> Void = {}

    /// Speech ends after this many silent 20 ms frames.
    static let endingFrames = 18
    /// Without a transcript for this long after the microphone closed, none is expected.
    static let finalTimeout = Swift.Duration.seconds(5)
    /// Half a second at 24 kHz: the first sound of a word must reach the recognizer.
    private static let prerollBytes = 24_000

    private let source: any AudioSource
    private let connect: () throws -> any Recognizer
    private var recognizer: (any Recognizer)?
    /// Sound on its way to the recognizer. Nil is the end of an utterance.
    private let outbox = AsyncStream<Data?>.makeStream()
    private var tasks: [Task<Void, Never>] = []
    private var speech = DesktopSpeech(sampleRate: 24_000)
    private var speaking = false
    private var preroll = Data()
    /// The utterance being heard: one segment for each stretch of speech between two silences.
    private var segments: [Segment] = []
    private var stopped = false
    private var opened = ContinuousClock.now
    private var hasNews = false
    /// The microphone was closed on purpose, so its end is no failure, also once the last words are in.
    private var isFinishing = false
    private var draining: CheckedContinuation<Void, Never>?

    init(source: any AudioSource, connect: @escaping () throws -> any Recognizer) { (self.source, self.connect) = (source, connect) }

    nonisolated deinit {}

    func start() throws {
        let recognizer = try connect()
        self.recognizer = recognizer
        let audio: AsyncStream<Data>
        do { audio = try source.start() } catch {
            stop()
            throw error
        }
        tasks = [
            // One sender keeps the order; sound recorded before the connection is up waits here.
            Task { [outbox, weak self] in
                for await sound in outbox.stream {
                    do {
                        if let sound { try await recognizer.hear(sound) } else { try await recognizer.endUtterance() }
                    } catch { return self?.fail(.from(error)) ?? () }
                }
            },
            Task { [weak self] in
                while !Task.isCancelled {
                    do {
                        let news = try await recognizer.news()
                        self?.hasNews = true
                        news.forEach { self?.receive($0) }
                    } catch { return self?.fail(.from(error)) ?? () }
                }
            },
            Task { [weak self] in
                for await packet in audio { self?.consume(packet) }
                // The microphone gave up by itself.
                if self?.isFinishing == false { self?.fail() }
            },
        ]
    }

    func stop() {
        guard !stopped else { return }
        stopped = true
        source.stop()
        outbox.continuation.finish()
        tasks.forEach { $0.cancel() }
        recognizer?.close()
        recognizer = nil
        endDraining()
    }

    /// Closes the microphone at once and returns when the words said before are in.
    func finish() async {
        guard !stopped else { return }
        if speaking { endSegment() }
        guard !segments.isEmpty else { return stop() }
        let limit = Task { [weak self] in
            try? await Task.sleep(for: Self.finalTimeout)
            self?.expire()
        }
        await withCheckedContinuation { done in
            draining = done
            isFinishing = true
            source.stop()
        }
        limit.cancel()
        stop()
    }

    /// The user took control: what has been said so far is not acted on.
    func discard() { segments = [] }

    private func fail(_ why: ProviderError? = nil) {
        guard !stopped else { return }
        stop()
        // Some recognizers say nothing before they hear words, and one can speak only to refuse. Neither try lasts this long.
        let lived = opened.duration(to: .now)
        onFailure(why, lived > (hasNews ? .seconds(5) : .seconds(90)))
    }

    private func expire() {
        guard draining != nil else { return }
        // Better the words as far as they were read than none.
        let whole = text()
        segments = []
        if whole.isEmpty { onIncomplete() } else { onCommand(whole) }
        endDraining()
    }

    private func endDraining() {
        draining?.resume()
        draining = nil
    }

    /// 24 kHz mono 16-bit samples.
    func consume(_ packet: Data) {
        guard !stopped, draining == nil else { return }
        onLevel(AudioLevel.rms(packet))
        let wasStarted = speech.hasStarted
        speech.append(packet)
        guard speech.hasStarted else {
            preroll.append(packet)
            if preroll.count > Self.prerollBytes { preroll.removeFirst(preroll.count - Self.prerollBytes) }
            return
        }
        if !wasStarted {
            speaking = true
            segments.append(Segment(doubt: sounding))
            upload(preroll)
            preroll = Data()
            if sounding == nil { onSpeech() }
        }
        upload(packet)
        if speech.isQuiet(for: Self.endingFrames) { endSegment() }
    }

    private func upload(_ audio: Data) {
        if !audio.isEmpty { outbox.continuation.yield(audio) }
    }

    private func endSegment() {
        speaking = false
        speech = DesktopSpeech(sampleRate: 24_000)
        outbox.continuation.yield(nil)
        if segments.last?.doubt == nil { onEnding() }
    }

    /// Whether what was heard is the session's own sentence coming back through the microphone. Compared by characters, so
    /// that languages written without spaces are treated like any other. One character alone is too little to tell.
    static func echoes(_ heard: String, of own: String) -> Bool {
        func plain(_ text: String) -> [Character] { Array(text.lowercased().filter { $0.isLetter || $0.isNumber }) }
        let said = plain(heard), mine = String(plain(own))
        guard said.count >= 2 else { return true }
        if mine.contains(String(said)) { return true }
        // Longer speech: the share of its three-character runs that also occur in the session's sentence.
        guard said.count >= 6 else { return false }
        let runs = (0...(said.count - 3)).map { String(said[$0..<($0 + 3)]) }
        return Double(runs.filter { mine.contains($0) }.count) >= 0.5 * Double(runs.count)
    }

    func receive(_ event: RecognizerEvent) {
        guard !stopped else { return }
        switch event {
        case .more(let words, let item): hear(item) { $0 + words }
        case .soFar(let words, let item): hear(item) { _ in words }
        case .final(let words, let item): complete(words, item: item)
        case .cutOff(let item): if let index = segment(for: item) { complete(segments[index].heard, item: item) }
        }
    }

    private func hear(_ item: String, _ change: (String) -> String) {
        guard let index = segment(for: item) else { return }
        segments[index].heard = change(segments[index].heard)
        // Some recognizers name an utterance before they have words for it.
        guard !segments[index].heard.isEmpty else { return }
        if let own = segments[index].doubt {
            guard !Self.echoes(segments[index].heard, of: own) else { return }
            takeOver(index)
        }
        onPreview(text())
    }

    private func complete(_ transcript: String, item: String) {
        guard let index = segment(for: item) else { return }
        segments[index].final = transcript
        if let own = segments[index].doubt {
            if Self.echoes(transcript, of: own) {
                segments.remove(at: index)
                if segments.isEmpty { endDraining() }
                return
            }
            takeOver(index)
            onPreview(text())
            if !speaking { onEnding() }
        }
        conclude()
    }

    /// Not the session's own words: the user is talking over the reply.
    private func takeOver(_ index: Int) {
        segments[index].doubt = nil
        onBargeIn()
        onSpeech()
    }

    /// The recognizer names an item only once it answers, and it answers in the order things were said.
    private func segment(for item: String) -> Int? {
        if let index = segments.firstIndex(where: { $0.id == item }) { return index }
        guard let index = segments.firstIndex(where: { $0.id == nil }) else { return nil }
        segments[index].id = item
        return index
    }

    private func text() -> String {
        segments.filter { $0.doubt == nil }.map { ($0.final ?? $0.heard).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// Whole once the user is silent and every stretch has its transcript. Speech that began again before a transcript
    /// came belongs to the same utterance.
    private func conclude() {
        guard !speaking, !segments.isEmpty, segments.allSatisfy({ $0.final != nil && $0.doubt == nil }) else { return }
        let whole = text()
        segments = []
        if whole.isEmpty { onIncomplete() } else { onCommand(whole) }
        endDraining()
    }
}
