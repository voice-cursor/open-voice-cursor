import CodingAgents
import CoreGraphics
import Foundation
import LiveEngine
import Providers
@testable import OpenVoiceCursorApp

@MainActor final class FakeLiveRun: LiveRun {
    var submits: [String] = []
    var stops = 0
    var voiceStarts = 0
    var voiceStops = 0
    var shutdowns = 0
    /// The status callback of each start, in order.
    var statuses: [@Sendable (VoiceStatus) -> Void] = []
    var holdVoice = false
    var heldVoices: [CheckedContinuation<Void, Never>] = []
    var voiceError: Error?

    func submit(_ text: String) { submits.append(text) }
    var continues = 0
    var typing: [Bool] = []
    var applied: [Preferences] = []
    func stop() { stops += 1 }
    func setTyping(_ typing: Bool) { self.typing.append(typing) }
    var lastUserPress: ContinuousClock.Instant?
    func apply(_ preferences: Preferences) { applied.append(preferences) }
    var displayID: CGDirectDisplayID? { nil }
    var reminders: [EngineReminder] = [], said: [String] = []
    func setReminders(_ reminders: [EngineReminder]) { self.reminders = reminders }
    func say(_ words: String) { said.append(words) }
    func continueTask() { continues += 1 }
    var heard: [Hearing] = []
    func startVoice(_ hearing: Hearing, onStatus: @escaping @Sendable (VoiceStatus) -> Void) async throws {
        voiceStarts += 1
        heard.append(hearing)
        statuses.append(onStatus)
        if holdVoice { await withCheckedContinuation { heldVoices.append($0) } }
        if let voiceError { throw voiceError }
    }
    func stopVoice() { voiceStops += 1 }
    func shutdown() async { shutdowns += 1 }
}

@MainActor final class FakeShelf: AgentShelf {
    var listings: [AgentApp: AgentListing] = [:]
    var earlier: [AgentApp: [AgentSummary]] = [:]
    var talk = AgentConversation()
    var isRefused = false
    private(set) var asked = 0
    private(set) var messages: [String] = []
    func open() async -> [AgentApp: AgentListing] { asked += 1; return listings }
    func past(_ app: AgentApp, limit: Int) async -> AgentListing {
        let all = earlier[app] ?? []
        return AgentListing(Array(all.prefix(limit)), hasMore: all.count > limit)
    }
    func conversation(_ id: String) async -> AgentConversation { talk }
    func message(_ text: String, to id: String) async -> (isSent: Bool, words: String) {
        if isRefused { return (false, "not sent: it is busy") }
        messages.append("\(id) \(text)")
        return (true, "arrived in “Fix”")
    }
    func stop(_ id: String) async -> String { "stopped" }
    func show(_ id: String) async {}
}

extension [Permission: Bool] {
    static let execute: Self = [.screen: true, .accessibility: true]
    static let executeAndTalk = execute.merging([.microphone: true]) { $1 }
}

@MainActor final class FakeBackend: Backend {
    var environment: [String: String]
    var grants: [Permission: Bool]
    /// The settings file, in memory.
    var preferences: Preferences = {
        var preferences = Preferences()
        preferences.voice = VoiceSettings(provider: "openai")
        return preferences
    }() { didSet { preferenceWrites += 1 } }
    private(set) var preferenceWrites = 0
    var preferencesProblem: String?
    var onPreferences: () -> Void = {}
    func savePreferences(_ text: String) -> String? {
        switch Preferences.parse(text) {
        case .failure(let problem): return problem.message
        case .success(let next):
            (preferences, preferencesProblem) = (next, nil)
            return nil
        }
    }
    func preferencesFile() -> URL { URL(fileURLWithPath: "/nonexistent/config.json") }
    var checkedModel: String?
    var lastWasTyping = false
    var visionError: Error?
    var liveError: Error?
    var holdLive = false
    var holdPermission: Permission?
    var holdVision = false
    /// What macOS says is refused without being asked.
    var refusedBySystem: Set<Permission> = []

    private(set) var permissionCalls: [(Permission, Bool)] = []
    private(set) var settingsOpened: [Permission] = []
    private(set) var visionCalls = 0
    private(set) var primedModels: [String] = []
    private(set) var liveRequests: [LiveRequest] = []
    private(set) var callbacks: [LiveCallbacks] = []
    private(set) var runs: [FakeLiveRun] = []
    /// Replaces the fake session with one built by the test.
    var makeRun: (() -> LiveRun)?
    private var pending: CheckedContinuation<Void, Never>?
    private var pendingPermission: CheckedContinuation<Void, Never>?
    private var pendingVision: [CheckedContinuation<Error?, Never>] = []

    init(environment: [String: String] = [:], grants: [Permission: Bool] = [:]) {
        self.environment = environment
        self.grants = grants
    }

    /// The Keychain, in memory.
    var keychain: String? {
        get { keychains[KeyStore.account(.openAI)] }
        set { keychains[KeyStore.account(.openAI)] = newValue }
    }
    var keychains: [String: String] = [:]
    private(set) var keyReads = 0
    func savedKey(_ service: ModelService) -> String? { keyReads += 1; return keychains[KeyStore.account(service)] }
    func hasKey(_ service: ModelService) -> Bool { keychains[KeyStore.account(service)] != nil }
    /// Keys a service takes. Nil takes any.
    var validKeys: Set<String>?
    private(set) var keyChecks = 0
    var keyError: Error?
    func checkKey(_ key: String, for service: ModelService) async throws {
        keyChecks += 1
        if let keyError { throw keyError }
        if let validKeys, !validKeys.contains(key) { throw ProviderError.unauthorized }
    }
    /// What each service has, by id. One that is not here does not answer.
    var lists: [String: [String]] = [:]
    func models(of service: ModelService, key: String?) async throws -> [ServiceDirectory.Model] {
        if !service.models.isEmpty { return service.models.map { .init(id: $0.id, name: $0.name) } }
        guard let list = lists[service.id] else { throw ProviderError.network }
        return list.map { .init(id: $0) }
    }
    var found: ServiceDirectory.Found?
    func findService(_ address: String, name: String?, key: String?, wire: ModelProtocol?) async throws -> ServiceDirectory.Found {
        guard let found else { throw ProviderError.network }
        return found
    }
    var macHears = false
    var languages: [String] = ["en-US", "zh-CN"]
    func macLanguages() async -> [String] { languages }
    private(set) var installed: [String] = []
    var installError: Error?
    func installMacLanguage(_ language: String, progress: @escaping @Sendable (Double) -> Void) async throws {
        if let installError { throw installError }
        installed.append(language)
    }
    private(set) var checkedVoices: [Hearing] = []
    var voiceError: Error?
    func checkVoice(_ hearing: Hearing) async throws {
        checkedVoices.append(hearing)
        if let voiceError { throw voiceError }
    }
    var release: Release?
    private(set) var releaseCalls = 0
    let shelf = FakeShelf()
    var agents: any AgentShelf { shelf }
    var secondsSinceInput = 0.0

    func latestRelease() async throws -> Release {
        releaseCalls += 1
        guard let release else { throw ProviderError.network }
        return release
    }
    var shell: String?
    func shellKey() async -> String? { shell }
    func saveKey(_ key: String, for service: ModelService) { keychains[KeyStore.account(service)] = key }
    func deleteKey(_ service: ModelService) { keychains[KeyStore.account(service)] = nil }

    var isHoldingLive: Bool { pending != nil }

    func releaseLive() {
        pending?.resume()
        pending = nil
    }

    var isHoldingPermission: Bool { pendingPermission != nil }
    var heldVisionChecks: Int { pendingVision.count }

    func releasePermission() {
        holdPermission = nil
        pendingPermission?.resume()
        pendingPermission = nil
    }

    /// Answers the oldest held check.
    func releaseVision(_ error: Error? = nil) {
        pendingVision.removeFirst().resume(returning: error)
    }

    func check(_ permission: Permission, request: Bool) async -> Bool {
        permissionCalls.append((permission, request))
        if holdPermission == permission { await withCheckedContinuation { pendingPermission = $0 } }
        return grants[permission] ?? false
    }

    func isRefused(_ permission: Permission) -> Bool { refusedBySystem.contains(permission) }

    func openSettings(for permission: Permission) { settingsOpened.append(permission) }

    var checkedGrid = PictureGrid.pixels
    var grid = PictureGrid.pixels
    func checkVision(_ config: ProviderConfig) async throws -> PictureGrid {
        visionCalls += 1
        if holdVision, let error = await withCheckedContinuation({ pendingVision.append($0) }) { throw error }
        if let visionError { throw visionError }
        return grid
    }

    func prime(_ config: ProviderConfig, preferences: Preferences) { primedModels.append(config.model) }

    func makeLive(_ request: LiveRequest, callbacks: LiveCallbacks) async throws -> LiveRun {
        liveRequests.append(request)
        self.callbacks.append(callbacks)
        if holdLive { await withCheckedContinuation { pending = $0 } }
        if let liveError { throw liveError }
        if let makeRun { return makeRun() }
        let run = FakeLiveRun()
        runs.append(run)
        return run
    }
}

/// Lets queued main-queue work, such as session callbacks, run before checking results.
@MainActor func drainMain() async {
    for _ in 0..<3 {
        await withCheckedContinuation { continuation in DispatchQueue.main.async { continuation.resume() } }
        await Task.yield()
    }
}

/// A model already through Connect a Model and the vision check, with screen access granted.
@MainActor func connectedModel(_ backend: FakeBackend) async -> AppModel {
    let model = AppModel(backend: backend)
    model.draft.key = "test-key"
    await model.verifyModel()
    return model
}
