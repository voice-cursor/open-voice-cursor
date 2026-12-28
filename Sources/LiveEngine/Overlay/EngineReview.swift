import AppKit
import Carbon
import LiveExecution
import SwiftUI

/// What is about to happen is shown at a point on the screen for a time the model chooses.
/// The user can go on at once with Tab or stop the task with Escape; otherwise it goes on when the time is up.
/// While it is shown, Tab belongs to the review and reaches no application.
@MainActor
internal final class EngineReview {
    nonisolated private static let signature: OSType = 0x5654_5256
    private var hotkey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var tabbed = false
    private static weak var current: EngineReview?

    nonisolated deinit {}

    /// How the review ended, for the model.
    internal enum Outcome: String {
        case tab = "user pressed Tab to continue"
        case elapsed = "review interval elapsed"
    }

    internal func run(_ text: String, at point: DesktopStep.Point, for milliseconds: Int,
                      view: EngineDesktopInput, window: EngineWindow) async throws -> Outcome {
        guard view.isCurrent(on: window), let size = view.picture?.scene?.size else {
            throw EngineInputFailure.staleScene
        }
        let panel = EngineDrawingPanel.surface(window.bounds)
        let card = NSHostingView(rootView: EngineCallout(text: text))
        let fitted = card.fittingSize
        card.frame = CGRect(origin: EngineAnnotations.place(fitted, at: point, display: window.bounds,
                                                           scale: size.width / max(1, window.bounds.width)),
                            size: fitted)
        panel.contentView?.addSubview(card)
        panel.orderFrontRegardless()
        Self.current = self
        tabbed = false
        listen()
        defer {
            stopListening()
            panel.orderOut(nil)
            if Self.current === self { Self.current = nil }
        }
        let deadline = ContinuousClock.now + .milliseconds(milliseconds)
        while ContinuousClock.now < deadline, !tabbed {
            try await Task.sleep(for: .milliseconds(20))
        }
        return tabbed ? .tab : .elapsed
    }

    private func listen() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        if handler == nil {
            InstallEventHandler(GetEventDispatcherTarget(), Self.callback, 1, &spec, nil, &handler)
        }
        let identifier = EventHotKeyID(signature: Self.signature, id: 1)
        RegisterEventHotKey(UInt32(kVK_Tab), 0, identifier, GetEventDispatcherTarget(), 0, &hotkey)
    }

    private func stopListening() {
        if let hotkey { UnregisterEventHotKey(hotkey) }
        hotkey = nil
        if let handler { RemoveEventHandler(handler) }
        handler = nil
    }

    nonisolated private static let callback: EventHandlerUPP = { _, event, _ in
        guard let event else { return OSStatus(eventNotHandledErr) }
        var identifier = EventHotKeyID()
        let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                       EventParamType(typeEventHotKeyID),
                                       nil, MemoryLayout<EventHotKeyID>.size, nil, &identifier)
        guard status == noErr, identifier.signature == EngineReview.signature else {
            return OSStatus(eventNotHandledErr)
        }
        Task { @MainActor in EngineReview.current?.tabbed = true }
        return noErr
    }
}
