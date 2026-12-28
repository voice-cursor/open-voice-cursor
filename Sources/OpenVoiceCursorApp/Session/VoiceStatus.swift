/// What the microphone of a session is doing.
enum VoiceStatus: String, Sendable {
    case listening, speaking, transcribing, off, failed
    /// What was said had no words in it. Another status follows at once.
    case unheard
    /// The connection or the microphone was lost and is being opened again. Nothing is heard meanwhile.
    case reconnecting
}
