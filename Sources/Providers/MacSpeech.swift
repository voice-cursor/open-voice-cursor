import AVFoundation
import Foundation
import Speech

/// The speech recognition that comes with macOS 26 and later. It runs on this Mac and hears one language at a time.
public enum MacSpeech {
    public static var isAvailable: Bool { if #available(macOS 26, *) { return SpeechTranscriber.isAvailable } else { return false } }

    /// The languages it knows, such as `zh-CN`.
    public static func languages() async -> [String] {
        guard #available(macOS 26, *), SpeechTranscriber.isAvailable else { return [] }
        return await SpeechTranscriber.supportedLocales.map { $0.identifier(.bcp47) }.sorted()
    }

    /// Fetches a language from Apple unless it is there already.
    public static func install(_ language: String, progress: @escaping @Sendable (Double) -> Void) async throws {
        guard #available(macOS 26, *), let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: language)) else {
            throw ProviderError.invalidConfig("This Mac cannot listen for that language.")
        }
        do {
            guard let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber(locale)]) else { return }
            let watch = request.progress.observe(\.fractionCompleted) { value, _ in progress(value.fractionCompleted) }
            defer { watch.invalidate() }
            try await request.downloadAndInstall()
        } catch { throw ProviderError.invalidConfig("macOS could not get this language. Check your connection, then try again.") }
    }

    @available(macOS 26, *)
    static func transcriber(_ locale: Locale) -> SpeechTranscriber {
        SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults, .fastResults], attributeOptions: [])
    }
}

/// Each utterance has its own analysis, so its end is the end of its results.
@available(macOS 26, *)
actor MacRecognizer: Recognizer {
    private struct Ear {
        let analyzer: SpeechAnalyzer
        let transcriber: SpeechTranscriber
        let input: AsyncStream<AnalyzerInput>.Continuation
        let converter: SoundConverter
    }

    private let language: String
    private let names: [String]
    private let output = AsyncThrowingStream<[RecognizerEvent], Error>.makeStream()
    private var next: Task<Ear, Error>?
    private var ear: Ear?
    /// Ends when the utterance before has its words, so they come in order.
    private var last: Task<Void, Never>?
    private var count = 0
    private var isOver = false

    init(language: String, names: [String]) { (self.language, self.names) = (language, names) }

    /// Loads the model, which takes a moment the first time.
    func open() async throws { _ = try await prepared().value }

    private func prepared() -> Task<Ear, Error> {
        if let next { return next }
        let task = Task { [language, names] in
            guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: language)) else {
                throw ProviderError.invalidConfig("This Mac cannot listen for that language.")
            }
            let transcriber = MacSpeech.transcriber(locale)
            let analyzer = SpeechAnalyzer(modules: [transcriber], options: .init(priority: .userInitiated, modelRetention: .processLifetime))
            guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
                throw ProviderError.invalidConfig("macOS has not finished getting this language.")
            }
            let context = AnalysisContext()
            context.contextualStrings = [.general: names]
            try await analyzer.setContext(context)
            try await analyzer.prepareToAnalyze(in: format)
            let (sound, input) = AsyncStream<AnalyzerInput>.makeStream()
            try await analyzer.start(inputSequence: sound)
            return Ear(analyzer: analyzer, transcriber: transcriber, input: input, converter: SoundConverter(to: format))
        }
        next = task
        return task
    }

    func hear(_ sound: Data) async throws {
        if ear == nil {
            let ready = try await prepared().value
            guard !isOver else { throw ProviderError.cancelled }
            next = nil
            ear = ready
            count += 1
            follow(ready, id: "\(count)", after: last)
            _ = prepared()
        }
        if let ear, let buffer = ear.converter.buffer(sound) { ear.input.yield(AnalyzerInput(buffer: buffer)) }
    }

    private func follow(_ ear: Ear, id: String, after before: Task<Void, Never>?) {
        let output = output.continuation
        output.yield([.soFar("", of: id)])
        last = Task {
            var sure = ""
            do {
                for try await result in ear.transcriber.results {
                    let text = String(result.text.characters)
                    if result.isFinal { sure += text }
                    output.yield([.soFar(result.isFinal ? sure : sure + text, of: id)])
                }
                await before?.value
                output.yield([.final(sure, of: id)])
            } catch {
                await before?.value
                output.yield([.cutOff(of: id)])
            }
        }
    }

    func endUtterance() async throws {
        guard let ear else { return }
        self.ear = nil
        ear.input.finish()
        // The next words must not wait for the end of these.
        Task { try? await ear.analyzer.finalizeAndFinishThroughEndOfInput() }
    }

    func news() async throws -> [RecognizerEvent] {
        if count == 0 { try await open() }
        for try await events in output.stream { return events }
        throw ProviderError.streamEnded
    }

    nonisolated func close() { Task { await stop() } }
    private func stop() async {
        guard !isOver else { return }
        isOver = true
        output.continuation.finish()
        let spare = next
        next = nil
        await ear?.analyzer.cancelAndFinishNow()
        ear = nil
        if let spare = try? await spare?.value { await spare.analyzer.cancelAndFinishNow() }
    }
}
