import AppKit
import CodingAgents
import LiveEngine
import MacDesktop
import Providers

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

    let agents: any AgentShelf = CodingAgents()
    var secondsSinceInput: Double {
        // All bits set stands for any kind of event.
        CGEventType(rawValue: ~0).map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) } ?? 0
    }

    func latestRelease() async throws -> Release { try await Release.latest() }

    func openSettings(for permission: Permission) {
        guard permission == .microphone else { return guide.show(permission) }
        NSWorkspace.shared.open(Permissions.settingsURL(for: permission.access))
    }

    func checkVision(_ config: ProviderConfig) async throws -> PictureGrid {
        try await ModelCheck.run(config)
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
