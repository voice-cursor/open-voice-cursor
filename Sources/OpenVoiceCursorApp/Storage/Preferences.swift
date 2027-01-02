import Foundation
import Providers

/// Every setting, as it stands in the settings file. The API key is not one of them: it stays in the Keychain.
struct Preferences: Codable, Equatable {
    enum Speed: String, Codable, CaseIterable { case fast, normal, slow }
    /// What a session opens with when it is started by the shortcut.
    enum StartIn: String, Codable, CaseIterable { case last, voice, typing }
    enum Appearance: String, Codable, CaseIterable { case system, dark, light }

    /// Which sessions of coding agents the user is told about: all, those they gave something to from here, or none.
    enum AgentReminders: String, Codable, CaseIterable { case all, sent, off }

    struct Shortcuts: Codable, Equatable {
        /// Starts a session, and switches between voice and typing while one is open. Empty turns it off.
        var switchMode = Shortcut.standard.text

        init() {}
        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            switchMode = try values.decodeIfPresent(String.self, forKey: .switchMode) ?? switchMode
            guard switchMode.isEmpty || Shortcut(switchMode) != nil else {
                throw DecodingError.dataCorruptedError(forKey: .switchMode, in: values, debugDescription:
                    "“\(switchMode)” is not a shortcut. Use a form such as ctrl+space.")
            }
        }

        private enum CodingKeys: String, CodingKey { case switchMode }
        func encode(to encoder: Encoder) throws {
            var values = encoder.container(keyedBy: CodingKeys.self)
            try values.encode(switchMode, forKey: .switchMode)
        }
    }

    /// In UTF-8 bytes.
    static let instructionLimit = 32_768

    /// The id of the service that runs the model: a known one, or a name under `services`.
    var provider = ModelService.openAI.id
    /// Services the user added, and what they changed about the known ones.
    var services: [String: ServiceSettings] = [:]
    var model = ProviderDraft.defaultModel
    var effort = ReasoningEffort.standard.rawValue
    var fast = true
    /// Nil until the user has chosen how to be heard, or not to be.
    var voice: VoiceSettings?
    var actionSpeed = Speed.fast
    var startIn = StartIn.last
    /// Answers and questions are also spoken while the microphone is on.
    var readAloud = false
    var theme = Appearance.system
    var shortcuts = Shortcuts()
    /// Sent with every request, as the user's own standing words.
    var instructions = ""
    var recordSessions = false
    /// The model may read and write the open Codex and Claude Code sessions.
    var codingAgents = false
    var agentReminders = AgentReminders.all
    /// Asks GitHub once a day whether there is a newer version.
    var checkForUpdates = true

    init() {}

    /// A setting left out of the file has its default. One that cannot be right is named, not passed over.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        provider = try values.decodeIfPresent(String.self, forKey: .provider) ?? provider
        services = try values.decodeIfPresent([String: ServiceSettings].self, forKey: .services) ?? services
        guard let service = ModelService.find(provider, in: services) else {
            throw DecodingError.dataCorruptedError(forKey: .provider, in: values, debugDescription:
                "“\(provider)” is not known. Use one of: \(ModelService.known.map(\.id).joined(separator: ", ")), or add it with a baseURL under services.")
        }
        if let problem = service.problem { throw DecodingError.dataCorruptedError(forKey: .services, in: values, debugDescription: problem) }
        model = try values.decodeIfPresent(String.self, forKey: .model) ?? service.models.first?.id ?? (service == .openAI ? model : "")
        effort = try values.decodeIfPresent(String.self, forKey: .effort) ?? ModelChoice.standardEffort(for: model, of: service).rawValue
        fast = try values.decodeIfPresent(Bool.self, forKey: .fast) ?? fast
        voice = try values.decodeIfPresent(VoiceSettings.self, forKey: .voice)
        if let voice, voice.provider != VoiceSettings.off, voice.service == nil {
            let known = (VoiceService.vendors + [.mac]).map(\.id) + [VoiceSettings.off]
            throw DecodingError.dataCorruptedError(forKey: .voice, in: values, debugDescription:
                "“\(voice.provider)” is not known. Use one of: \(known.joined(separator: ", ")).")
        }
        func choice<Value: RawRepresentable & CaseIterable>(_ key: CodingKeys, _ standard: Value) throws -> Value where Value.RawValue == String {
            guard let name = try values.decodeIfPresent(String.self, forKey: key) else { return standard }
            guard let value = Value(rawValue: name) else {
                let known = Value.allCases.map(\.rawValue).joined(separator: ", ")
                throw DecodingError.dataCorruptedError(forKey: key, in: values, debugDescription: "“\(name)” is not known. Use one of: \(known).")
            }
            return value
        }
        actionSpeed = try choice(.actionSpeed, actionSpeed)
        startIn = try choice(.startIn, startIn)
        readAloud = try values.decodeIfPresent(Bool.self, forKey: .readAloud) ?? readAloud
        theme = try choice(.theme, theme)
        shortcuts = try values.decodeIfPresent(Shortcuts.self, forKey: .shortcuts) ?? shortcuts
        instructions = try values.decodeIfPresent(String.self, forKey: .instructions) ?? instructions
        recordSessions = try values.decodeIfPresent(Bool.self, forKey: .recordSessions) ?? recordSessions
        codingAgents = try values.decodeIfPresent(Bool.self, forKey: .codingAgents) ?? codingAgents
        agentReminders = try choice(.agentReminders, agentReminders)
        checkForUpdates = try values.decodeIfPresent(Bool.self, forKey: .checkForUpdates) ?? checkForUpdates
        guard ReasoningEffort(rawValue: effort) != nil else {
            throw DecodingError.dataCorruptedError(forKey: .effort, in: values, debugDescription:
                "“\(effort)” is not known. Use one of: \(ReasoningEffort.allCases.map(\.rawValue).joined(separator: ", ")).")
        }
        guard instructions.utf8.count <= Self.instructionLimit else {
            throw DecodingError.dataCorruptedError(forKey: .instructions, in: values, debugDescription:
                "Custom instructions can hold at most \(Self.instructionLimit) bytes.")
        }
    }

    /// A service taken out of the file by hand falls back to OpenAI.
    var service: ModelService { ModelService.find(provider, in: services) ?? .openAI }

    var text: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(self)).flatMap { String(data: $0, encoding: .utf8) }.map { $0 + "\n" } ?? ""
    }

    static func parse(_ text: String) -> Result<Preferences, Problem> {
        do { return .success(try JSONDecoder().decode(Preferences.self, from: Data(text.utf8))) } catch {
            return .failure(Problem(error))
        }
    }

    /// Why a settings text was not taken, for the person who wrote it.
    struct Problem: Error, Equatable {
        let message: String

        init(_ error: Error) {
            func name(_ context: DecodingError.Context, _ last: CodingKey? = nil) -> String {
                (context.codingPath + [last].compactMap { $0 }).map(\.stringValue).joined(separator: ".")
            }
            switch error {
            case DecodingError.dataCorrupted(let context) where !context.codingPath.isEmpty:
                message = "\(name(context)): \(context.debugDescription)"
            case DecodingError.typeMismatch(_, let context), DecodingError.valueNotFound(_, let context):
                message = "\(name(context)): this value has the wrong type."
            default: message = "This is not valid JSON."
            }
        }
    }
}

/// The settings file. It is read at launch and again whenever it is saved, by this app or by an editor.
@MainActor final class PreferencesFile {
    nonisolated static var standardURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/open-voice-cursor/config.json")
    }

    let url: URL
    /// What stands in the file, or would if nobody has changed a setting yet.
    private(set) var value: Preferences
    /// The file is there but cannot be used. It is left as it is until it can be read again.
    private(set) var problem: Preferences.Problem?
    var onChange: () -> Void = {}
    private var watches: [DispatchSourceFileSystemObject] = []

    /// `start` is what holds without a file: the settings of a version that had none.
    init(url: URL = PreferencesFile.standardURL, start: Preferences = Preferences()) {
        self.url = url
        value = start
        read()
        watch()
    }

    isolated deinit { watches.forEach { $0.cancel() } }

    private func read() {
        guard let data = try? Data(contentsOf: url) else {
            problem = nil
            return
        }
        switch Preferences.parse(String(decoding: data, as: UTF8.self)) {
        case .success(let next): (value, problem) = (next, nil)
        case .failure(let failure): problem = failure
        }
    }

    /// Reads the file again and tells of it when something is different.
    func refresh() {
        let before = (value, problem)
        read()
        watch()
        if before.0 != value || before.1 != problem { onChange() }
    }

    /// A file that cannot be read holds the user's own unfinished edit, so it is not written over.
    func set(_ next: Preferences) {
        guard next != value else { return }
        value = next
        if problem == nil { write() }
    }

    /// Makes sure there is a file to look at.
    func create() {
        if !FileManager.default.fileExists(atPath: url.path) { write() }
    }

    /// Text the user edited in the app takes the place of the file.
    func save(_ text: String) -> Preferences.Problem? {
        switch Preferences.parse(text) {
        case .failure(let failure): return failure
        case .success(let next):
            (value, problem) = (next, nil)
            write(text)
            onChange()
            return nil
        }
    }

    private func write(_ text: String? = nil) {
        // Many people keep such files elsewhere and link to them; the link stays.
        let target = url.resolvingSymlinksInPath()
        try? FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data((text ?? value.text).utf8).write(to: target, options: .atomic)
        // Custom instructions can be personal.
        chmod(target.path, 0o600)
        watch()
    }

    /// Editors either write into the file or put a new one in its place, so both the file and its folder are watched.
    private func watch() {
        watches.forEach { $0.cancel() }
        let target = url.resolvingSymlinksInPath()
        watches = [target.path, target.deletingLastPathComponent().path].compactMap { path in
            let descriptor = open(path, O_EVTONLY | O_CLOEXEC)
            guard descriptor >= 0 else { return nil }
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: [.write, .rename, .delete, .extend],
                                                                   queue: .main)
            source.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.settle() } }
            source.setCancelHandler { close(descriptor) }
            source.resume()
            return source
        }
    }

    private var settling: Task<Void, Never>?

    /// A save is several steps; the file is read once it is over.
    private func settle() {
        settling?.cancel()
        settling = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            if !Task.isCancelled { self?.refresh() }
        }
    }
}
