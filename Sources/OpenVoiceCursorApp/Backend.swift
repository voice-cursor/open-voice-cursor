import AppKit
import LiveBrain
import LiveEngine
import MacDesktop
import Providers
import OpenVoiceCursorCore

/// System permissions Open Voice Cursor can ask for, in the order the checklist shows them.
enum Permission: String, CaseIterable, Identifiable {
    case screen, accessibility, microphone

    /// What a session cannot run without.
    static let required: [Permission] = [.screen, .accessibility]

    var id: String { rawValue }

    var access: Access {
        switch self {
        case .screen: return .screen
        case .accessibility: return .accessibility
        case .microphone: return .microphone
        }
    }

    var title: String {
        switch self {
        case .screen: return "Screen Recording"
        case .accessibility: return "Accessibility"
        case .microphone: return "Microphone"
        }
    }

    var symbol: String {
        switch self {
        case .screen: return "display"
        case .accessibility: return "cursorarrow"
        case .microphone: return "mic"
        }
    }

    var purpose: String {
        switch self {
        case .screen: return "Sees your displays. Allow it first: macOS may reopen Open Voice Cursor."
        case .accessibility: return "Clicks and types, reads selected text, and notices Esc."
        case .microphone: return "Optional. To hear you, only while you are in voice."
        }
    }
}

/// One live connection: capture, session and the takeover monitor.
@MainActor protocol LiveRun: AnyObject {
    /// Makes sure the connection for tasks is there or on its way. Sends nothing.
    func openConnection()
    /// `sentAt` is when the user pressed Send, before the keyboard went back to their app.
    func submit(_ text: String, sentAt: Double)
    func stop()
    /// The user is writing to the session. The task goes on, and what the microphone hears is not taken for a request.
    func setTyping(_ typing: Bool)
    /// Settings that hold from the next request or input on.
    func apply(_ preferences: Preferences)
    /// The display the session works on.
    var displayID: CGDirectDisplayID? { get }
    /// Goes on with an interrupted task from a new picture.
    func continueTask()
    /// Replaces any earlier voice. Throws when it was closed or replaced before the microphone opened.
    func startVoice(_ hearing: Hearing, onStatus: @escaping @Sendable (VoiceStatus) -> Void) async throws
    /// Takes effect before it returns, so a later start is never closed by an earlier stop.
    func stopVoice()
    /// Stops the task and releases capture, input monitoring, audio and network.
    func shutdown() async
}

struct LiveRequest {
    let config: ProviderConfig
    /// What turns the user's voice into words. Nil leaves the session without a voice.
    var hearing: Hearing?
    var recording = RecordingSwitch()
    var preferences = Preferences()
    var history: TaskHistory
}

struct LiveCallbacks {
    let onEvent: @Sendable (LabEvent) -> Void
    let onCaptureStopped: @Sendable () -> Void
    let onAudioLevel: @Sendable (Double) -> Void
    /// The session ended by itself, with a reason to show, or without one when the user asked for it.
    let onEnded: @Sendable (String?) -> Void

    init(onEvent: @escaping @Sendable (LabEvent) -> Void,
         onCaptureStopped: @escaping @Sendable () -> Void,
         onAudioLevel: @escaping @Sendable (Double) -> Void = { _ in },
         onEnded: @escaping @Sendable (String?) -> Void = { _ in }) {
        (self.onEvent, self.onCaptureStopped, self.onAudioLevel) = (onEvent, onCaptureStopped, onAudioLevel)
        self.onEnded = onEnded
    }
}

/// Everything the app touches outside its own windows. Tests swap in a fake.
@MainActor protocol Backend: AnyObject {
    var environment: [String: String] { get }
    /// Every setting. Kept between launches; the key never goes here.
    var preferences: Preferences { get set }
    /// Set while the settings file cannot be read.
    var preferencesProblem: String? { get }
    /// The settings file was changed by an editor.
    var onPreferences: () -> Void { get set }
    /// Takes the text of the settings file as the user edited it, or says what is wrong with it.
    func savePreferences(_ text: String) -> String?
    /// The settings file, which is there afterwards.
    func preferencesFile() -> URL
    /// The model that last passed its check with the saved key.
    var checkedModel: String? { get set }
    /// Whether the last session was one for typing.
    var lastWasTyping: Bool { get set }
    func check(_ permission: Permission, request: Bool) async -> Bool
    /// Known to be refused without asking. Only the microphone can say so; the others cannot tell it from never asked.
    func isRefused(_ permission: Permission) -> Bool
    func openSettings(for permission: Permission)
    func checkVision(_ config: ProviderConfig) async throws -> PictureGrid
    /// How the model that last passed its check names places.
    var checkedGrid: PictureGrid { get set }
    /// Called when a session may start soon. Costs nothing more when the connection is there already.
    func prime(_ config: ProviderConfig, preferences: Preferences)
    func makeLive(_ request: LiveRequest, callbacks: LiveCallbacks) async throws -> LiveRun
    /// The key saved for a service after an earlier check, if any.
    func savedKey(_ service: ModelService) -> String?
    /// Whether one is saved, without reading it.
    func hasKey(_ service: ModelService) -> Bool
    /// Throws when the service does not take the key. Costs nothing.
    func checkKey(_ key: String, for service: ModelService) async throws
    func models(of service: ModelService, key: String?) async throws -> [ServiceDirectory.Model]
    /// Finds out how to talk to a server the user gave the address of.
    func findService(_ address: String, name: String?, key: String?, wire: ModelProtocol?) async throws -> ServiceDirectory.Found
    /// Whether macOS brings its own speech recognition.
    var macHears: Bool { get }
    /// The languages it knows.
    func macLanguages() async -> [String]
    func installMacLanguage(_ language: String, progress: @escaping @Sendable (Double) -> Void) async throws
    /// Throws when the service does not take the key or the model. Sends no sound.
    func checkVoice(_ hearing: Hearing) async throws
    /// The key the user's shell profile exports, which an app opened from the Finder does not inherit.
    func shellKey() async -> String?
    func saveKey(_ key: String, for service: ModelService)
    func deleteKey(_ service: ModelService)
}

/// Every warm-up image the app sends goes through here. Each one costs money, so checking the model, starting a
/// session and opening the task field in a row send only one. The key is never part of the name.
enum WarmUp {
    static let interval: TimeInterval = 20

    static func run(_ config: ProviderConfig, now: TimeInterval = labNow(), send: () -> Void) {
        guard PrimeThrottle.claim("\(config.destinationHost)|\(config.model)", minInterval: interval, now: now) else { return }
        send()
    }
}

@MainActor final class SystemBackend: Backend {
    let environment: [String: String]

    init() {
        let names = Set((ModelService.known + VoiceService.vendors.compactMap(\.account)).compactMap(\.keyName))
        environment = ProcessInfo.processInfo.environment.filter { names.contains($0.key) }
        // Keep the keys in this process only; nothing it starts should inherit them.
        for name in names { unsetenv(name) }
    }

    /// Opened on first use, so nothing is read before the app needs it.
    private lazy var file: PreferencesFile = {
        let defaults = UserDefaults.standard
        // Settings of versions without a file.
        var start = Preferences()
        if let model = defaults.string(forKey: "model") { start.model = model }
        if let effort = defaults.string(forKey: "effort"), ReasoningEffort(rawValue: effort) != nil { start.effort = effort }
        start.recordSessions = defaults.bool(forKey: "recordSessions")
        let file = PreferencesFile(start: start)
        file.onChange = { [weak self] in self?.onPreferences() }
        return file
    }()
    var onPreferences: () -> Void = {}
    var preferences: Preferences {
        get { file.value }
        set { file.set(newValue) }
    }
    var preferencesProblem: String? { file.problem?.message }
    func savePreferences(_ text: String) -> String? { file.save(text)?.message }
    func preferencesFile() -> URL {
        file.create()
        return file.url
    }

    var checkedModel: String? {
        get { UserDefaults.standard.string(forKey: "checkedModel") }
        set { UserDefaults.standard.set(newValue, forKey: "checkedModel") }
    }
    var checkedGrid: PictureGrid {
        get { UserDefaults.standard.string(forKey: "checkedGrid").flatMap(PictureGrid.init(rawValue:)) ?? .pixels }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "checkedGrid") }
    }
    var lastWasTyping: Bool {
        get { UserDefaults.standard.bool(forKey: "lastWasTyping") }
        set { UserDefaults.standard.set(newValue, forKey: "lastWasTyping") }
    }

    func check(_ permission: Permission, request: Bool) async -> Bool {
        guard request, permission != .microphone else { return await Permissions.check(permission.access, request: request) }
        // The guide takes the place of macOS's own question, which only points at System Settings.
        guide.show(permission)
        return Permissions.isGranted(permission.access)
    }
    private lazy var guide = PermissionGuide()

    func isRefused(_ permission: Permission) -> Bool { permission == .microphone && Permissions.isMicrophoneRefused }

    func savedKey(_ service: ModelService) -> String? { KeyStore.load(service) }
    func hasKey(_ service: ModelService) -> Bool { KeyStore.has(service) }
    private let directory = ServiceDirectory()
    func checkKey(_ key: String, for service: ModelService) async throws { try await directory.checkKey(key, for: service) }
    func models(of service: ModelService, key: String?) async throws -> [ServiceDirectory.Model] { try await directory.models(of: service, key: key) }
    func findService(_ address: String, name: String?, key: String?, wire: ModelProtocol?) async throws -> ServiceDirectory.Found {
        try await directory.find(address, name: name, key: key, wire: wire)
    }
    let macHears = MacSpeech.isAvailable
    func macLanguages() async -> [String] { await MacSpeech.languages() }
    func installMacLanguage(_ language: String, progress: @escaping @Sendable (Double) -> Void) async throws {
        try await MacSpeech.install(language, progress: progress)
    }
    func checkVoice(_ hearing: Hearing) async throws { try await hearing.check() }
    func shellKey() async -> String? { await ShellKey.find() }
    func saveKey(_ key: String, for service: ModelService) { KeyStore.save(key, for: service) }
    func deleteKey(_ service: ModelService) { KeyStore.delete(service) }

    func openSettings(for permission: Permission) {
        guard permission == .microphone else { return guide.show(permission) }
        NSWorkspace.shared.open(Permissions.settingsURL(for: permission.access))
    }

    func checkVision(_ config: ProviderConfig) async throws -> PictureGrid {
        try await ProviderFactory.checkVision(config)
    }

    /// Opens the next session's connection ahead of it. Only the app's fixed instructions are sent.
    func prime(_ config: ProviderConfig, preferences: Preferences) {
        var settings = EngineSettings(model: config.model, effort: config.effort.rawValue)
        settings.take(preferences)
        EngineReadyLine.shared.open(config, settings: settings)
    }

    func makeLive(_ request: LiveRequest, callbacks: LiveCallbacks) async throws -> LiveRun {
        try await EngineRun.make(request, callbacks: callbacks)
    }
}
