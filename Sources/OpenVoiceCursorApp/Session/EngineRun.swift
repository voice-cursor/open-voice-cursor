import AppKit
import LiveEngine
import MacDesktop
import Providers

/// A live session of the app: the engine and the way their news reaches the app.
@MainActor final class EngineRun: LiveRun {
    private let session: EngineSession
    private let callbacks: LiveCallbacks
    private let recorder: EngineRecorder
    private let monitor = InputMonitor()
    private var hearing: Hearing?
    /// Counts tasks, so the app drops late news of an older one.
    private var run = 0
    private var handsFree: EngineSession.OpenMicrophone?
    /// Hands-free turned off, with a sentence still on its way.
    private var closing: Task<Void, Never>?
    /// Hands-free that was lost, on its way back.
    private var reopening: Task<Void, Never>?
    /// How often in a row hands-free was lost before its service had answered.
    private var losses = 0
    private var closed = false

    static func make(_ request: LiveRequest, callbacks: LiveCallbacks) async throws -> EngineRun {
        let config = request.config, recording = request.recording
        try config.validate()
        var settings = EngineSettings(model: config.model, effort: config.effort.rawValue)
        settings.take(request.preferences)
        settings.languages = SpeechHints.languageNames()
        let recorder = EngineRecorder(SessionRecorder(toggle: recording, model: config.model), toggle: recording,
                                      history: request.history, service: config.service)
        let session = EngineSession(config: config, hearing: request.hearing, settings: settings, trace: recorder)
        let run = EngineRun(session: session, recorder: recorder, callbacks: callbacks)
        do {
            try await session.start()
            try run.watchInput()
        } catch {
            await run.shutdown()
            throw error
        }
        return run
    }

    init(session: EngineSession, recorder: EngineRecorder, callbacks: LiveCallbacks) {
        (self.session, self.recorder, self.callbacks) = (session, recorder, callbacks)
        session.onEvent = { [weak self] in self?.report($0) }
    }

    // MARK: Tasks

    func apply(_ preferences: Preferences) { session.settings.take(preferences) }
    func setReminders(_ reminders: [EngineReminder]) { session.reminders = reminders }
    func say(_ words: String) { if !closed { session.say(words) } }
    func setTyping(_ typing: Bool) { session.isTyping = typing }
    var lastUserPress: ContinuousClock.Instant? { session.lastUserPress }
    var displayID: CGDirectDisplayID? { session.displayID }
    func submit(_ text: String) { if !closed { session.submit(text) } }
    func stop() { session.stop() }
    func continueTask() { if !closed { session.resume() } }

    private func report(_ event: EngineSession.Event) {
        switch event {
        case .working(let words):
            run += 1
            recorder.log.begin(words)
            send(.started, note: words)
        case .title(let title): send(.titled, note: title)
        case .finished:
            recorder.log.end(.finished)
            send(.finished)
        case .answered(let text):
            recorder.log.end(.finished, note: text)
            // Words the model has put on the screen are the answer the user reads. The panel does not repeat them.
            if session.hasWordsOnScreen { send(.finished) } else { send(.answered, note: text) }
        case .asked(let text):
            recorder.log.end(.asked, note: text)
            send(.asked, note: session.hasWordsOnScreen ? nil : text)
        case .paused(let reason, let byUser):
            recorder.log.end(byUser ? .paused : .failed, note: reason)
            // Esc can be followed by Continue; so can a task that lost its connection.
            send(byUser ? .paused : .failed, note: reason)
        case .stopped:
            recorder.log.end(.stopped)
            send(.stopped)
        case .ended(let reason): callbacks.onEnded(reason)
        case .hungUp: callbacks.onEnded(nil)
        }
    }

    private func send(_ kind: SessionEvent.Kind, note: String? = nil) {
        callbacks.onEvent(SessionEvent(kind, run: run, note: note))
    }

    // MARK: Hands-free

    func startVoice(_ hearing: Hearing, onStatus: @escaping @Sendable (VoiceStatus) -> Void) async throws {
        stopVoice()
        guard !closed else { throw CancellationError() }
        (self.hearing, losses) = (hearing, 0)
        try openHandsFree(onStatus)
        session.isVoiceOn = true
        onStatus(.listening)
    }

    private func openHandsFree(_ onStatus: @escaping @Sendable (VoiceStatus) -> Void) throws {
        handsFree = try listen(onStatus: onStatus, onLoss: { [weak self] why, hadAnswered in self?.lost(why, hadAnswered, onStatus) })
    }

    /// The connection to the recognizer or the microphone dropped. It is opened again, a few times with a growing pause,
    /// before the session goes on without a voice. A key that is refused stays refused.
    private func lost(_ why: ProviderError?, _ hadAnswered: Bool, _ onStatus: @escaping @Sendable (VoiceStatus) -> Void) {
        handsFree = nil
        reopening?.cancel()
        guard !closed else { return }
        if let why, [.unauthorized, .forbidden, .modelNotFound, .quotaExceeded].contains(why) {
            session.isVoiceOn = false
            return onStatus(.refused)
        }
        if hadAnswered { losses = 0 }
        onStatus(.reconnecting)
        reopening = Task { [weak self] in
            while let self, losses < 5 {
                losses += 1
                try? await Task.sleep(for: .milliseconds(400 * losses))
                guard !Task.isCancelled, !closed else { return }
                guard Permissions.mayUseMicrophone else { break }
                guard (try? openHandsFree(onStatus)) != nil else { continue }
                // The service answers only now. One that drops the line at once is not shown as listening.
                try? await Task.sleep(for: .seconds(1))
                return Task.isCancelled ? () : onStatus(.listening)
            }
            guard !Task.isCancelled else { return }
            self?.session.isVoiceOn = false
            onStatus(.failed)
        }
    }

    /// A sentence said before is still taken in; nothing said afterwards is heard.
    func stopVoice() {
        session.isVoiceOn = false
        reopening?.cancel()
        reopening = nil
        guard let open = handsFree else { return }
        handsFree = nil
        closing = Task { await open.close() }
    }

    private func listen(onStatus: @escaping @MainActor (VoiceStatus) -> Void,
                        onLoss: @escaping @MainActor (ProviderError?, _ hadAnswered: Bool) -> Void) throws -> EngineSession.OpenMicrophone {
        guard let hearing else { throw ProviderError.missingKey }
        let level = callbacks.onAudioLevel
        return try session.listen(connect: { try hearing.recognizer(SpeechHints.recognizer()) }, onLevel: { level(min(1, $0)) }, onVoice: { voice in
            switch voice {
            case .listening: onStatus(.listening)
            case .speaking: onStatus(.speaking)
            case .transcribing: onStatus(.transcribing)
            case .unheard: onStatus(.unheard)
            case .failed(let why, let hadAnswered): onLoss(why, hadAnswered)
            }
        })
    }

    // MARK: Input

    /// Ends the session when macOS no longer lets it see the user's input. The engine handles that input itself.
    private func watchInput() throws {
        try monitor.start { [weak self] in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.lost() } }
        }
    }

    private func lost() {
        guard !closed else { return }
        callbacks.onEnded("Watching for Esc stopped. Check Accessibility.")
    }

    func shutdown() async {
        guard !closed else { return }
        closed = true
        monitor.stop()
        reopening?.cancel()
        handsFree = nil
        session.end()
        await recorder.close()
    }
}
