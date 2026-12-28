import ApplicationServices
import Foundation

/// Notices when macOS stops letting this app see the user's input, which is how the user takes over with Esc. A session must
/// not work on without it.
///
/// It reads nothing from the events and passes every one on unchanged.
public final class InputMonitor: @unchecked Sendable {
    /// The monitor could not start, or macOS has turned it off.
    public struct Failure: LocalizedError {
        public var errorDescription: String? {
            "Open Voice Cursor has not seen your mouse or keyboard. Move the mouse or press a key, then send the task again. "
                + "If that fails, end the session and start again."
        }
    }

    private let lock = NSLock()
    private var listener: Listener?

    public init() {}

    /// `onLost` is called once, on a thread of the monitor, and not after `stop`.
    public func start(onLost: @escaping @Sendable () -> Void) throws {
        try lock.withLock {
            guard listener == nil, Listener.isAllowed else { throw Failure() }
            let next = Listener(onLost: onLost)
            try next.start()
            listener = next
        }
    }

    public func stop() {
        let old = lock.withLock {
            defer { listener = nil }
            return listener
        }
        old?.close(isLost: false)
    }

    deinit { stop() }

    /// A listener is never reused.
    private final class Listener: @unchecked Sendable {
        static var isAllowed: Bool { AXIsProcessTrusted() && CGPreflightPostEventAccess() }

        private let onLost: @Sendable () -> Void
        private let lock = NSLock()
        private var isClosed = false
        private var port: CFMachPort?

        init(onLost: @escaping @Sendable () -> Void) { self.onLost = onLost }

        func start() throws {
            let types: [CGEventType] = [.keyDown, .flagsChanged, .mouseMoved, .leftMouseDown, .rightMouseDown, .otherMouseDown,
                                        .leftMouseDragged, .rightMouseDragged, .otherMouseDragged, .scrollWheel]
            let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
            // An active tap needs Accessibility, where a listen-only tap would need Input Monitoring. It sits in the input
            // path, so the callback must never wait.
            let callback: CGEventTapCallBack = { _, type, event, context in
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput, let context {
                    Unmanaged<Listener>.fromOpaque(context).takeUnretainedValue().close(isLost: true)
                }
                return Unmanaged.passUnretained(event)
            }
            guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                              eventsOfInterest: mask, callback: callback,
                                              userInfo: Unmanaged.passUnretained(self).toOpaque()),
                  let source = CFMachPortCreateRunLoopSource(nil, tap, 0) else { throw Failure() }
            port = tap
            CGEvent.tapEnable(tap: tap, enable: true)
            guard CGEvent.tapIsEnabled(tap: tap) else {
                close(isLost: false)
                throw Failure()
            }
            Thread.detachNewThread { [self] in watch(tap, source) }
        }

        private func watch(_ tap: CFMachPort, _ source: CFRunLoopSource) {
            Thread.current.name = "Open Voice Cursor input monitor"
            let loop = CFRunLoopGetCurrent()
            CFRunLoopAddSource(loop, source, .defaultMode)
            while CFMachPortIsValid(tap) {
                CFRunLoopRunInMode(.defaultMode, 0.25, false)
                // A permission taken away ends this monitor for good: giving it back must not bring the session back.
                if CFMachPortIsValid(tap), !CGEvent.tapIsEnabled(tap: tap) || !Self.isAllowed { close(isLost: true) }
            }
            CFRunLoopRemoveSource(loop, source, .defaultMode)
            close(isLost: true)
        }

        func close(isLost: Bool) {
            guard let port, lock.withLock({
                defer { isClosed = true }
                return !isClosed
            }) else { return }
            CFMachPortInvalidate(port)
            if isLost { onLost() }
        }
    }
}
