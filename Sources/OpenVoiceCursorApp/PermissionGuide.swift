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

/// Where the card goes, from window geometry alone, which can be read before any permission is given.
struct GuidePlacement {
    static let size = CGSize(width: 460, height: 96)
    /// The width of System Settings' sidebar on macOS 26 and 27.
    static let sidebar: CGFloat = 232

    /// Where the user dragged the card.
    var moved: CGRect?
    private var seen: CGRect?
    private var since: TimeInterval = 0
    private var hasSettled = false

    /// Nil until the window has held still for a moment: System Settings opens at one size and then changes it.
    mutating func frame(over window: CGRect, on screen: CGRect, now: TimeInterval) -> CGRect? {
        if !hasSettled {
            if seen != window { (seen, since) = (window, now) }
            guard now - since >= 0.5 else { return nil }
            hasSettled = true
        }
        return moved ?? Self.frame(over: window, on: screen)
    }

    /// At the bottom of the pane beside the sidebar, and always whole on the screen.
    static func frame(over window: CGRect, on screen: CGRect) -> CGRect {
        let x = min((window.minX + sidebar + window.maxX - size.width) / 2, window.maxX - 16 - size.width)
        return CGRect(x: min(max(x, screen.minX + 12), screen.maxX - size.width - 12),
                      y: min(max(window.minY + 16, screen.minY + 12), screen.maxY - size.height - 12),
                      width: size.width, height: size.height)
    }

    @MainActor static var settings: NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.systempreferences").first
    }

    @MainActor static func window(of process: pid_t) -> CGRect? {
        guard let top = NSScreen.screens.first?.frame.maxY,
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        else { return nil }
        return window(in: windows, of: process, top: top)
    }

    /// The main window in AppKit coordinates, or nil while a sheet or a file chooser is over it: the card would hide its
    /// buttons. `windows` go from front to back.
    static func window(in windows: [[String: Any]], of process: pid_t, top: CGFloat) -> CGRect? {
        let levels = 0...NSWindow.Level.modalPanel.rawValue
        let own = windows.compactMap { window -> (frame: CGRect, isMain: Bool)? in
            guard window[kCGWindowOwnerPID as String] as? pid_t == process,
                  let layer = window[kCGWindowLayer as String] as? Int, levels.contains(layer),
                  let bounds = window[kCGWindowBounds as String] as? [String: CGFloat],
                  let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                  // Smaller than any sheet: tooltips and strips.
                  frame.width >= 200, frame.height >= 100 else { return nil }
            return (frame, layer == 0 && frame.width >= 300 && frame.height >= 300)
        }
        guard let front = own.first, front.isMain, !own.dropFirst().contains(where: \.isMain) else { return nil }
        return CGRect(x: front.frame.minX, y: top - front.frame.maxY, width: front.frame.width, height: front.frame.height)
    }
}

private extension CGRect {
    func overlap(_ other: CGRect) -> CGFloat {
        let shared = intersection(other)
        return shared.isNull ? 0 : shared.width * shared.height
    }
}

struct PermissionGuideView: View {
    let card: PermissionGuide.Card
    let back: () -> Void
    /// The background moves the card; true when the drag ends.
    let move: (_ ended: Bool) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "arrow.up").font(.system(size: 22, weight: .black)).frame(width: 26, height: 26)
                    .keyframeAnimator(initialValue: CGFloat(1), repeating: !reduceMotion) { arrow, scale in
                        arrow.scaleEffect(x: 1, y: scale, anchor: .bottom)
                    } keyframes: { _ in
                        LinearKeyframe(1, duration: 0.6)
                        CubicKeyframe(1.3, duration: 0.15)
                        CubicKeyframe(1, duration: 0.2)
                    }
                    .accessibilityHidden(true)
                Text(card.words).font(.system(size: 12, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
            }
            .padding(.leading, 36)
            HStack(spacing: 12) {
                Button(action: back) {
                    Image(systemName: "chevron.left").font(.system(size: 12, weight: .semibold))
                        .frame(width: 24, height: 24).background(.primary.opacity(0.06), in: Circle())
                }
                .buttonStyle(.plain).help("Back to Open Voice Cursor").accessibilityLabel("Back to Open Voice Cursor")
                app
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .frame(width: GuidePlacement.size.width, height: GuidePlacement.size.height)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 2).onChanged { _ in move(false) }.onEnded { _ in move(true) })
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.primary.opacity(0.18)))
    }

    @ViewBuilder private var app: some View {
        let row = HStack(spacing: 8) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)).resizable().frame(width: 24, height: 24)
                .accessibilityHidden(true)
            Text("Open Voice Cursor").font(.system(size: 13, weight: .medium))
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8).frame(height: 36)
        if case .drag = card {
            row.background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(.primary.opacity(0.1)))
                .overlay { AppDragSource() }
        } else {
            row
        }
    }
}

/// Drags the app itself, as from Finder.
private struct AppDragSource: NSViewRepresentable {
    func makeNSView(context: Context) -> Source { Source() }
    func updateNSView(_ view: Source, context: Context) {}

    final class Source: NSView, NSDraggingSource {
        init() {
            super.init(frame: .zero)
            setAccessibilityElement(true)
            setAccessibilityRole(.button)
            setAccessibilityLabel("Open Voice Cursor application")
            setAccessibilityHelp("Drag it to the list in System Settings, or use the Add button there.")
        }

        required init?(coder: NSCoder) { nil }
        nonisolated deinit {}
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        // Otherwise the card itself moves instead of the app being dragged out of it.
        override var mouseDownCanMoveWindow: Bool { false }
        override func mouseDown(with event: NSEvent) {}
        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }

        override func mouseDragged(with event: NSEvent) {
            let url = Bundle.main.bundleURL, point = convert(event.locationInWindow, from: nil)
            let item = NSDraggingItem(pasteboardWriter: url as NSURL)
            item.setDraggingFrame(CGRect(x: point.x - 16, y: point.y - 16, width: 32, height: 32),
                                  contents: NSWorkspace.shared.icon(forFile: url.path))
            beginDraggingSession(with: [item], event: event, source: self)
        }

        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }
    }
}
