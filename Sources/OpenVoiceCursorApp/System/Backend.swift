import CodingAgents
import Foundation
import MacDesktop
import Providers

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
    /// The Codex and Claude Code sessions that are open on this Mac, and why some may be missing.
    var agents: any AgentShelf { get }
    /// Since the mouse or the keyboard was last used.
    var secondsSinceInput: Double { get }
    func latestRelease() async throws -> Release
}
