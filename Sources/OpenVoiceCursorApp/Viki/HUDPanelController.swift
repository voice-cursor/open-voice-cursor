import AppKit
import Combine
import SwiftUI

@MainActor final class HUDController: ObservableObject {
    /// The field is open.
    @Published var typing = false
    @Published var text = ""
    @Published var side = HUDLayout.Side.right
}

/// Viki at the top right: the one thing on screen while a session runs.
@MainActor final class HUDPanelController: NSObject, NSWindowDelegate {
    struct Actions {
        /// Starts a session the way the user has chosen.
        var open: () -> Void = {}
        var showHome: () -> Void = {}
        /// The task whose answer the card shows.
        var showTask: () -> Void = {}
        var showSettings: (SettingsPage) -> Void = { _ in }
    }

    private let model: AppModel
    let state = HUDController()
    private let panel: HUDPanel
    private let actions: Actions
    private var watches: Set<AnyCancellable> = []

    init(model: AppModel, actions: Actions = Actions(),
         makePanel: @MainActor (CGRect, NSWindow.StyleMask) -> HUDPanel = {
             HUDPanel(contentRect: $0, styleMask: $1, backing: .buffered, defer: false)
         }) {
        (self.model, self.actions) = (model, actions)
        panel = makePanel(CGRect(x: 0, y: 0, width: 160, height: 100), [.nonactivatingPanel, .borderless])
        super.init()
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .statusBar
        panel.hidesOnDeactivate = false
        // The workbench steps aside by hiding the app. The panel is what stays.
        panel.canHide = false
        // Always in light glass, whatever the theme of the Mac.
        panel.appearance = NSAppearance(named: .aqua)
        panel.becomesKeyOnlyIfNeeded = true
        panel.isReleasedWhenClosed = false
        panel.acceptsMouseMovedEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.setAccessibilityLabel("Open Voice Cursor")
        panel.delegate = self
        panel.place = { [weak self] size in HUDLayout.frame(for: size, in: self?.visible ?? .zero, side: self?.state.side ?? .right) }
        let host = NSHostingController(rootView: HUDView(model: model, hud: state, panel: self))
        host.sizingOptions = [.preferredContentSize]
        panel.contentViewController = host

        // Words typed for one session are never left for the next, which may use another key. Runs at once, not
        // on the next turn of the main loop, so nothing can be sent in between.
        model.$mode.dropFirst().filter { $0 != .live }.sink { [weak self] _ in self?.discardTyping() }.store(in: &watches)
        model.$mode.combineLatest(model.$hud).receive(on: RunLoop.main)
            .sink { [weak self] mode, hud in self?.setVisible(mode == .live || hud.phase == .failed) }
            .store(in: &watches)
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .sink { [weak self] _ in self?.replace() }.store(in: &watches)
    }

    /// Of the display the session works on.
    private var visible: CGRect {
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        let shared = model.displayID.flatMap { id in
            NSScreen.screens.first { ($0.deviceDescription[key] as? NSNumber)?.uint32Value == id }
        }
        return (shared ?? NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
    }

    // MARK: Voice and typing

    /// Opens the field. The microphone stays as it is and a running task goes on.
    func typeTask() {
        guard model.canTakeTask else { return actions.open() }
        state.typing = true
        model.setTyping(true)
        panel.allowsKey = true
        setVisible(true)
        panel.makeKeyAndOrderFront(nil)
    }

    /// Sends what was typed. With the microphone open Viki comes back; without it the pill stays the place to type.
    func submit() {
        let text = state.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        state.text = ""
        cancelTyping()
        model.submitTask(text)
    }

    /// Closes the field and keeps what was typed for the next time it opens.
    func cancelTyping() {
        state.typing = false
        model.setTyping(false)
        panel.allowsKey = false
        guard panel.isKeyWindow else { return }
        // Hands the keyboard back to the app the user was in.
        panel.orderOut(nil)
        panel.orderFrontRegardless()
    }

    /// From typing to voice and back, for the cloud and the shortcut.
    func switchInput() {
        guard model.hasLive else { return actions.open() }
        // Nothing can hear the user, so the field is all there is to switch to.
        guard model.canSpeak else { return typeTask() }
        if state.typing, model.talking {
            cancelTyping()
        } else if !model.talking, !model.talkPending {
            if state.typing { cancelTyping() }
            Task { await model.toggleTalk() }
        } else {
            typeTask()
        }
    }

    private func discardTyping() {
        state.text = ""
        if state.typing { cancelTyping() }
    }

    func stop(_ stop: VikiPanelState.Stop) {
        switch stop {
        case .task: model.stop()
        case .session: model.endSession()
        case .dismiss: model.dismissFailure()
        }
    }

    func showHome() { actions.showHome() }
    func showTask() { actions.showTask() }
    func showSettings(_ page: SettingsPage) { actions.showSettings(page) }

    // MARK: Place

    /// Dropped after a drag: the panel goes to the third of the screen the pointer is in.
    func dropped() {
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) }
        guard let frame = screen?.frame else { return }
        state.side = HUDLayout.Side.at(NSEvent.mouseLocation.x, in: frame)
        replace()
    }

    private func replace() { panel.setFrame(panel.frame, display: true) }

    private func setVisible(_ visible: Bool) {
        if visible {
            replace()
            panel.orderFrontRegardless()
        } else {
            panel.orderOut(nil)
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        guard state.typing, state.text.isEmpty else { return }
        state.typing = false
        model.setTyping(false)
        panel.allowsKey = false
    }
}
