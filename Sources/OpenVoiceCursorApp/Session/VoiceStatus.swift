/// What the microphone of a session is doing.
enum VoiceStatus: String, Sendable {
    case listening, speaking, transcribing, off, failed
    /// The service does not take the key, or not for this model. Trying again would not help.
    case refused
    /// What was said had no words in it. Another status follows at once.
    case unheard
    /// The connection or the microphone was lost and is being opened again. Nothing is heard meanwhile.
    case reconnecting
}
