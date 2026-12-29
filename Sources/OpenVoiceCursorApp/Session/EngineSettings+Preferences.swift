import AppKit
import LiveEngine

extension EngineSettings {
    /// As a session would have them.
    @MainActor init(_ preferences: Preferences) {
        self.init(model: preferences.model, effort: preferences.effort)
        take(preferences)
    }

    /// What can change while a session runs.
    @MainActor mutating func take(_ preferences: Preferences) {
        fastTier = preferences.fast
        instructions = preferences.instructions
        readAloud = preferences.readAloud
        codingAgents = preferences.codingAgents
        agentComputers = preferences.agentComputers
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
