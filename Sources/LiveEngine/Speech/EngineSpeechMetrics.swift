import Foundation
import LiveExecution
import os

/// Monotonic intervals only. Never store command arguments, text, images or application names here.
@MainActor
internal final class EngineSpeechMetrics {
    internal enum Stage: String {
        case onset, steer, partial, cloud, local, boundary, transcript, prediction, audio, proposal
        case post, observed, reused, coalesced, expired, revoked, replaced, waiting, scene, next, promoted
    }

    internal func duration(_ stage: String, since start: ContinuousClock.Instant) {
        let elapsed = Int(start.duration(to: .now) / .milliseconds(1))
        let event = "segment=\(sequence) stage=\(stage) durationMs=\(elapsed)"
        EngineLog.log.notice("Desktop latency \(event, privacy: .public)")
    }

    private var start: ContinuousClock.Instant?
    private var sequence = 0
    private var seen = Set<Stage>()

    nonisolated deinit {}

    internal func begin() {
        sequence += 1
        seen.removeAll()
        start = .now
        record(.onset)
    }

    internal func receive(_ update: DesktopForecast.Update) {
        switch update {
        case .partial: record(.partial)
        case .interim: record(.cloud)
        case .local: record(.local)
        case .resumed: record(.revoked)
        case .gap, .ready: break
        }
    }

    internal func record(_ stage: Stage) {
        guard let start else { return }
        switch stage {
        case .post, .observed, .prediction, .proposal, .next, .promoted, .replaced, .scene, .revoked: break
        default: guard seen.insert(stage).inserted else { return }
        }
        let elapsed = Int(start.duration(to: .now) / .milliseconds(1))
        let record = "segment=\(sequence) stage=\(stage.rawValue) elapsedMs=\(elapsed)"
        EngineLog.log.notice("Desktop timing \(record, privacy: .public)")
    }
}
