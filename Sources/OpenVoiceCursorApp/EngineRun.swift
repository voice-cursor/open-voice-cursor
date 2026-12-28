import AppKit
import LiveBrain
import LiveEngine
import MacDesktop
import Providers
import OpenVoiceCursorCore

/// A live session of the app: the engine and the way their news reaches the app.
@MainActor final class EngineRun: LiveRun {
    private let session: EngineSession
    private let callbacks: LiveCallbacks
    private let recorder: EngineRecorder
    private var takeover: Takeover?
    private var hearing: Hearing?
    /// Counts tasks, so the app drops late news of an older one.
    private var run = 0
    private var handsFree: EngineSession.OpenMicrophone?
    /// Hands-free turned off, with a sentence still on its way.
    private var closing: Task<Void, Never>?
    /// Hands-free that was lost, on its way back.
    private var reopening: Task<Void, Never>?
    private var closed = false

    static func make(_ request: LiveRequest, callbacks: LiveCallbacks) async throws -> EngineRun {
        let config = request.config, recording = request.recording
        guard (try? config.validate()) != nil else { throw Rejection.unavailable }
        var settings = EngineSettings(model: config.model, effort: config.effort.rawValue)
        settings.take(request.preferences)
        settings.languages = SpeechHints.languageNames()
        let recorder = EngineRecorder(SessionRecorder(toggle: recording, trace: nil, model: config.model), toggle: recording,
                                      history: request.history)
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

    /// The engine keeps its connection open and opens a lost one again by itself.
    func openConnection() {}
    func apply(_ preferences: Preferences) { session.settings.take(preferences) }
    func setTyping(_ typing: Bool) { session.isTyping = typing }
    var displayID: CGDirectDisplayID? { session.displayID }
    func submit(_ text: String, sentAt: Double) { if !closed { session.submit(text) } }
    func stop() { session.stop() }
    func continueTask() { if !closed { session.resume() } }

    private func report(_ event: EngineSession.Event) {
        switch event {
        case .working(let words):
            run += 1
            recorder.log.begin(words)
            send(.instruction, note: words)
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
            if byUser { send(.stopped, reason: .takeoverEscape) } else { send(.failed, note: reason) }
        case .stopped:
            recorder.log.end(.stopped)
            send(.stopped, reason: .cancelled)
        case .ended(let reason): callbacks.onEnded(reason)
        case .hungUp: callbacks.onEnded(nil)
        }
    }

    private func send(_ kind: LabEvent.Kind, reason: Rejection? = nil, note: String? = nil) {
        callbacks.onEvent(LabEvent(kind, run: run, reason: reason, note: note))
    }

    // MARK: Hands-free

    func startVoice(_ hearing: Hearing, onStatus: @escaping @Sendable (VoiceStatus) -> Void) async throws {
        stopVoice()
        guard !closed else { throw CancellationError() }
        self.hearing = hearing
        try openHandsFree(onStatus)
        session.isVoiceOn = true
        onStatus(.listening)
    }

    private func openHandsFree(_ onStatus: @escaping @Sendable (VoiceStatus) -> Void) throws {
        handsFree = try listen(onStatus: { [weak self] status in
            if status == .failed { self?.reopen(onStatus) } else { onStatus(status) }
        })
    }

    /// The connection to the recognizer or the microphone dropped. It is opened again, a few times with a growing pause,
    /// before the session goes on without a voice.
    private func reopen(_ onStatus: @escaping @Sendable (VoiceStatus) -> Void) {
        handsFree = nil
        guard !closed else { return }
        onStatus(.reconnecting)
        reopening = Task { [weak self] in
            for attempt in 1...5 {
                try? await Task.sleep(for: .milliseconds(400 * attempt))
                guard let self, !Task.isCancelled, !closed else { return }
                guard Permissions.mayUseMicrophone else { break }
                if (try? openHandsFree(onStatus)) != nil { return onStatus(.listening) }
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

    private func listen(onStatus: @escaping @MainActor (VoiceStatus) -> Void) throws -> EngineSession.OpenMicrophone {
        guard let hearing else { throw ProviderError.missingKey }
        let level = callbacks.onAudioLevel
        return try session.listen(connect: { try hearing.recognizer(SpeechHints.recognizer()) }, onLevel: { level(min(1, $0)) }, onVoice: { voice in
            switch voice {
            case .listening: onStatus(.listening)
            case .speaking: onStatus(.speaking)
            case .transcribing: onStatus(.transcribing)
            case .unheard: onStatus(.unheard)
            case .failed: onStatus(.failed)
            }
        })
    }

    // MARK: Input

    /// Ends the session when macOS no longer lets it see the user's input. The engine handles that input itself.
    private func watchInput() throws {
        let sink = EventSink()
        // The monitor tells the engine's events from the user's by this mark.
        SyntheticEvent.marker = sink.marker
        let target = Monitor { [weak self] in
            self?.lost()
        }
        let takeover = Takeover()
        try takeover.start(target: target, sink: sink)
        self.takeover = takeover
    }

    private func lost() {
        guard !closed else { return }
        callbacks.onEnded("Watching for Esc stopped. Check Accessibility.")
    }

    func shutdown() async {
        guard !closed else { return }
        closed = true
        takeover?.stop()
        takeover = nil
        reopening?.cancel()
        handsFree = nil
        session.end()
        await recorder.close()
    }

    /// Called on the thread of the input monitor, which must not wait.
    private final class Monitor: TakeoverTarget, @unchecked Sendable {
        private let onLost: @MainActor () -> Void

        init(onLost: @escaping @MainActor () -> Void) { self.onLost = onLost }

        func talk(_ gesture: TalkGesture) {}

        /// The engine sees Esc for itself.
        func stop(_ reason: String) {
            guard reason == Rejection.listeningLost.rawValue else { return }
            DispatchQueue.main.async { [self] in MainActor.assumeIsolated { onLost() } }
        }
    }
}

/// Takes down what a session did. The workbench shows it from memory; it goes to disk only while the user has recording on.
@MainActor final class EngineRecorder: EngineTraceSink {
    let log: TaskLog
    private let recorder: SessionRecorder

    init(_ recorder: SessionRecorder, toggle: RecordingSwitch, history: TaskHistory) {
        self.recorder = recorder
        log = TaskLog(history: history, recording: toggle) { recorder.keep($0, name: $1) }
    }

    var isOn: Bool { true }
    func record(_ kind: String, _ fields: [String: String]) {
        log.note(kind, fields)
        recorder.note(kind, fields)
    }
    func picture(_ jpeg: Data) -> String {
        let name = log.picture(jpeg)
        recorder.keep(jpeg, name: name)
        return name
    }
    func close() async {
        log.finish()
        let recorder = recorder
        await Task.detached { recorder.flush() }.value
    }
}

extension EngineSettings {
    /// What can change while a session runs.
    @MainActor mutating func take(_ preferences: Preferences) {
        fastTier = preferences.fast
        instructions = preferences.instructions
        readAloud = preferences.readAloud
        ownShortcut = Shortcut.effective(preferences.shortcuts.switchMode).map {
            Chord(code: CGKeyCode($0.code), flags: CGEventFlags(rawValue: UInt64($0.flags.rawValue)))
        }
        switch preferences.actionSpeed {
        case .fast: pace = .fast
        case .normal: pace = .normal
        case .slow: pace = .slow
        }
    }
}
