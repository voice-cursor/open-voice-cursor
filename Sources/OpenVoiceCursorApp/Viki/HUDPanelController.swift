import AppKit
import Combine
import SwiftUI

@MainActor final class HUDController: ObservableObject {
    /// The field is open.
    @Published var typing = false
    /// The field has the keyboard, so the task waits.
    @Published var isWriting = false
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
        /// A session of a coding agent, or all of them.
        var showAgent: (String?) -> Void = { _ in }
        var showSettings: (SettingsPage) -> Void = { _ in }
    }

    private let model: AppModel
    let state = HUDController()
    private let panel: HUDPanel
    private let actions: Actions
    private var watches: Set<AnyCancellable> = []
    private var openedAt = ContinuousClock.now
    /// How often the field took the keyboard back since it opened, so that it never fights another app for it.
    private var returns = 0
    private var idle: Task<Void, Never>?
    private var focusing: Task<Void, Never>?
    /// An empty field closes after this long while a task waits for it.
    private let patience: Duration

    init(model: AppModel, actions: Actions = Actions(), patience: Duration = .seconds(10),
         makePanel: @MainActor (CGRect, NSWindow.StyleMask) -> HUDPanel = {
             HUDPanel(contentRect: $0, styleMask: $1, backing: .buffered, defer: false)
         }) {
        (self.model, self.actions, self.patience) = (model, actions, patience)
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
        model.$mode.combineLatest(model.$hud, model.reminders.$toasts.map(\.isEmpty)).receive(on: RunLoop.main)
            .sink { [weak self] mode, hud, isQuiet in self?.setVisible(mode == .live || hud.phase == .failed || !isQuiet) }
            .store(in: &watches)
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .sink { [weak self] _ in self?.replace() }.store(in: &watches)
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.activeSpaceDidChangeNotification)
            .sink { [weak self] _ in self?.panel.returnToSpaces() }.store(in: &watches)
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

    /// Opens the field. The microphone stays as it is. A running task sends no input until the field is sent or closed, or the
    /// user goes to another window.
    func typeTask() {
        guard model.canTakeTask else { return actions.open() }
        if !state.typing { (openedAt, returns) = (.now, 0) }
        state.typing = true
        setWriting(true)
        panel.allowsKey = true
        setVisible(true)
        panel.makeKeyAndOrderFront(nil)
    }

    /// Sends what was typed. With the microphone open Viki comes back; without it the pill stays the place to type.
    func submit() {
        let text = state.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        cancelTyping()
        // What nothing could take stays in the field.
        if model.submitTask(text) { state.text = "" }
    }

    /// Closes the field and keeps what was typed for the next time it opens.
    func cancelTyping() {
        state.typing = false
        setWriting(false)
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
    func showAgent(_ id: String?) { actions.showAgent(id) }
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
            panel.returnToSpaces()
        } else {
            panel.orderOut(nil)
        }
    }

    // MARK: Keyboard

    private func setWriting(_ writing: Bool) {
        state.isWriting = writing
        model.setTyping(writing)
        focusing?.cancel()
        focusing = writing ? Task { [weak self] in
            while !Task.isCancelled {
                self?.focusField()
                try? await Task.sleep(for: .milliseconds(50))
            }
        } : nil
        idle?.cancel()
        idle = writing ? Task { [weak self, patience] in
            while !Task.isCancelled {
                try? await Task.sleep(for: patience)
                guard !Task.isCancelled, let self else { return }
                // A task must not wait for a field that was opened and forgotten.
                if isEmpty, model.hud.phase == .working { return cancelTyping() }
            }
        } : nil
    }

    /// The panel can have the keyboard while the field in it does not: SwiftUI's own focus was seen to fail each time the field
    /// was opened again, and every letter was lost. So this makes sure that the field has it for as long as it is written in.
    private func focusField() {
        guard panel.isKeyWindow, !(panel.firstResponder is NSTextView), let field = Self.field(in: panel.contentView),
              panel.makeFirstResponder(field) else { return }
        // Taking the focus selects a draft, and the next letter would replace it.
        field.currentEditor()?.selectedRange = NSRange(location: (field.stringValue as NSString).length, length: 0)
    }

    private static func field(in view: NSView?) -> NSTextField? {
        guard let view else { return nil }
        if let field = view as? NSTextField, field.isEditable { return field }
        return view.subviews.lazy.compactMap { field(in: $0) }.first
    }

    /// Nothing is written, also not the letters of a Chinese or Japanese word that is not chosen yet.
    private var isEmpty: Bool {
        state.text.isEmpty && (panel.firstResponder as? NSTextView)?.hasMarkedText() != true
    }

    func windowDidBecomeKey(_ notification: Notification) {
        if state.typing, !state.isWriting { setWriting(true) }
    }

    func windowDidResignKey(_ notification: Notification) {
        guard state.typing else { return }
        // At once, because each letter typed until the field has the keyboard again goes to another app. But not inside the
        // change that is being told here.
        DispatchQueue.main.async { [weak self] in self?.lostKeyboard() }
    }

    /// The user went to another window, or something else took the keyboard, such as an app the task had just opened.
    private func lostKeyboard() {
        guard state.typing, !panel.isKeyWindow else { return }
        let left = model.lastUserPress.map { $0 > openedAt && $0.duration(to: .now) < .seconds(1) } ?? false
        if !left, returns < 3 {
            returns += 1
            panel.makeKeyAndOrderFront(nil)
        } else if isEmpty {
            state.typing = false
            setWriting(false)
            panel.allowsKey = false
        } else {
            // The words stay for when the user comes back to the field. Until then the task goes on.
            setWriting(false)
        }
    }
}
