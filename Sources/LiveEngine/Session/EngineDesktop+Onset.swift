import Foundation
import LiveExecution
import os

extension EngineDesktop {
    /// An onset revokes native authority at once and opens a new utterance. Only an explicit takeover pauses a task.
    internal func receiveSpeechOnset() {
        live.metrics.begin()
        steer(live.latest ?? goals.current?.instruction)
    }

    internal func steer(_ fragment: String?) {
        // The user speaks again: after a pause inside the instruction, or while the task it started is
        // running. Nothing is revoked. The words continue what was said and the model reads what they
        // mean for the work in hand: more to do, a correction, or a stop.
        if live.listening || running, plans.resume() {
            live.listening = true
            live.ended = false
            return
        }
        withdraw(fragment)
        plans.begin()
    }

    private func withdraw(_ fragment: String?) {
        if goals.onset == .steer {
            goals.beginRevision()
            live.metrics.record(.steer)
        } else {
            receipts.removeAll()
            previousFragment = nil
        }
        previousFragment = fragment
        interrupt()
        lane.invalidate()
        live.reset()
        live.listening = true
        settledWords = nil
    }
}
