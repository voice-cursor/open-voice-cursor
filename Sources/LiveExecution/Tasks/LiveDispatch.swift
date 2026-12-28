import Foundation

/// Dispatch never proves the requested business outcome.
public enum LiveDispatch: String, Sendable {
    /// No input sent.
    case refused
    /// No input attempted. The model can choose a different installed application identifier.
    case applicationUnavailable
    /// Input sent. Read the next frame to verify the effect.
    case posted
    /// The host cannot prove whether the input was posted. Never automatically retry.
    case uncertain
}
