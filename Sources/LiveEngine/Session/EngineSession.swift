import AppKit
import LiveExecution
import Providers

/// One live session: it sees the display with the pointer, hears or reads the user, and works the Mac until `end()`.
/// The app starts it only on the user's own press.
public final class EngineSession {
    public enum Event: Sendable, Equatable {
        /// A task began, with the words so far.
        case working(String)
        /// The model's own short name for the task.
        case title(String)
        case finished, answered(String), asked(String)
        /// The task waits and can go on; `byUser` when the user pressed Esc.
        case paused(String, byUser: Bool)
        case stopped
        /// The session is over by itself: the picture, a permission or the account is gone.
        case ended(String)
        /// The user asked for the session to end.
        case hungUp
    }

    public enum Voice: Sendable {
        case listening, speaking, transcribing, unheard
        /// Without a reason it was the microphone. `hadAnswered`: the recognizer had worked before.
        case failed(ProviderError?, hadAnswered: Bool)
    }

    public var onEvent: (Event) -> Void = { _ in }
    public var settings: EngineSettings { didSet { desktop?.settings = settings } }
    public private(set) var isWorking = false
    /// The user is writing to the session. Nothing is sent to the Mac meanwhile, and what the microphone hears is not taken for
    /// a request. The task goes on from a new picture afterwards.
    public var isTyping = false {
        didSet {
            guard isTyping != oldValue, !isOver else { return }
            interaction.isTyping = isTyping
            EngineDesktopInput.isUserWriting = isTyping
            EngineTrace.record("field", ["writing": "\(isTyping)"])
            if isTyping, let desktop, desktop.running { desktop.userStepped() }
        }
    }
    /// When the user last clicked, or pressed a key with Command or Control.
    public var lastUserPress: ContinuousClock.Instant? { interaction.lastPress }
    /// The user talks to the session, also while a lost microphone is opened again. Answers are only spoken then.
    public var isVoiceOn = false { didSet { desktop?.isVoiceOn = isVoiceOn } }
    /// The coding agents' news the user was shown last.
    public var reminders: [EngineReminder] = [] { didSet { desktop?.reminders = reminders } }
    /// The display the picture shows.
    public var displayID: CGDirectDisplayID? { window.screenID }
    /// The model has put words on the screen, so its answer need not be shown twice.
    public var hasWordsOnScreen: Bool { desktop?.annotations.showsCard == true }
    /// What the model is told with every request.
    public static func instructions(for settings: EngineSettings) -> String { EngineInstructions.text(settings) }

    private let config: ProviderConfig
    private let hasVoice: Bool
    private let provider: EngineProvider
    private let window: EngineWindow
    private let interaction = EngineInteraction()
    private var desktop: EngineDesktop?
    private var ears: [ObjectIdentifier: EngineEar] = [:]
    private let reply: EngineReplyVoice
    private var supervision: Task<Void, Never>?
    private var isOver = false
    private weak var trace: (any EngineTraceSink)?

    /// Without `hearing` the user only types, and answers are only shown.
    public init(config: ProviderConfig, hearing: Hearing? = nil, settings: EngineSettings, trace: (any EngineTraceSink)? = nil) {
        // OpenAI also speaks. With any other recognizer this Mac reads the answers.
        let speaks = hearing?.service == .openAI
        let provider = EngineProvider(config, voiceKey: speaks ? hearing?.key : nil)
        self.config = config
        window = EngineWindow(grid: config.grid)
        hasVoice = hearing != nil
        self.provider = provider
        reply = EngineReplyVoice(fetch: { speaks ? provider.speech($0) : MacVoice.speech($0) })
        self.settings = settings
        self.trace = trace
        reply.onWords = { [weak self] words in self?.ears.values.forEach { $0.sounding = words } }
    }

    nonisolated deinit {}

    /// Nothing is sent to the Mac before the user gives a task.
    public func start() async throws {
        EngineTrace.sink = trace
        // Its check of the connection runs while the picture starts.
        let config = config, settings = settings
        async let ready = EngineReadyLine.shared.take(config, settings: settings)
        do {
            try await window.start()
            guard !isOver else { throw CancellationError() }
            try? FileManager.default.createDirectory(at: settings.saveFolder, withIntermediateDirectories: true)
            interaction.onInput = { [weak self] in self?.take($0) }
            guard interaction.install() else {
                throw DisplayComputer.Failure(code: "accessibility_permission_required", message: "Enable Accessibility.")
            }
            let desktop = EngineDesktop(provider: provider, window: window, settings: settings)
            self.desktop = desktop
            desktop.isVoiceOn = isVoiceOn
            desktop.reminders = reminders
            interaction.onOwnWindow = { [weak desktop] in
                let note = "That input reached an Open Voice Cursor window, which the picture leaves out, and was not "
                    + "carried out."
                if let desktop, desktop.receipts.last != note { desktop.receipts.append(note) }
            }
            bind(desktop)
            let line = await ready
            EngineTrace.record("connection", ["ready": "\(line != nil)", "prepared": "\(line?.response != nil)"])
            try await desktop.connect(ready: line)
        } catch {
            end()
            throw error
        }
        guard !isOver else { throw CancellationError() }
        supervision = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                guard let self, !Task.isCancelled else { return }
                do { try self.window.check() } catch { return self.finish(.ended(Self.reason(error))) }
                self.desktop?.sample()
                await self.window.followPointer()
            }
        }
    }

    public func end() {
        guard !isOver else { return }
        isOver = true
        isWorking = false
        supervision?.cancel()
        EngineDesktopInput.isUserWriting = false
        interaction.remove()
        reply.stop()
        for ear in ears.values { ear.stop() }
        ears = [:]
        desktop?.interrupt()
        desktop?.reset()
        if let agents = desktop?.agents { Task { await agents.close() } }
        desktop = nil
        window.stop()
        provider.close()
    }

    // MARK: Tasks

    /// Typed words. During a task they join it as the user's next line, as spoken ones do.
    public func submit(_ text: String) {
        guard let desktop, !text.isEmpty else { return }
        EngineTrace.record("typed", ["text": text, "running": "\(desktop.running)"])
        if desktop.running {
            desktop.receiveSpeechOnset()
            desktop.recognize(text)
        } else {
            desktop.submit(text)
        }
    }

    /// Reads news of the app aloud, when answers are read aloud and nothing else goes on.
    public func say(_ words: String) {
        guard let desktop, !isOver, !isTyping, hasVoice, desktop.readsAloud, !desktop.running, reply.words == nil else { return }
        reply.say(words)
    }

    /// Ends the task for good. The session goes on.
    public func stop() {
        guard let desktop else { return }
        let wasOpen = desktop.running || desktop.goals.canResume
        revoke()
        desktop.abandonGoal()
        if wasOpen { onEvent(.stopped) }
    }

    /// Goes on with the task the user interrupted last, from a new picture. Nothing queued before is sent.
    public func resume() {
        guard let desktop, desktop.goals.canResume, let target = desktop.goals.queued.last?.id else { return }
        revoke()
        if let goal = desktop.resumeGoal(target) { desktop.submit(goal) }
    }

    private func revoke() {
        reply.stop()
        desktop?.pauseGoal()
        desktop?.revoke()
        for ear in ears.values { ear.discard() }
        isWorking = false
    }

    private func take(_ input: DesktopSessionPolicy.Input) {
        guard let desktop else { return }
        if input == .pointer {
            desktop.annotations.hover(at: NSEvent.mouseLocation)
            // Clicks and drags wait until the user's pointer is still; the reply goes on.
            if desktop.running { desktop.pointerMovedAt = .now }
            return
        }
        switch interaction.handle(input) {
        case .listen: return
        case .end: finish(.hungUp)
        case .stopTask: stop()
        case .interrupt:
            guard input == .escape else {
                // The user's own hand does not end the task. The rest of the reply is dropped, and the model goes on from
                // what it sees once the hand is still.
                if desktop.running { desktop.userStepped() }
                return
            }
            // Also without a task: what is being said or read aloud ends here.
            let wasRunning = desktop.running
            revoke()
            if wasRunning { onEvent(.paused("You pressed Esc.", byUser: true)) }
        }
    }

    private func bind(_ desktop: EngineDesktop) {
        desktop.onRefused = { [weak self] in self?.finish(.ended($0)) }
        desktop.onTask = { [weak self] in self?.onEvent(.title($0)) }
        desktop.onLiveOutput = { [weak self, weak desktop] output in
            guard let self, let desktop, self.desktop === desktop else { return }
            switch output {
            case .working:
                isWorking = true
                onEvent(.working(desktop.request))
            case .interrupted(let reason):
                isWorking = false
                onEvent(.paused(reason, byUser: false))
            case .ready(let answer, let aloud):
                isWorking = false
                if desktop.hangupRequested { return finish(.hungUp) }
                guard let answer, !answer.isEmpty else { return onEvent(.finished) }
                onEvent(desktop.asking ? .asked(answer) : .answered(answer))
                if aloud, hasVoice, desktop.readsAloud { reply.say(answer) }
            }
        }
    }

    private func finish(_ last: Event) {
        guard !isOver else { return }
        end()
        onEvent(last)
    }

    private static func reason(_ error: Error) -> String {
        (error as? DisplayComputer.Failure)?.code == "permission_lost"
            ? "Screen Recording or Accessibility was turned off." : "The picture of the screen stopped."
    }

    // MARK: Voice

    /// Opens a microphone. The words count from the first one, also during a task.
    public func listen(source: any AudioSource = Microphone(), connect: @escaping () throws -> any Recognizer,
                       onLevel: @escaping (Double) -> Void = { _ in },
                       onVoice: @escaping (Voice) -> Void) throws -> OpenMicrophone {
        let ear = EngineEar(source: source, connect: connect)
        let id = ObjectIdentifier(ear)
        ear.onSpeech = { [weak self] in
            onVoice(.speaking)
            guard let self, !isTyping else { return }
            desktop?.receiveSpeechOnset()
        }
        ear.onPreview = { [weak self] in self?.desktop?.hear($0) }
        ear.onEnding = { [weak self] in
            onVoice(.transcribing)
            self?.desktop?.speechBoundary()
        }
        ear.onCommand = { [weak self] in
            onVoice(.listening)
            guard let self, !isTyping else { return }
            desktop?.recognize($0)
        }
        ear.onIncomplete = { [weak self] in
            onVoice(.unheard)
            onVoice(.listening)
            self?.desktop?.plans.forget()
        }
        ear.onFailure = { [weak self] why, hadAnswered in
            self?.ears[id] = nil
            onVoice(.failed(why, hadAnswered: hadAnswered))
        }
        ear.onBargeIn = { [weak self] in self?.reply.stop() }
        ear.sounding = reply.words
        ear.onLevel = onLevel
        try ear.start()
        ears[id] = ear
        return OpenMicrophone(close: { [weak self] in
            await ear.finish()
            self?.ears[id] = nil
        }, cancel: { [weak self] in
            ear.stop()
            self?.ears[id] = nil
        })
    }

    /// An open microphone.
    public struct OpenMicrophone {
        /// Closes it at once and returns when the words said before are in.
        public let close: () async -> Void
        /// Closes it, and nothing more is heard from it.
        public let cancel: () -> Void
    }
}
