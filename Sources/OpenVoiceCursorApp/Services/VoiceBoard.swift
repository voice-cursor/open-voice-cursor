import Foundation
import Providers

/// The services that can hear the user, as the setup and the Voice page show them. One is tried before it is chosen, so a choice
/// that does not work changes nothing.
@MainActor final class VoiceBoard: ObservableObject {
    struct Problem: Equatable {
        /// The service it is about.
        let service: String
        let words: String
    }

    /// The service being checked.
    @Published private(set) var trying: String?
    @Published private(set) var problem: Problem?
    /// The languages this Mac can listen for. Empty where macOS has no speech recognition of its own.
    @Published private(set) var languages: [String] = []
    /// How much of a language has come from Apple.
    @Published private(set) var fetched: Double?

    private unowned let model: AppModel
    private var backend: Backend { model.backend }
    private var latest = 0

    init(model: AppModel) { self.model = model }

    var macHears: Bool { backend.macHears }
    var chosen: VoiceService? { model.preferences.voice?.service }

    /// The service of the main model, when it hears as well and has its key.
    var sameAsModel: VoiceService? {
        VoiceService.vendors.first { $0.account == model.draft.service && model.hasVoiceKey($0) }
    }

    func look() async { if macHears, languages.isEmpty { languages = await backend.macLanguages() } }

    /// The language to listen for: the user's choice, or the likely one.
    var language: String { model.preferences.voice?.language ?? SpeechHints.likely(of: languages) ?? "en-US" }

    static func name(of language: String) -> String { Locale(identifier: "en").localizedString(forIdentifier: language) ?? language }

    // MARK: Choosing

    /// Tries a service with a new key, or with the one that is there. Whether it is chosen now.
    @discardableResult
    func use(_ service: VoiceService, key typed: String = "") async -> Bool {
        let typed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let account = service.account, let key = typed.isEmpty ? model.voiceKey(service) : typed else { return false }
        let own = model.preferences.voice?.provider == service.id ? model.preferences.voice?.model : nil
        return await attempt(service.id) { [backend] in
            do {
                // Google says plainly that a key is wrong only here.
                if !typed.isEmpty, service == .gemini { try await backend.checkKey(typed, for: account) }
                try await backend.checkVoice(Hearing(service: service, model: own, key: key))
            } catch { throw Refusal(words: Self.words(.from(error), service)) }
        } then: { [self] in
            if !typed.isEmpty { keep(typed, for: account) }
            model.change { $0.voice = VoiceSettings(provider: service.id, model: own) }
            model.voiceWorks()
        }
    }

    /// Lets macOS do it, after it has fetched the language.
    @discardableResult
    func useMac(_ language: String) async -> Bool {
        await attempt(VoiceService.mac.id) { [backend] in
            try await backend.installMacLanguage(language) { [weak self] part in
                Task { @MainActor in if self?.trying == VoiceService.mac.id { self?.fetched = part } }
            }
        } then: { [self] in model.change { $0.voice = VoiceSettings(provider: VoiceService.mac.id, language: language) } }
    }

    /// The user only types.
    func turnOff() {
        (latest, trying, problem) = (latest + 1, nil, nil)
        model.change { $0.voice = VoiceSettings(provider: VoiceSettings.off) }
    }

    /// Removes the key of a service that only hears. One that also runs models is disconnected on the Models page.
    func forget(_ service: VoiceService) {
        guard let account = service.account, !account.isKnown else { return }
        backend.deleteKey(account)
        model.refreshVoice()
        objectWillChange.send()
    }

    /// The key it shares with a model has just passed.
    func works(_ account: ModelService) { if let problem, VoiceService.find(problem.service)?.account == account { self.problem = nil } }

    func canForget(_ service: VoiceService) -> Bool { service.account.map { !$0.isKnown && backend.hasKey($0) } ?? false }

    private struct Refusal: Error { let words: String }

    private func attempt(_ id: String, _ work: () async throws -> Void, then done: () -> Void) async -> Bool {
        latest += 1
        let request = latest
        (trying, problem, fetched) = (id, nil, nil)
        var failure: Error?
        do { try await work() } catch { failure = error }
        // Another choice has taken its place.
        guard request == latest else { return false }
        (trying, fetched) = (nil, nil)
        if let failure {
            problem = Problem(service: id, words: (failure as? Refusal)?.words ?? ServiceBoard.words(.from(failure)))
            return false
        }
        done()
        return true
    }

    private func keep(_ key: String, for account: ModelService) {
        backend.saveKey(key, for: account)
        if account == model.draft.service { model.draft.key = key }
        model.board.refresh()
        model.refreshVoice()
    }

    static func words(_ failure: ProviderError, _ service: VoiceService) -> String {
        switch failure {
        case .unauthorized: return "\(service.name) did not accept this key."
        case .forbidden, .modelNotFound, .badRequest: return "\(service.name) does not let this key use \(service.model)."
        default: return ServiceBoard.words(failure)
        }
    }
}
