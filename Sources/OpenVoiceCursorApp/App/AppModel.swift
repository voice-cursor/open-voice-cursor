import AppKit
import LiveEngine
import Providers

/// App state. A session starts only on the user's own press, on the voice button, by sending a request or with the shortcut,
/// and every start or end begins a new generation, so anything from an older one is dropped.
@MainActor final class AppModel: ObservableObject {
    enum Mode: Equatable { case idle, live }
    enum Vision: Equatable { case unchecked, checking, passed, failed(String) }
    /// Live capture state of an in-flight spoken utterance, separate from `hud.phase` so noise does not erase status cards.
    enum VoiceActivity: Equatable { case idle, speaking, transcribing }
    /// What a session opens with.
    enum Input: Equatable { case voice, typing }
    /// What keeps a session from starting, and where the user can see to it.
    enum Missing: Equatable { case model, voice, access }

    @Published private(set) var mode: Mode = .idle
    @Published private(set) var hud = HUDState()
    /// Starts from the model and effort kept from the last launch; setting it in `init` changes nothing else.
    @Published var draft: ProviderDraft { didSet { if draft != oldValue { draftChanged(from: oldValue) } } }
    @Published private(set) var permissions: [Permission: Bool] = [:]
    @Published private(set) var vision: Vision = .unchecked
    @Published private(set) var notice: String?
    /// Hands-free: the microphone stays open. Only ever the user's own choice, so a session starts without it.
    @Published private(set) var talking = false
    /// Voice was asked for, and macOS has not answered the microphone question yet. The microphone is still closed.
    @Published private(set) var talkPending = false
    @Published private(set) var starting = false
    /// From the press that asks for a session until it runs or does not. Includes the checks before it.
    @Published private(set) var opening = false
    /// The services are being asked whether they take their keys, and a start waits for it.
    @Published private(set) var isCheckingKey = false
    /// Why the last press did not start a session.
    @Published private(set) var missing: Missing?
    /// The service said no to the key itself, so trying again does not help.
    @Published private(set) var isKeyRefused = false
    /// The user has been through the setup before. What stops working later is asked for by itself.
    private(set) var wasSetUp: Bool
    /// Hands-free lost its connection and is being opened again. Nothing is heard meanwhile.
    @Published private(set) var reconnecting = false
    /// Records subsequent tasks locally while turned on. Stays as the user left it, off until then.
    @Published private(set) var isRecording: Bool
    /// Live microphone RMS level (0...1) while listening.
    @Published private(set) var audioLevel: Double = 0
    /// Whether the user is actively speaking or a spoken utterance is being transcribed.
    @Published private(set) var voiceActivity: VoiceActivity = .idle

    let recording = RecordingSwitch()
    /// Every setting as it holds now.
    @Published private(set) var preferences: Preferences
    /// The settings file cannot be read, so what is changed here is not saved.
    @Published private(set) var preferencesProblem: String?
    /// The user's shell exports a key they have not chosen yet.
    @Published private(set) var foundKey = false
    private var shellKey: String?
    let keys = KeyCheck()
    let history = TaskHistory()
    let updates: UpdateCheck

    private(set) var generation = 0
    /// The latest request to start a session. One still waiting for a permission is dropped when this moves on.
    private var attempt = 0
    /// The latest model check. Editing the key or model voids an older one, even if the old text comes back.
    private var visionCheck = 0
    /// The latest press of Talk, on or off. Whatever an older one still delivers is dropped.
    private var talkRequest = 0
    private var live: LiveRun?
    private var handsFreeVoice: VoiceActivity = .idle
    /// The last session on its way out.
    private var ending: Task<Void, Never>?
    /// The permission the last try to start a session stopped at.
    private var missingForExecute: Permission?
    /// Asked for since launch and still off. macOS shows its question only once.
    @Published private var refused: Set<Permission> = []
    let backend: Backend
    /// The services to choose from, and what is known about each.
    private(set) lazy var board = ServiceBoard(model: self)
    /// The same for the voice model.
    private(set) lazy var voices = VoiceBoard(model: self)
    /// The sessions of the coding agents.
    private(set) lazy var agents = AgentBoard(model: self)
    private(set) lazy var reminders = AgentReminders(model: self)
    /// There is something to turn the user's voice into words. Without it every way into voice is off.
    @Published private(set) var canSpeak = false
    /// How the checked model names places in a picture.
    private var grid = PictureGrid.pixels

    /// Creating the model never asks for a permission, reads the Keychain or opens a connection; `loadSavedKey` reads it.
    init(backend: Backend, version: String = BuildInfo.version) {
        self.backend = backend
        let preferences = backend.preferences
        self.preferences = preferences
        wasSetUp = backend.checkedModel != nil && preferences.voice != nil
        updates = UpdateCheck(installed: version) { try await backend.latestRelease() }
        preferencesProblem = backend.preferencesProblem
        draft = ProviderDraft(service: preferences.service, model: preferences.model, effort: preferences.effort)
        isRecording = preferences.recordSessions
        recording.isOn = isRecording
        backend.onPreferences = { [weak self] in self?.readPreferences() }
        refreshVoice()
    }

    // MARK: Settings

    /// The one way a setting changes from inside the app. It holds at once, also for a running session, and is saved.
    func change(_ edit: (inout Preferences) -> Void) {
        var next = preferences
        edit(&next)
        guard next != preferences else { return }
        let hasNewInstructions = next.codingAgents != preferences.codingAgents
        preferences = next
        backend.preferences = next
        preferencesProblem = backend.preferencesProblem
        refreshVoice()
        live?.apply(next)
        // The connection that is held ready carries the instructions.
        if hasNewInstructions { warmUp() }
    }

    /// Takes over the settings file after an editor or the JSON page saved it.
    private func readPreferences() {
        let next = backend.preferences
        preferencesProblem = backend.preferencesProblem
        guard next != preferences else { return }
        preferences = next
        adopt()
        refreshVoice()
        live?.apply(next)
    }

    /// Brings what is kept beside the settings in line with them.
    func adopt() {
        let next = preferences
        let service = next.service
        if service != draft.service || next.model != draft.model || next.effort != draft.effort.rawValue {
            // A new model is checked before it is used. A key never goes from one service to another.
            var draft = ProviderDraft(service: service, model: next.model, effort: next.effort)
            draft.key = service == self.draft.service ? self.draft.key : backend.savedKey(service) ?? ""
            self.draft = draft
        }
        (isRecording, recording.isOn) = (next.recordSessions, next.recordSessions)
    }

    /// Takes the text of the settings file, or says what is wrong with it.
    func savePreferences(_ text: String) -> String? {
        let problem = backend.savePreferences(text)
        if problem == nil { readPreferences() }
        return problem
    }

    func preferencesFile() -> URL { backend.preferencesFile() }

    /// Also mends a settings file that cannot be read.
    func resetPreferences() { _ = savePreferences(Preferences().text) }

    func setTyping(_ typing: Bool) {
        live?.setTyping(typing)
    }
    /// What the user was told about their agents, for the session that runs. It is not said into the user's own words.
    func pass(_ news: [EngineReminder], aloud: String?) {
        live?.setReminders(news)
        if let aloud, voiceActivity == .idle { live?.say(aloud) }
    }

    var displayID: CGDirectDisplayID? { live?.displayID }
    var lastUserPress: ContinuousClock.Instant? { live?.lastUserPress }

    /// The key saved after an earlier check, once at launch. A key typed since then wins.
    func loadSavedKey() {
        defer { refreshVoice() }
        guard draft.key.isEmpty else { return }
        let saved = backend.savedKey(draft.service)
        guard saved != nil || !draft.service.needsKey else { return }
        draft.key = saved ?? ""
        // A key is only saved once it has passed, so the same model needs no second check. `checkKeys` sees to one that was taken
        // back since.
        if backend.checkedModel == draft.checkName {
            grid = backend.checkedGrid
            vision = .passed
        }
        warmUp()
    }

    /// Looks for a key to offer when none is known.
    func lookForKey() async {
        guard draft.service == .openAI, draft.resolvedKey(environment: environment) == nil, shellKey == nil, let key = await backend.shellKey() else { return }
        (shellKey, foundKey) = (key, true)
    }

    /// The user's own press. From here on it is like a pasted key: checked, then kept in the Keychain.
    func useFoundKey() async {
        guard let shellKey else { return }
        draft.key = shellKey
        await verifyModel()
    }

    var environment: [String: String] { backend.environment }
    var hasLive: Bool { live != nil }
    var canTakeTask: Bool { hasLive }
    /// A session that still works is ended first, so its start is never pressed twice by accident.
    var canStart: Bool { vision == .passed && !starting && !canTakeTask }
    var hasRequiredAccess: Bool { Permission.required.allSatisfy { permissions[$0] == true } }
    /// A key that has not failed counts, also one from the environment that the first start still checks. A model on a server
    /// without a key counts once it has passed.
    var isModelReady: Bool {
        guard draft.isConnected(environment: environment) else { return false }
        if case .failed = vision { return false }
        return draft.service.needsKey || vision == .passed || backend.checkedModel == draft.checkName
    }
    /// What the user has to see to before a session can start. A permission nobody has looked at yet is not missing.
    var setupNeeded: SetupStep? {
        if !isModelReady { return .model }
        if preferences.voice == nil { return .voice }
        return Permission.required.contains { permissions[$0] == false } ? .access : nil
    }
    /// The user is busy with Open Voice Cursor, by task or by voice, so nothing may take the keyboard.
    var isBusy: Bool { hud.isActive || talking || talkPending }
    /// Also a paused task can be dropped for good.
    var canStop: Bool { hud.isActive || hud.phase == .paused }
    var canContinue: Bool { canTakeTask && hud.isResumable }

    // MARK: Permissions and model check

    @discardableResult
    func check(_ permission: Permission, request: Bool) async -> Bool {
        let granted = await backend.check(permission, request: request)
        permissions[permission] = granted
        if granted { refused.remove(permission) } else if request || backend.isRefused(permission) { refused.insert(permission) }
        return granted
    }

    func wasRefused(_ permission: Permission) -> Bool { refused.contains(permission) }

    /// Looks without prompting, also at what was already known: the user may just be back from System Settings.
    func refreshPermissions() async {
        for permission in Permission.allCases { await check(permission, request: false) }
        if mode == .live, let lost = Permission.required.first(where: { permissions[$0] != true }) {
            // Giving it back later must not bring a session back that the user has not started again.
            endSession()
            notice = "\(lost.title) was turned off, so the session ended."
        } else if let missing = missingForExecute, permissions[missing] == true, notice == Self.executeNeeds(missing) {
            notice = "\(missing.title) is on. Start again when you are ready."
        }
    }

    func openSettings(for permission: Permission) {
        backend.openSettings(for: permission)
    }

    /// A session keeps the key, model and effort it started with, so changing any of them ends it at once.
    private func draftChanged(from old: ProviderDraft) {
        defer { refreshVoice() }
        if draft.model != old.model || draft.effort != old.effort || draft.service.id != old.service.id {
            change { ($0.provider, $0.model, $0.effort) = (draft.service.id, draft.model, draft.effort.rawValue) }
        }
        visionCheck += 1
        attempt += 1
        // The check does not use the effort, so its result still counts and is not paid for twice. One under way is dropped.
        let effortOnly = draft.key == old.key && draft.model == old.model && draft.service == old.service
        if !effortOnly || vision == .checking { vision = .unchecked }
        if !effortOnly {
            isKeyRefused = false
            if missing == .model { (missing, notice) = (nil, nil) }
        }
        guard mode == .live else { return }
        endSession()
        notice = (effortOnly ? "The reasoning effort changed" : "The key or model changed") + ", so the session ended. "
            + "Start again to go on."
    }

    /// Changing the effort would throw away a check or a start that is under way, which may have cost money already.
    var canChangeEffort: Bool { vision != .checking && !starting }

    func verifyModel() async {
        visionCheck += 1
        let check = visionCheck
        let current = generation
        switch draft.config(environment: backend.environment) {
        case .failure(let problem):
            vision = .failed(problem.message)
        case .success(let config):
            vision = .checking
            let outcome: Vision
            var found = PictureGrid.pixels, isRefused = false
            do {
                found = try await backend.checkVision(config)
                outcome = .passed
            } catch {
                isRefused = ProviderError.from(error) == .unauthorized
                outcome = .failed(isRefused ? Self.refused(config.service) : "\(Self.describe(error)).")
            }
            guard check == visionCheck else { return }
            (vision, isKeyRefused) = (outcome, isRefused)
            if outcome == .passed {
                // Only a pasted key that works is kept; one from the launch environment stays there.
                grid = found
                remember()
                modelWorks()
                if current == generation { warmUp() }
            } else if mode == .live {
                endSession()
                notice = "The model check failed, so the session ended."
            }
        }
    }

    /// Keeps a pasted key that works, and that this model passed. A key from the launch environment stays there.
    private func remember() {
        let typed = draft.key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty || !draft.service.needsKey else { return }
        if !typed.isEmpty { backend.saveKey(typed, for: draft.service) }
        refreshVoice()
        (backend.checkedModel, backend.checkedGrid) = (draft.checkName, grid)
    }

    static func refused(_ service: ModelService) -> String { "\(service.name) did not accept this key." }

    /// Nothing said about the key or the model before is true any more.
    private func modelWorks() {
        if let key = draft.resolvedKey(environment: environment) { keys.take(.init(draft.service, key: key)) }
        if missing == .model { (missing, notice) = (nil, nil) }
        board.works(draft.service)
        voices.works(draft.service)
    }

    /// The voice model was tried and took its key.
    func voiceWorks() {
        if let hearing { keys.take(.init(hearing)) }
        if missing == .voice { (missing, notice) = (nil, nil) }
    }

    func finishSetup() { wasSetUp = true }

    /// Takes over a model that has just passed its check. A session on the old one ends.
    func use(_ next: ProviderDraft, grid: PictureGrid) {
        draft = next
        (self.grid, vision) = (grid, .passed)
        remember()
        modelWorks()
        warmUp()
    }

    // MARK: Session

    /// The user's own press on the voice button, on Send or on the shortcut. Sees to everything a session needs, one question
    /// at a time, and says what is missing when it cannot start. Whether a session is open now.
    @discardableResult
    func open(_ input: Input) async -> Bool {
        guard !opening else { return false }
        if hasLive {
            if input == .voice, !talking, !talkPending { await toggleTalk() }
            return true
        }
        opening = true
        defer { opening = false }
        missing = nil
        notice = nil
        if input == .voice, !canSpeak {
            (missing, notice) = (.voice, Self.needsVoice)
            return false
        }
        guard draft.isConnected(environment: backend.environment) else {
            (missing, notice) = (.model, "Connect \(draft.service.name) first.")
            return false
        }
        if vision != .passed { await verifyModel() }
        guard vision == .passed else {
            if case .failed(let problem) = vision { notice = problem }
            missing = .model
            return false
        }
        isCheckingKey = true
        let problem = await keyProblem(voice: input == .voice)
        isCheckingKey = false
        if let problem {
            (missing, notice) = (problem.missing, problem.words)
            return false
        }
        // Asked for while the window is still in front. Without it the session opens for typing.
        var hears = false
        if input == .voice {
            hears = await check(.microphone, request: false)
            if !hears { hears = await check(.microphone, request: true) }
        }
        guard await startExecute() else {
            if missingForExecute != nil { missing = .access }
            return hasLive
        }
        backend.lastWasTyping = input == .typing
        if hears { await toggleTalk() } else if input == .voice { notice = "Microphone access is off. You can still type a request." }
        return hasLive
    }

    /// Asks at launch whether the saved keys still work, so that Home can say so before the user starts anything.
    func checkKeys() async {
        guard !hasLive, vision == .passed, let problem = await keyProblem(voice: canSpeak) else { return }
        // Without a connection there is nothing to say yet: the next start asks again.
        guard !hasLive, !opening, problem.missing != nil, notice == nil else { return }
        (missing, notice) = (problem.missing, problem.words)
    }

    /// Why a session could not work with the keys there are. Nothing missing means that a service could not be reached.
    /// Costs nothing. A service that is busy or has trouble of its own is no reason to hold the user back.
    private func keyProblem(voice: Bool) async -> (missing: Missing?, words: String)? {
        let draft = draft, hearing = voice ? hearing : nil
        async let first = modelKeyProblem(draft)
        async let second = voiceProblem(hearing)
        let (model, ear) = await (first, second)
        guard draft == self.draft else { return (nil, "The key or model changed. Start again.") }
        switch model {
        case .unauthorized:
            let words = Self.refused(draft.service)
            (vision, isKeyRefused) = (.failed(words), true)
            return (.model, words)
        case .network, .timeout, .unreachable, .streamEnded: return (nil, "\(draft.service.name) could not be reached. Check your connection, then try again.")
        default: break
        }
        guard let ear, let service = hearing?.service else { return nil }
        switch ear {
        case .rateLimited, .server: return nil
        case .network, .timeout, .cancelled, .streamEnded: return (nil, "\(service.name) could not be reached. Check your connection, then try again.")
        default: return (.voice, VoiceBoard.words(ear, service))
        }
    }

    private func modelKeyProblem(_ draft: ProviderDraft) async -> ProviderError? {
        guard draft.service.needsKey, let key = draft.resolvedKey(environment: environment) else { return nil }
        return await keys.problem(with: .init(draft.service, key: key)) { [backend] in try await backend.checkKey(key, for: draft.service) }
    }

    private func voiceProblem(_ hearing: Hearing?) async -> ProviderError? {
        guard let hearing, hearing.service != .mac else { return nil }
        return await keys.problem(with: .init(hearing)) { [backend] in try await backend.checkVoice(hearing) }
    }

    /// What the shortcut opens.
    var preferredInput: Input {
        guard canSpeak else { return .typing }
        switch preferences.startIn {
        case .voice: return .voice
        case .typing: return .typing
        case .last: return backend.lastWasTyping ? .typing : .voice
        }
    }

    /// Whether real input is now possible because of this call. Only `open` and tests come here.
    @discardableResult
    func startExecute() async -> Bool {
        guard !starting, !canTakeTask else { return false }
        attempt += 1
        let request = attempt
        guard case .success(let config) = liveConfig() else {
            notice = "Connect \(draft.service.name) first."
            return false
        }
        guard visionPassed() else { return false }
        // One question per press: macOS shows each in its own window, and two at once hide each other.
        for permission in Permission.required {
            let granted = await check(permission, request: false)
            guard request == attempt else { return false }
            if granted { continue }
            await check(permission, request: true)
            guard request == attempt else { return false }
            missingForExecute = permission
            notice = Self.executeNeeds(permission)
            return false
        }
        // Another check may have started while macOS was asking.
        guard visionPassed() else { return false }
        let current = beginGeneration(.live)
        starting = true
        let callbacks = LiveCallbacks(
            onEvent: { [weak self] event in
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.receive(event, generation: current) } }
            },
            onAudioLevel: { [weak self] level in
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.receiveAudioLevel(level, generation: current) } }
            },
            onEnded: { [weak self] reason in
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.ended(reason, generation: current) } }
            })
        do {
            let request = LiveRequest(config: config, hearing: hearing, recording: recording, preferences: preferences, history: history)
            let run = try await backend.makeLive(request, callbacks: callbacks)
            guard current == generation else {
                await run.shutdown()
                return false
            }
            live = run
            run.setReminders(reminders.known)
            starting = false
            wasSetUp = true
            return true
        } catch {
            guard current == generation else { return false }
            starting = false
            mode = .idle
            notice = "Could not start: \(Self.describe(error))."
            return false
        }
    }

    private func visionPassed() -> Bool {
        if vision == .passed { return true }
        notice = "Check your key in Settings first."
        return false
    }

    /// Stops the old session and voids its callbacks and voice.
    private func beginGeneration(_ next: Mode) -> Int {
        generation += 1
        attempt += 1
        closeTalk()
        if let old = live {
            live = nil
            old.stop()
            ending = Task { await old.shutdown() }
        }
        hud = HUDState()
        (handsFreeVoice, voiceActivity) = (.idle, .idle)
        audioLevel = 0
        (starting, reconnecting) = (false, false)
        missingForExecute = nil
        notice = nil
        mode = next
        return generation
    }

    func endSession() {
        _ = beginGeneration(.idle)
        warmUp()
    }

    /// Opening the connection takes about a second, so it is done before the user asks for anything. A session has its own.
    func warmUp() {
        guard !hasLive, !starting, vision == .passed,
              case .success(let config) = draft.config(environment: backend.environment) else { return }
        backend.prime(config, preferences: preferences)
    }

    /// Ends the session and returns once its last task is written down. For quitting.
    func finish() async {
        endSession()
        await ending?.value
    }

    func toggleRecording() {
        isRecording.toggle()
        recording.isOn = isRecording
        change { $0.recordSessions = isRecording }
    }

    // MARK: Tasks

    static func executeNeeds(_ permission: Permission) -> String {
        "Open Voice Cursor needs \(permission.title). Allow it in System Settings > Privacy & Security, then start again."
    }

    /// False when nothing could take the words.
    @discardableResult
    func submitTask(_ raw: String) -> Bool {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return false }
        guard let live, mode == .live else {
            notice = "Start a session first."
            return false
        }
        notice = nil
        live.submit(text)
        return true
    }

    /// Ends the task. The microphone and the session have their own buttons.
    func stop() {
        // Also drops a start that is still waiting for a permission.
        attempt += 1
        guard live != nil else { return }
        live?.stop()
        hud.stoppedByUser()
    }

    /// Only ever the user's own press. The task goes on from a new picture and from what it has done; nothing queued
    /// before is restored and nothing is sent twice.
    func continueTask() {
        guard canContinue else { return }
        live?.continueTask()
    }

    private func liveConfig() -> Result<ProviderConfig, SetupProblem> {
        draft.config(environment: backend.environment).map { config in
            var config = config
            config.grid = grid
            return config
        }
    }

    static let needsVoice = "Set up a voice model in Settings → Voice to talk. You can still type."

    /// The key of a voice service. One that runs the model as well has only one key.
    func voiceKey(_ service: VoiceService) -> String? {
        guard let account = service.account else { return nil }
        if draft.service == account { return draft.resolvedKey(environment: backend.environment) }
        var draft = ProviderDraft(service: account, model: nil, effort: nil)
        draft.key = backend.savedKey(account) ?? ""
        return draft.resolvedKey(environment: backend.environment)
    }

    /// Whether there is a key, without reading it.
    func hasVoiceKey(_ service: VoiceService) -> Bool {
        guard let account = service.account else { return false }
        if draft.service == account, draft.isConnected(environment: backend.environment) { return true }
        return backend.hasKey(account) || ProviderDraft(service: account, model: nil, effort: nil).isConnected(environment: backend.environment)
    }

    /// The user's choice with its key, or nil while it cannot work.
    var hearing: Hearing? {
        guard canSpeak, let chosen = preferences.voice, let service = chosen.service else { return nil }
        if service == .mac { return Hearing(service: .mac, language: chosen.language) }
        return voiceKey(service).map { Hearing(service: service, model: chosen.model, key: $0) }
    }

    /// Looks again whether the chosen voice model can work. Voice that is on when it cannot any more goes off.
    func refreshVoice() {
        let service = preferences.voice?.service
        let can = service.map { $0 == .mac ? backend.macHears : hasVoiceKey($0) } ?? false
        guard can != canSpeak else { return }
        canSpeak = can
        if !can { closeTalk() }
    }

    func toggleTalk() async {
        if talking || talkPending {
            backend.lastWasTyping = true
            return closeTalk()
        }
        guard let live, mode == .live else {
            notice = "Start a session first."
            return
        }
        guard let hearing else {
            notice = Self.needsVoice
            return
        }
        let session = attempt
        talkRequest += 1
        let request = talkRequest
        talkPending = true
        var microphone = await check(.microphone, request: false)
        // A second press or the end of the session while macOS was asking keeps the microphone closed.
        guard request == talkRequest else { return }
        if !microphone {
            microphone = await check(.microphone, request: true)
            guard request == talkRequest else { return }
        }
        talkPending = false
        guard session == attempt else { return }
        guard microphone else {
            notice = "Microphone access is off. You can still type a task."
            return
        }
        talking = true
        backend.lastWasTyping = false
        do {
            try await live.startVoice(hearing) { [weak self] status in
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.voice(status, request: request) } }
            }
        } catch {
            guard request == talkRequest else { return }
            voidTalk()
            notice = "Talk could not start: \(Self.describe(error)). You can still type."
        }
    }

    /// Turns Talk off at once, also while it is still waiting or opening.
    private func closeTalk() {
        guard talking || talkPending else { return }
        voidTalk()
        live?.stopVoice()
    }

    /// Nothing an earlier press of Talk still delivers counts from here on.
    private func voidTalk() {
        talkRequest += 1
        talkPending = false
        handsFreeVoice = .idle
        reconnecting = false
        syncVoiceActivity()
        guard talking else { return }
        talking = false
        audioLevel = 0
        hud.voice(listening: false)
    }

    private func syncVoiceActivity() {
        if voiceActivity != handsFreeVoice { voiceActivity = handsFreeVoice }
    }

    /// The only way a saved key is removed.
    func forgetKey() {
        draft.key = ""
        backend.deleteKey(draft.service)
        refreshVoice()
        Task { await lookForKey() }
    }

    // MARK: Callbacks

    func receive(_ event: SessionEvent, generation: Int) {
        guard generation == self.generation else { return }
        hud.apply(event)
    }

    func receiveAudioLevel(_ level: Double, generation: Int) {
        guard generation == self.generation else { return }
        guard talking else {
            if audioLevel != 0 { audioLevel = 0 }
            return
        }
        audioLevel = level.isFinite ? min(max(level, 0), 1) : 0
    }

    private func voice(_ status: VoiceStatus, request: Int) {
        guard request == talkRequest else { return }
        if status != .unheard { reconnecting = status == .reconnecting }
        switch status {
        case .listening:
            handsFreeVoice = .idle
            syncVoiceActivity()
            // It follows sound without words too, so a card that sound covered comes back.
            hud.voiceWaiting()
        case .speaking:
            handsFreeVoice = .speaking
            syncVoiceActivity()
            hud.voice(listening: true)
        case .transcribing:
            handsFreeVoice = .transcribing
            syncVoiceActivity()
        case .off:
            talking = false
            handsFreeVoice = .idle
            syncVoiceActivity()
            audioLevel = 0
            hud.voice(listening: false)
        case .failed:
            talking = false
            handsFreeVoice = .idle
            syncVoiceActivity()
            audioLevel = 0
            hud.voice(listening: false)
            notice = "Voice stopped. You can type instead."
        case .refused:
            keys.forget()
            voidTalk()
            let session = generation
            Task {
                let problem = await keyProblem(voice: true)
                guard session == generation else { return }
                // The model cannot work with this key either.
                if problem?.missing == .model { ended(problem?.words, generation: session) } else { notice = (problem?.words ?? "Voice stopped.") + " You can still type." }
                missing = problem?.missing
            }
        case .reconnecting:
            handsFreeVoice = .idle
            syncVoiceActivity()
            audioLevel = 0
        case .unheard: break
        }
    }

    func dismissNotice() { notice = nil }

    /// The user has read why the session ended.
    func dismissFailure() {
        guard mode == .idle else { return }
        hud = HUDState()
        notice = nil
    }

    /// The session ended by itself: the user asked for it, or the picture, a permission or the account is gone. All of it
    /// ends, with the microphone and whatever still waits to start, so nothing can work on the last picture.
    func ended(_ reason: String?, generation: Int) {
        guard generation == self.generation, mode == .live else { return }
        // It may have been the key, so the next start asks about it.
        keys.forget()
        endSession()
        guard let reason else { return }
        hud.fail(reason)
        notice = reason + " Start again to go on."
    }

    static func describe(_ error: Error) -> String {
         (error as NSError).localizedDescription.trimmingCharacters(in: CharacterSet(charactersIn: "."))
    }
}
