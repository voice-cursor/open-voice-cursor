/// How the current task stands. Pure value so every transition can be tested without a window.
struct HUDState: Equatable {
    enum Phase: Equatable {
        case ready, listening, working
        /// The user took over with Esc. Stays here until the user resumes or gives a new task.
        case paused
        case stopped, failed, done
        /// The model needs an answer before it goes on.
        case asking
        /// The model ended the task with a reply, such as a summary. `detail` holds it.
        case answered
    }

    private(set) var phase: Phase = .ready
    private(set) var detail: String?
    /// What the task is, in the model's own few words.
    private(set) var name: String?
    /// Highest run seen. Events from older runs are late and ignored.
    private(set) var run = 0
    /// A Failed or Stopped card that Listening covers while the microphone hears something. Done is not kept: it
    /// shows for a moment and then looks like Ready, so bringing it back would show it again.
    private var covered: Card?

    private struct Card: Equatable {
        let phase: Phase
        let detail: String?
    }

    /// A task is in flight, so Stop has something to stop.
    var isActive: Bool { [.listening, .working].contains(phase) }

    /// Continue is only ever a user action, and only after the agent has let go. A stopped task is over.
    var isResumable: Bool { [.paused, .failed].contains(phase) }

    mutating func apply(_ event: SessionEvent) {
        if event.run < run { return }
        if event.run > run {
            run = event.run
            name = nil
        } else if phase == .paused {
            // Late events from the run the user took over must not wake it up.
            return
        }
        switch event.kind {
        case .started: set(.working, event.note.map { "“\($0)”" })
        case .titled: name = event.note
        case .finished: set(.done, event.note)
        case .answered: set(.answered, event.note)
        case .asked: set(.asking, event.note)
        case .paused: set(.paused, event.note)
        case .stopped: set(.stopped, event.note)
        case .failed: set(.failed, event.note)
        }
    }

    /// Voice status arrives outside the run numbering. Listening covers a Failed or Stopped card while the microphone
    /// hears something; the card comes back when the listening ends with nothing else in between.
    mutating func voice(listening: Bool) {
        // An open task keeps saying what it does, and can be stopped. The microphone button shows who listens.
        guard phase != .working else { return }
        // What the user has to read or answer stays; Talk shows on its own button.
        guard ![.paused, .asking, .answered].contains(phase) else { return }
        if listening {
            guard phase != .listening else { return }
            let card = Self.keptCards.contains(phase) ? Card(phase: phase, detail: detail) : nil
            set(.listening)
            covered = card
        } else if phase == .listening {
            let card = covered
            set(card?.phase ?? .ready, card?.detail)
        }
    }

    /// Hands-free is on and hears nothing: a Failed or Stopped card stays or comes back; elsewhere it says Listening.
    mutating func voiceWaiting() {
        voice(listening: covered == nil && !Self.keptCards.contains(phase))
    }

    private static let keptCards: [Phase] = [.failed, .stopped]

    mutating func stoppedByUser() { set(.stopped) }
    mutating func fail(_ text: String) { set(.failed, text) }

    private mutating func set(_ phase: Phase, _ detail: String? = nil) {
        self.phase = phase
        self.detail = detail
        covered = nil
    }
}
