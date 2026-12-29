import Foundation
import Providers

enum SettingsPage: String, CaseIterable {
    case general = "General", models = "Models", voice = "Voice"
    case permissions = "Permissions", privacy = "Privacy", advanced = "Advanced"

    var symbol: String {
        switch self {
        case .general: return "slider.horizontal.3"
        case .models: return "cube"
        case .voice: return "mic"
        case .permissions: return "checkmark.shield"
        case .privacy: return "lock"
        case .advanced: return "chevron.left.forwardslash.chevron.right"
        }
    }

    /// What the page shows, from top to bottom. The Models page and the voice model draw themselves; their rows are here for the search.
    var sections: [(name: String?, rows: [Setting])] {
        switch self {
        case .general: return [("How it works for you", [.startIn, .speed, .instructions]), ("Shortcuts", [.switchMode, .pause]), ("Coding agents", [.agentReminders]), ("Appearance", [.theme]), ("Updates", [.updates])]
        case .models: return [("Models", [.model, .effort, .fast, .providers])]
        case .voice: return [(nil, [.speech, .microphone, .readAloud])]
        case .permissions: return [(nil, [.screen, .accessibility, .microphone])]
        case .privacy: return [(nil, [.destination, .voiceDestination, .record, .recordings])]
        case .advanced: return [(nil, [.file, .reset]), ("Project", [.source, .report])]
        }
    }
}

/// Every row of the settings, so the search finds what the pages show.
enum Setting: CaseIterable, Hashable {
    case startIn, speed, instructions, switchMode, pause, agentReminders, theme, updates
    case model, effort, fast, providers
    case speech, microphone, readAloud
    case screen, accessibility
    case destination, voiceDestination, record, recordings
    case file, reset, source, report

    var title: String {
        switch self {
        case .startIn: return "Start in"
        case .speed: return "Action speed"
        case .instructions: return "Your instructions"
        case .switchMode: return "Start, or switch voice and typing"
        case .pause: return "Pause"
        case .agentReminders: return "Tell me when an agent is done"
        case .theme: return "Theme"
        case .updates: return "Check for updates"
        case .model: return "Model"
        case .effort: return "Thinking"
        case .fast: return "Fast replies"
        case .providers: return "Providers"
        case .speech: return "Voice model"
        case .microphone: return "Microphone"
        case .readAloud: return "Read answers aloud"
        case .screen: return "Screen Recording"
        case .accessibility: return "Accessibility"
        case .destination: return "Where your screen goes"
        case .voiceDestination: return "Where your voice goes"
        case .record: return "Record sessions"
        case .recordings: return "Recordings"
        case .file: return "Settings file"
        case .reset: return "Reset settings"
        case .source: return "Source code"
        case .report: return "Report a problem"
        }
    }

    var help: String {
        switch self {
        case .startIn: return "What the shortcut opens when no session runs"
        case .speed: return "The pause between two actions"
        case .instructions: return "Sent with every request, such as “Use Safari for links”"
        case .switchMode: return "Works in any app"
        case .pause: return "Press twice to end the task"
        case .agentReminders: return "Or when it needs you. “From here” is only for sessions you gave a message or a task here."
        case .theme: return "Colors of this window"
        case .updates: return "Asks GitHub once a day. You download and install a new version yourself."
        case .model: return "Sees the screen and decides each action"
        case .effort: return "More is steadier on hard tasks, and slower"
        case .fast: return "OpenAI charges more for them"
        case .providers: return "API keys, local models and your own servers"
        case .speech: return "Turns what you say into words"
        case .microphone: return "Only on while you are in voice"
        case .readAloud: return "Speaks answers while the microphone is on"
        case .screen: return "To see your displays"
        case .accessibility: return "To click and type, and to notice Esc"
        case .destination: return "Only to the provider of the model in use"
        case .voiceDestination: return "Only while you are in voice"
        case .record: return "Keeps screenshots, your words and every command on this Mac"
        case .recordings: return "Never uploaded. Delete a session's folder to forget it."
        case .file: return "Every setting in one text file. Keys are never in it."
        case .reset: return "Puts every setting back to its default. Keys stay."
        case .source: return "MIT License"
        case .report: return "Opens a GitHub issue. Nothing is attached for you."
        }
    }

    static func found(_ words: String) -> [Setting] {
        let words = words.trimmingCharacters(in: .whitespaces)
        return allCases.filter { ($0.title + " " + $0.help).localizedCaseInsensitiveContains(words) }
    }
}
