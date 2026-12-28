import LiveEngine
import MacDesktop
import Providers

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
