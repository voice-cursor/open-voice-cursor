import AppKit
import LiveEngine
import MacDesktop
import Providers

/// One live session: the engine, its microphone and the monitor of the user's input.
@MainActor protocol LiveRun: AnyObject {
    func submit(_ text: String)
    func stop()
    /// The user is writing to the session. The task sends no input meanwhile, and what the microphone hears is not taken for a
    /// request.
    func setTyping(_ typing: Bool)
    /// When the user last clicked, or pressed a key with Command or Control. Input of the task does not count.
    var lastUserPress: ContinuousClock.Instant? { get }
    /// Settings that hold from the next request or input on.
    func apply(_ preferences: Preferences)
    /// The coding agents' news the user was shown last.
    func setReminders(_ reminders: [EngineReminder])
    /// Reads the words aloud when answers are, and nothing else goes on.
    func say(_ words: String)
    /// The display the session works on.
    var displayID: CGDirectDisplayID? { get }
    /// Goes on with an interrupted task from a new picture.
    func continueTask()
    /// Replaces any earlier voice. Throws when it was closed or replaced before the microphone opened.
    func startVoice(_ hearing: Hearing, onStatus: @escaping @Sendable (VoiceStatus) -> Void) async throws
    /// Takes effect before it returns, so a later start is never closed by an earlier stop.
    func stopVoice()
    /// Stops the task and releases capture, input monitoring, audio and network.
    func shutdown() async
}

struct LiveRequest {
    let config: ProviderConfig
    /// What turns the user's voice into words. Nil leaves the session without a voice.
    var hearing: Hearing?
    var recording = RecordingSwitch()
    var preferences = Preferences()
    var history: TaskHistory
}

struct LiveCallbacks {
    let onEvent: @Sendable (SessionEvent) -> Void
    let onAudioLevel: @Sendable (Double) -> Void
    /// The session ended by itself, with a reason to show, or without one when the user asked for it.
    let onEnded: @Sendable (String?) -> Void

    init(onEvent: @escaping @Sendable (SessionEvent) -> Void,
         onAudioLevel: @escaping @Sendable (Double) -> Void = { _ in },
         onEnded: @escaping @Sendable (String?) -> Void = { _ in }) {
        (self.onEvent, self.onAudioLevel, self.onEnded) = (onEvent, onAudioLevel, onEnded)
    }
}
