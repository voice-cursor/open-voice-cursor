import AppKit
import os
import LiveExecution

/// Before a command is carried out: streamed text may not outgrow a reply. The model decides what the
/// request calls for and the host carries it out, with no second opinion and no question to the user.
extension EngineDesktop {
    internal func admit(_ step: DesktopStep, batch: inout Batch, token: UUID) async throws -> Bool {
        if case .begin = step { batch.proposedText = "" }
        if case .delta(_, let text) = step {
            guard batch.proposedText.utf8.count + text.utf8.count <= DesktopReply.maximumResponseBytes
            else { throw DesktopReply.Failure.invalid }
            batch.proposedText += text
        }
        return true
    }
}
