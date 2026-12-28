import AppKit
import MacDesktop
import SwiftUI

/// Opens the right list in System Settings and floats a card over it with the app on it, to drag into the list.
/// It leaves by itself once macOS says the permission is given.
@MainActor final class PermissionGuide {
    /// What the card says. The lists of System Settings differ between releases of macOS.
    enum Card: Equatable {
        case drag(String)
        /// Nothing can be dropped on this list.
        case tell(String)

        var words: String {
            switch self {
            case .drag(let words), .tell(let words): return words
            }
        }

        init?(_ permission: Permission, on system: OperatingSystemVersion) {
            // From macOS 27.3 on, Screen Recording ignores a dropped app, and Accessibility asks for its own confirmations.
            let takesDrops = (system.majorVersion, system.minorVersion) < (27, 3)
            switch permission {
            case .screen:
                self = takesDrops ? .drag("Drag Open Voice Cursor to the list above so it can see your screen")
                    : .tell("Turn on Open Voice Cursor above, or add it with +")
            case .accessibility:
                self = takesDrops ? .drag("Drag Open Voice Cursor to the list above so it can click and type")
                    : .tell("Add Open Voice Cursor in System Settings and confirm")
            case .microphone: return nil
            }
        }
    }

    /// What the guide asks of macOS. Tests put their own here.
    struct Desk {
        var system = ProcessInfo.processInfo.operatingSystemVersion
        var isGranted: @MainActor (Permission) -> Bool = { Permissions.isGranted($0.access) }
        /// Drops what macOS remembers about this app for one permission.
        var forget: @MainActor (Permission) async -> Void = { await Permissions.forget($0.access) }
        /// Puts the app in the Screen Recording list, switched off.
        var enlist: @MainActor () -> Void = { _ = CGRequestScreenCaptureAccess() }
        var openSettings: @MainActor (Permission) -> Void = { NSWorkspace.shared.open(Permissions.settingsURL(for: $0.access)) }
        var comeBack: @MainActor () -> Void = { NSApp.activate(ignoringOtherApps: true) }
        var showsCard = true
    }

    private(set) var asked: Permission?
    private var forgotten: Set<Permission> = []
    private let desk: Desk
    private var work: Task<Void, Never>?
    private var panel: NSPanel?
    private var placement = GuidePlacement()
    private var grip: CGPoint?

    init(desk: Desk = Desk()) { self.desk = desk }

    func show(_ permission: Permission) {
        close()
        guard !desk.isGranted(permission), let card = Card(permission, on: desk.system) else { return }
        asked = permission
        work = Task { [weak self, desk] in
            // The workbench comes forward first when a start stopped here; System Settings has to end up over it.
            try? await Task.sleep(for: .milliseconds(100))
            guard !Task.isCancelled else { return }
            // A grant for a build signed differently shows as on in System Settings but does not count, and its switch
            // cannot repair it. Once per launch only: Screen Recording may count just after a restart, and a second press
            // must not take it away again.
            if self?.forgotten.insert(permission).inserted == true { await desk.forget(permission) }
            guard !Task.isCancelled else { return }
            if permission == .screen, case .tell = card { desk.enlist() }
            desk.openSettings(permission)
            if desk.showsCard { self?.makePanel(card) }
            await self?.watch(permission)
        }
    }

    func close() {
        work?.cancel()
        work = nil
        asked = nil
        panel?.orderOut(nil)
        panel = nil
        grip = nil
        placement = GuidePlacement()
    }

    private func watch(_ permission: Permission) async {
        var sawSettings = false, nextCheck = ContinuousClock.now
        while !Task.isCancelled {
            if ContinuousClock.now >= nextCheck {
                nextCheck = .now + .milliseconds(250)
                if desk.isGranted(permission) {
                    close()
                    return desk.comeBack()
                }
                let isRunning = GuidePlacement.settings != nil
                if isRunning { sawSettings = true } else if sawSettings { return close() }
            }
            place()
            // About once a frame while visible, so the card keeps up with a moving window.
            try? await Task.sleep(for: .milliseconds(panel?.isVisible == true ? 16 : 100))
        }
    }

    // MARK: The card

    private func makePanel(_ card: Card) {
        let panel = GuidePanel(contentRect: CGRect(origin: .zero, size: GuidePlacement.size),
                               styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.collectionBehavior = [.transient, .fullScreenAuxiliary]
        panel.contentView = NSHostingView(rootView: PermissionGuideView(
            card: card,
            back: { [weak self] in
                self?.close()
                self?.desk.comeBack()
            },
            move: { [weak self] ended in self?.move(ended: ended) }))
        self.panel = panel
    }

    private func place() {
        guard let panel, grip == nil else { return }
        guard let settings = GuidePlacement.settings,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == settings.processIdentifier,
              let window = GuidePlacement.window(of: settings.processIdentifier),
              let screen = NSScreen.screens.max(by: { $0.frame.overlap(window) < $1.frame.overlap(window) }),
              let frame = placement.frame(over: window, on: screen.visibleFrame, now: ProcessInfo.processInfo.systemUptime)
        else { return panel.orderOut(nil) }
        if panel.frame != frame { panel.setFrame(frame, display: true) }
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    /// Screen coordinates, which do not move with the panel. Once moved, the card stays where the user put it.
    private func move(ended: Bool) {
        guard let panel else { return }
        let mouse = NSEvent.mouseLocation
        let held = grip ?? CGPoint(x: mouse.x - panel.frame.minX, y: mouse.y - panel.frame.minY)
        panel.setFrameOrigin(CGPoint(x: mouse.x - held.x, y: mouse.y - held.y))
        placement.moved = panel.frame
        grip = ended ? nil : held
    }
}

/// Never takes the keyboard: typing belongs to System Settings and the password question it may ask.
private final class GuidePanel: NSPanel {
    nonisolated deinit {}
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
