/// The speech pipeline's changes to the words heard, for metrics.
public enum DesktopForecast {
    public enum Update: Sendable {
        /// The server finished reading the scene.
        case ready
        /// A volatile result from the on-device recognizer.
        case partial(String)
        /// A short local speech gap can flush an unsent revision.
        case gap
        /// Voice continued after a provisional pause. Revoke the last candidate.
        case resumed
        /// Cloud recognition is still revising these words.
        case interim(String)
        /// On-device recognition ended. Do not wait for a slow visual request.
        case local(String)
    }
}
