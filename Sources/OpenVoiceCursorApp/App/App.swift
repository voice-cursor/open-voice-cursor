import AppKit
import LiveEngine
import Combine
import SwiftUI

@main
enum OpenVoiceCursorMain {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let delegate = AppDelegate(model: AppModel(backend: SystemBackend()))
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

/// The workbench window, Viki at the top right, the menus and the shortcut, and how they hand over to each other.
@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    /// What the app asks of macOS about itself. Tests put their own here, so no window reaches the screen.
    struct Desk {
        var activate: @MainActor () -> Void = { NSApp.activate(ignoringOtherApps: true) }
        /// Hides the workbench and gives the keyboard back to the app the user was in.
        var stepAside: @MainActor () -> Void = { NSApp.hide(nil) }
        var isInFront: @MainActor () -> Bool = { NSApp.isActive }
        var makeWindow: @MainActor (NSViewController) -> NSWindow = { NSWindow(contentViewController: $0) }
        var openRecordings: () -> Void = { AppDelegate.revealRecordings(at: SessionRecorder.defaultFolder) }
        /// Who asks the app to quit, and how it comes back when that was System Settings.
        var quitSender: @MainActor () -> String? = { Relaunch.quitSender() }
        var relaunch: @MainActor () -> Void = { Relaunch.afterQuit() }
        /// The longest wait for the other app to be in front.
        var patience: Duration = .seconds(1)
    }

    let model: AppModel
    let place = BenchPlace()
    var hud: HUDPanelController?
    private let desk: Desk
    private var window: NSWindow?
    private var statusItem: NSStatusItem?
    private var items: [Item: NSMenuItem] = [:]
    private var shortcut: ShortcutKeeper?
    private var watches: Set<AnyCancellable> = []

    private enum Item: CaseIterable {
        case voice, type, stop, resume, end, open, history, settings, quit
    }

    init(model: AppModel, desk: Desk = Desk()) {
        (self.model, self.desk) = (model, desk)
        super.init()
    }

    // MARK: Life of the app

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = makeMainMenu()
        // Curly quotes would make the settings file unreadable, and change what a request says.
        for name in ["NSAutomaticQuoteSubstitutionEnabled", "NSAutomaticDashSubstitutionEnabled"] { UserDefaults.standard.set(false, forKey: name) }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = VikiCloudView.menuBarImage()
        item.menu = makeMenu()
        statusItem = item
        makeHUD()
        shortcut = ShortcutKeeper { [weak self] in self?.hud?.switchInput() }
        model.$preferences.sink { [weak self] in self?.apply($0) }.store(in: &watches)
        model.reminders.isInView = { [weak self] id in self?.window?.isKeyWindow == true && self?.place.page == .agent(id) }
        model.$preferences.map { ($0.codingAgents, $0.agentReminders) }.removeDuplicates(by: ==).receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.model.reminders.follow() }.store(in: &watches)
        model.loadSavedKey()
        ChromeLink.shared.start()
        Task { await model.lookForKey() }
        Task { await model.checkKeys() }
        Task { await model.history.load() }
        showWorkbench()
    }

    func makeHUD(makePanel: (@MainActor (CGRect, NSWindow.StyleMask) -> HUDPanel)? = nil) {
        let actions = HUDPanelController.Actions(
            open: { [weak self] in
                guard let self else { return }
                Task { await self.start(self.model.preferredInput) }
            },
            showHome: { [weak self] in self?.showWorkbench(.home) },
            showTask: { [weak self] in self?.showLastTask() },
            showAgent: { [weak self] in self?.showWorkbench($0.map { .agent($0) } ?? .agents) },
            showSettings: { [weak self] in self?.showSettings($0) })
        hud = makePanel.map { HUDPanelController(model: model, actions: actions, makePanel: $0) }
            ?? HUDPanelController(model: model, actions: actions)
    }

    private func apply(_ preferences: Preferences) {
        shortcut?.hold(Shortcut.effective(preferences.shortcuts.switchMode))
        window?.appearance = Self.appearance(preferences.theme)
    }

    private static func appearance(_ theme: Preferences.Appearance) -> NSAppearance? {
        switch theme {
        case .system: return nil
        case .dark: return NSAppearance(named: .darkAqua)
        case .light: return NSAppearance(named: .aqua)
        }
    }

    /// A click on the Dock icon, or opening the app again. The visible-windows flag also counts Viki, so it is ignored.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showWorkbench()
        return false
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        // The user may be back from System Settings, with other permissions or other shortcuts.
        shortcut?.hold(Shortcut.effective(model.preferences.shortcuts.switchMode))
        Task { await model.refreshPermissions() }
        model.warmUp()
        if model.preferences.checkForUpdates { Task { await model.updates.lookIfDue() } }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if let sender = desk.quitSender(), Relaunch.settings.contains(sender) { desk.relaunch() }
        guard model.hasLive else { return .terminateNow }
        Task {
            await model.finish()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    // MARK: Sessions

    /// Starts a session, or goes back to the one that runs, and gets out of its way. With `words` they are its first request.
    func start(_ input: AppModel.Input, words: String? = nil) async {
        let wasLive = model.hasLive
        if !wasLive {
            // The shortcut and the menus lead to the setup too.
            await model.refreshPermissions()
            if model.setupNeeded != nil { return showSetup() }
        }
        guard await model.open(input) else {
            // A key the service no longer takes shows only now.
            if model.setupNeeded != nil { return showSetup() }
            // Quiet when the press was taken back or came twice; otherwise the workbench says what is missing.
            if model.notice != nil { showWorkbench(.home) }
            return
        }
        desk.stepAside()
        guard let words else {
            if input == .typing, !wasLive { hud?.typeTask() }
            return
        }
        // A task that is run again leaves alone what stands in the field.
        if place.draft == words { place.draft = "" }
        await waitForOtherApp()
        model.submitTask(words)
    }

    /// The first picture and the first key have to be of the app the user means, not of the workbench.
    private func waitForOtherApp() async {
        let limit = ContinuousClock.now + desk.patience
        while desk.isInFront(), ContinuousClock.now < limit { try? await Task.sleep(for: .milliseconds(20)) }
    }

    /// Also when the user has closed it before: nothing starts without what it asks for.
    private func showSetup() {
        place.isSetupClosed = false
        showWorkbench(.home)
    }

    // MARK: Workbench

    func showWorkbench(_ page: BenchPlace.Page? = nil) {
        if let page { place.page = page }
        desk.activate()
        if let window {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
            return
        }
        let actions = Workbench.Actions(
            voice: { [weak self] in Task { await self?.start(.voice) } },
            send: { [weak self] words in Task { await self?.start(.typing, words: words) } },
            resume: { [weak self] in self?.desk.stepAside() },
            showRecordings: { [weak self] in self?.desk.openRecordings() })
        let host = NSHostingController(rootView: Workbench(model: model, place: place, actions: actions))
        // The window has its own size; the page fits into it.
        host.sizingOptions = [.minSize]
        let window = desk.makeWindow(host)
        window.title = "Open Voice Cursor"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        // An empty toolbar makes the title bar as high as the title row, so the window's buttons stand level with the title.
        window.toolbar = NSToolbar()
        window.toolbarStyle = .unifiedCompact
        window.isReleasedWhenClosed = false
        window.identifier = NSUserInterfaceItemIdentifier("workbench")
        window.appearance = Self.appearance(model.preferences.theme)
        window.delegate = self
        window.setContentSize(CGSize(width: 1180, height: 760))
        window.center()
        self.window = window
        window.makeKeyAndOrderFront(nil)
        // No button wears the ring of the keyboard before the user presses Tab.
        window.makeFirstResponder(nil)
        // On a small screen the window's own buttons stay in reach.
        if let room = window.screen?.visibleFrame, !room.contains(window.frame) { window.setFrame(window.frame.intersection(room), display: true) }
    }

    func showSettings(_ page: SettingsPage) {
        place.show(page)
        showWorkbench()
    }

    func showLastTask() {
        showWorkbench(model.history.tasks.first.map { .task($0.id) } ?? .tasks)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        Task { await model.refreshPermissions() }
    }

    // MARK: Menus

    /// With no target, an action goes to the focused field or window, which decides what it allows.
    private func makeMainMenu() -> NSMenu {
        let name = "Open Voice Cursor"
        let app = NSMenu(title: name)
        app.addItem(withTitle: "About \(name)", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.addItem(withTitle: "Check for Updates…", action: #selector(checkForUpdates), keyEquivalent: "").target = self
        app.addItem(.separator())
        app.addItem(withTitle: "Settings…", action: #selector(settings), keyEquivalent: ",").target = self
        app.addItem(.separator())
        app.addItem(withTitle: "Hide \(name)", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "Quit \(name)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let window = NSMenu(title: "Window")
        window.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        window.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        let main = NSMenu()
        for menu in [app, edit, window] { main.addItem(withTitle: menu.title, action: nil, keyEquivalent: "").submenu = menu }
        return main
    }

    func makeMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self
        func add(_ id: Item, _ title: String, _ key: String = "", _ action: Selector) {
            let entry = NSMenuItem(title: title, action: action, keyEquivalent: key)
            entry.target = self
            items[id] = entry
            menu.addItem(entry)
        }
        add(.voice, "Start with Voice", "", #selector(talk))
        add(.type, "Type a Request", "t", #selector(typeTask))
        add(.stop, "Stop", ".", #selector(stop))
        add(.resume, "Continue", "", #selector(resume))
        add(.end, "End Session", "", #selector(end))
        menu.addItem(.separator())
        add(.open, "Open Workbench", "", #selector(open))
        add(.history, "Task History…", "", #selector(showHistory))
        add(.settings, "Settings…", ",", #selector(settings))
        menu.addItem(.separator())
        add(.quit, "Quit Open Voice Cursor", "q", #selector(quit))
        return menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        items[.voice]?.title = !model.hasLive ? "Start with Voice"
            : model.talking || model.talkPending ? "Turn the Microphone Off" : "Turn the Microphone On"
        items[.voice]?.isEnabled = model.canSpeak || model.setupNeeded != nil
        items[.voice]?.toolTip = model.canSpeak || model.setupNeeded != nil ? nil : AppModel.needsVoice
        items[.stop]?.isEnabled = model.canStop
        items[.resume]?.isEnabled = model.canContinue
        items[.end]?.isEnabled = model.mode == .live
    }

    @objc private func talk() {
        Task {
            if model.hasLive { await model.toggleTalk() } else { await start(.voice) }
        }
    }

    @objc private func typeTask() {
        if model.hasLive { hud?.typeTask() } else { Task { await start(.typing) } }
    }

    @objc private func stop() { model.stop() }
    @objc private func resume() { model.continueTask() }
    @objc private func end() { model.endSession() }
    @objc private func open() { showWorkbench() }
    @objc private func showHistory() { showWorkbench(.tasks) }
    @objc private func settings() { showSettings(place.settings) }
    @objc private func checkForUpdates() {
        showSettings(.general)
        Task { await model.updates.look() }
    }
    @objc private func quit() { NSApp.terminate(nil) }

    nonisolated static func revealRecordings(at folder: String, open: (URL) -> Void = { NSWorkspace.shared.open($0) }) {
        let manager = FileManager.default
        if !manager.fileExists(atPath: folder) {
            try? manager.createDirectory(atPath: folder, withIntermediateDirectories: true,
                                         attributes: [.posixPermissions: 0o700])
            chmod(folder, 0o700)
        }
        open(URL(fileURLWithPath: folder, isDirectory: true))
    }
}
