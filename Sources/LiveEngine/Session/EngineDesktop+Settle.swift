import AppKit
import Darwin
import LiveExecution

extension EngineDesktop {
    /// What kind of trouble an error is. Only three kinds stop a task without the user: the session may
    /// not run (signed out, another feature has the microphone), a macOS permission or the picture of the
    /// screen is gone, or the connection stays lost. Everything else is something the model is told about
    /// and can work around: an input that was not sent, a reply that could not be read.
    internal static func fault(_ error: Error) -> DesktopRecovery.Failure {
        if error is CancellationError || error is EngineServiceRefusal { return .blocked }
        if let fault = error as? EngineWindow.Failure {
            let gone = ["permission_lost", "screen_recording_permission_required", "accessibility_permission_required",
                        "interrupted", "stream_stopped", "screen_changed", "screen_unavailable"]
            return gone.contains(fault.code) ? .blocked : .scene
        }
        // Without a picture there is nothing to show the model: the session cannot go on.
        if case EngineSubmission.Failure.unreadable = error { return .blocked }
        if case EngineProvider.Failure.unavailable = error { return .blocked }
        if error is DesktopStreams.Failure || error is URLError { return .transport }
        if error is DesktopReply.Failure || error is DecodingError { return .response }
        if case EngineProvider.Failure.malformed = error { return .response }
        return .scene
    }

    internal func checkAccess(_ provider: EngineProvider) throws {
        guard provider.isCurrent else { throw CancellationError() }
        try window.check()
    }

    /// The rest of the reply goes on at once after an input: the next picture comes when the reply is over.
    /// Only an app that did not come to the front stops it, because keys meant for it would go elsewhere.
    internal func refreshAfterInput(_ step: DesktopStep, batch: inout Batch, token: UUID) async throws -> String? {
        batch.requiresNewCoordinates = true
        guard case .open = step else { return nil }
        batch.view = try EngineDesktopInput(window)
        if !window.openedInFront {
            batch.closed = true
            return "the app was not in front after ten seconds; the rest of the reply was not carried out"
        }
        return nil
    }

    /// A move took the pointer to another display. The picture follows it there, and coordinates of the
    /// old picture mean nothing on the new one.
    internal func noteDisplayChange(batch: inout Batch) {
        guard let point = CGEvent(source: nil)?.location,
              let display = EngineWindow.displays().first(where: { $0.frame.contains(point) }),
              display.id != window.screenID else { return }
        receipts.append("The pointer changed displays. Wait for a fresh picture.")
        batch.closed = true
    }

    /// The picture after a reply is sampled one second after its latest command, whether or
    /// not the screen has finished changing. The model sees what is there and waits when it wants a later one.
    internal static let sampleDelay = 1.0

    /// Wait until the picture after the reply's last input is due. In Chrome with its extension the page
    /// says when: see `PageSettle`.
    internal func sample(token: UUID) async throws {
        let posted = lastPost.map(EngineClock.seconds) ?? EngineClock.now
        if ChromeLink.shared.isInFront, try await settleChrome(since: posted, token: token) { return }
        let remaining = posted + Self.sampleDelay - EngineClock.now
        if remaining > 0 { try await Task.sleep(for: .milliseconds(Int(remaining * 1000))) }
        try validate(token)
    }

    /// Asks the front tab every 50 ms until `PageSettle` says the picture is due. False when Chrome left the
    /// front or the extension stopped answering: the fixed second applies then.
    private func settleChrome(since posted: Double, token: UUID) async throws -> Bool {
        var settle = PageSettle()
        var loading = false
        while true {
            try validate(token)
            guard ChromeLink.shared.isInFront, let tab = try? await ChromeLink.shared.frontTab() else { return false }
            loading = loading || tab.loading
            let elapsed = EngineClock.now - posted
            if settle.isDue(elapsed: elapsed, url: tab.url, loading: tab.loading) {
                EngineTrace.record("settle", ["by": "chrome", "ms": "\(Int(elapsed * 1000))", "loaded": loading ? "yes" : "no"])
                try validate(token)
                return true
            }
            try await Task.sleep(for: .milliseconds(50))
        }
    }
}
