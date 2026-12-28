import AppKit
import LiveExecution
import os

/// The microphone and the executor share one revision. Only the executor posts input.
@MainActor
internal final class EngineLiveSession {
    internal let metrics = EngineSpeechMetrics()
    internal var listening = false
    internal var ended = false
    internal var latest: String?
    internal var receipt: String?
    internal private(set) var recentCommands: [String] = []
    internal var reconnect: Task<Void, Never>?

    nonisolated deinit {}

    internal func finishSpeech() -> String? {
        reconnect?.cancel()
        reconnect = nil
        listening = false
        ended = false
        latest = nil
        defer { receipt = nil }
        return receipt
    }

    internal func restartRecognition() {
        _ = finishSpeech()
        listening = true
    }

    internal func reset() {
        _ = finishSpeech()
    }

    internal func issued(_ action: DesktopStep) {
        if recentCommands.last != action.name {
            recentCommands = Array((recentCommands + [action.name]).suffix(8))
        }
    }
}
