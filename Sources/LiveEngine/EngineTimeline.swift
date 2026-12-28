import AppKit
import LiveExecution
import os

/// One context per explicit sharing interval.
@MainActor
internal final class EngineTimeline {
    internal let session = UUID()
    internal let history = EngineEventHistory()
    internal private(set) var speech: UInt64 = 0
    private var previousWords = ""

    nonisolated deinit {}

    internal func revise(_ change: DesktopForecast.Update) {
        switch change {
        case .ready, .gap: return
        case .interim(let words), .local(let words), .partial(let words):
            guard !previousWords.utf8.elementsEqual(words.utf8) else { return }
            previousWords = words
        case .resumed: previousWords = ""
        }
        speech &+= 1
    }

    internal func end() {
        history.clear()
        previousWords = ""
    }
}
