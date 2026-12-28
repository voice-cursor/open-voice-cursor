
/// What the panel at the top right shows, decided from the state of the session alone.
struct VikiPanelState: Equatable {
    /// With the microphone open Viki's face stands above a small pill. Without it the pill is the place to type.
    enum Form: Equatable { case voice, typing }
    enum Stop: Equatable {
        /// Ends the task; the session stays.
        case task
        case session
        /// Puts away the news of a session that is over.
        case dismiss

        var label: String {
            switch self {
            case .task: return "Stop task"
            case .session: return "End session"
            case .dismiss: return "Close"
            }
        }
    }

    var form: Form
    var mood: VikiMood
    /// In the pill, unless there is a field to type in.
    var words: String
    /// The field is open and has the keyboard.
    var isEditing: Bool
    /// The pill can be typed into.
    var takesText: Bool
    var stop: Stop
    /// The task under the typing pill.
    var task: String?
    /// The answer, the question or what went wrong.
    var card: String?

    /// Nil while there is nothing to show: no session, and no news of the last one.
    static func make(hud: HUDState, mode: AppModel.Mode, starting: Bool, talking: Bool, talkPending: Bool,
                     reconnecting: Bool, voice: AppModel.VoiceActivity, editing: Bool, writing: Bool = false, notice: String?) -> VikiPanelState? {
        let isLive = mode == .live
        if !isLive {
            guard hud.phase == .failed else { return nil }
            return VikiPanelState(form: .typing, mood: .resting, words: "Couldn't finish", isEditing: false, takesText: false,
                                  stop: .dismiss, task: nil, card: hud.detail)
        }
        if starting {
            return VikiPanelState(form: .typing, mood: .resting, words: "Connecting…", isEditing: false, takesText: false,
                                  stop: .session, task: nil, card: nil)
        }
        let works = hud.phase == .working
        let hears = talking || talkPending || reconnecting || voice != .idle
        let form: Form = hears && !editing ? .voice : .typing
        let name = hud.name ?? "Working…"
        let card: String?
        if editing {
            card = nil
        } else if works {
            card = notice
        } else {
            switch hud.phase {
            case .answered, .asking, .failed: card = hud.detail ?? notice
            default: card = notice
            }
        }
        return VikiPanelState(form: form, mood: works ? .thinking : .listening,
                              words: form == .typing ? "Type a request" : reconnecting ? "Reconnecting…" : works ? name : "Listening",
                              isEditing: editing, takesText: true, stop: works ? .task : .session,
                              task: form == .typing && works ? (writing ? "Waiting while you type" : name) : nil, card: card.flatMap { $0.isEmpty ? nil : $0 })
    }
}
