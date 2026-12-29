import AppKit
import Providers

/// What the user can change about how a session works. A running session reads it for its next request and input.
nonisolated public struct EngineSettings: Sendable, Equatable {
    /// How long the hands rest between two inputs.
    public enum Pace: String, CaseIterable, Sendable {
        case slow, normal, fast
        var interval: Swift.Duration {
            switch self {
            case .slow: .milliseconds(350)
            case .normal: .milliseconds(90)
            case .fast: .zero
            }
        }
    }

    /// A key by its place on the keyboard, with its modifiers.
    public struct Chord: Sendable, Equatable {
        let code: CGKeyCode
        let flags: UInt64
        private static let modifiers: CGEventFlags = [.maskCommand, .maskControl, .maskAlternate, .maskShift]

        public init(code: CGKeyCode, flags: CGEventFlags) {
            (self.code, self.flags) = (code, flags.intersection(Self.modifiers).rawValue)
        }
    }

    /// In UTF-8 bytes.
    public static let instructionLimit = 32_768

    public var model: String
    public var effort: String
    /// Asks for the faster service tier; a model or account that has none falls back by itself.
    public var fastTier = true
    public var pace = Pace.fast
    /// The user's own standing words to the model.
    public var instructions = ""
    /// Answers and questions are also spoken while the microphone is on.
    public var readAloud = false
    /// The model may read and write the open Codex and Claude Code sessions.
    public var codingAgents = false
    /// Other computers whose sessions count too, by the names the user gives to ssh.
    public var agentComputers: [String] = []
    /// The app's own global shortcut. The model never presses it.
    public var ownShortcut: Chord?
    /// English names of the languages the user speaks.
    public var languages: [String] = []
    /// Where files go when the user names no place.
    public var saveFolder = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Documents/Open Voice Cursor", isDirectory: true)

    public init(model: String, effort: String) { (self.model, self.effort) = (model, effort) }
}
