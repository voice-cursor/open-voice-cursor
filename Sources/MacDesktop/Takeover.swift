import ApplicationServices
import Foundation
import OpenVoiceCursorCore

enum TakeoverDetector {
    /// How the user took over, or nil when this event leaves the task running. Only Esc pauses: typing, clicking,
    /// dragging and scrolling elsewhere while the agent works are the user's own business.
    /// The answer names only the kind of input: no position, no key.
    static func reason(type: CGEventType, event: CGEvent, marker: Int64) -> Rejection? {
        guard event.getIntegerValueField(.eventSourceUserData) != marker else { return nil }
        switch type {
        case .keyDown:
            guard event.getIntegerValueField(.keyboardEventAutorepeat) == 0 else { return nil }
            return event.getIntegerValueField(.keyboardEventKeycode) == 53 ? .takeoverEscape : nil
        default: return nil
        }
    }
}

/// What the takeover monitor watches over. It calls `stop` with a `Rejection` raw value when the user takes over
/// or monitoring is lost.
public protocol TakeoverTarget: AnyObject, Sendable {
    func stop(_ reason: String)
    /// The talk key alone never takes over. Called on the thread of the monitor, so it must not wait for anything.
    func talk(_ gesture: TalkGesture)
}

public final class Takeover: @unchecked Sendable {
    private let lock = NSLock()
    private var listener: Listener?

    public init() {}

    /// Without `talkKey` no key is one, and `talk` only hears that monitoring ended.
    /// Real input from `sink` is allowed only while this monitor is listening and has seen the user.
    public func start(target: any TakeoverTarget, sink: EventSink, talkKey: TalkKeySetting? = nil) throws {
        guard AXIsProcessTrusted(), CGPreflightPostEventAccess() else { throw Rejection.listeningLost }
        try lock.withLock {
            guard listener == nil else { throw Rejection.unavailable }
            let next = Listener(session: target, sink: sink, setting: talkKey)
            try next.start()
            listener = next
        }
    }

    public func stop() {
        let old = lock.withLock {
            defer { listener = nil }
            return listener
        }
        old?.invalidate()
    }

    deinit { stop() }

    /// A listener is never reused.
    private final class Listener: @unchecked Sendable {
        private let session: any TakeoverTarget
        private let sink: EventSink
        private let setting: TalkKeySetting?
        /// On the tap thread only.
        private var talkKey = TalkKeyDetector()
        private let lifecycle = NSLock()
        private var closed = false
        private var port: CFMachPort?
        private var inputSource: CFRunLoopSource?

        init(session: any TakeoverTarget, sink: EventSink, setting: TalkKeySetting?) {
            (self.session, self.sink, self.setting) = (session, sink, setting)
        }

        func start() throws {
            let types: [CGEventType] = [.keyDown, .flagsChanged, .mouseMoved, .leftMouseDown, .rightMouseDown, .otherMouseDown,
                                        .leftMouseDragged, .rightMouseDragged, .otherMouseDragged, .scrollWheel]
            let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
            // An active tap needs Accessibility, where a listen-only tap would need Input Monitoring. It sits in the input
            // path, so the callback must never wait, and it hands every event on unchanged.
            let callback: CGEventTapCallBack = { _, type, event, context in
                if let context {
                    Unmanaged<Listener>.fromOpaque(context).takeUnretainedValue().receive(type, event)
                }
                return Unmanaged.passUnretained(event)
            }
            guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                              options: .defaultTap, eventsOfInterest: mask, callback: callback,
                                              userInfo: Unmanaged.passUnretained(self).toOpaque()),
                  let source = CFMachPortCreateRunLoopSource(nil, tap, 0) else {
                throw Rejection.listeningLost
            }
            port = tap
            inputSource = source
            do { try sink.attach(tap) }
            catch {
                CFMachPortInvalidate(tap)
                throw error
            }
            CGEvent.tapEnable(tap: tap, enable: true)
            guard CGEvent.tapIsEnabled(tap: tap) else {
                invalidate()
                throw Rejection.listeningLost
            }
            Thread.detachNewThread { [self] in
                guard let tap = port, let source = inputSource else { return }
                Thread.current.name = "Open Voice Cursor input monitor"
                let loop = CFRunLoopGetCurrent()
                CFRunLoopAddSource(loop, source, .defaultMode)
                defer {
                    CFRunLoopRemoveSource(loop, source, .defaultMode)
                    invalidate()
                }
                while CFMachPortIsValid(tap) {
                    CFRunLoopRunInMode(.defaultMode, 0.25, false)
                    if let setting, let gesture = talkKey.use(setting.key) ?? talkKey.check(isDown: talkKey.key.isPhysicallyDown) { session.talk(gesture) }
                    // A permission taken away ends this monitor for good: giving it back must not bring Execute back.
                    if CFMachPortIsValid(tap) && (!CGEvent.tapIsEnabled(tap: tap) || !AXIsProcessTrusted()
                                                  || !CGPreflightPostEventAccess()) {
                        invalidate()
                    }
                }
            }
        }

        func invalidate() {
            guard let port, lifecycle.withLock({
                guard !closed else { return false }
                closed = true
                return true
            }) else { return }
            sink.detach(port)
            CFMachPortInvalidate(port)
            session.stop(Rejection.listeningLost.rawValue)
            // Its release would never be seen.
            session.talk(.cancelled)
        }

        private func receive(_ type: CGEventType, _ event: CGEvent) {
            guard let port, CFMachPortIsValid(port) else { return }
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                invalidate()
                return
            }
            guard event.getIntegerValueField(.eventSourceUserData) != sink.marker else { return }
            sink.observedInput(port)
            if let reason = TakeoverDetector.reason(type: type, event: event, marker: sink.marker) { session.stop(reason.rawValue) }
            // After a takeover, so that dropping what was being said cannot let the task go on first.
            guard let setting else { return }
            if let gesture = talkKey.use(setting.key) { session.talk(gesture) }
            if let gesture = talkKey.take(type, event, now: ProcessInfo.processInfo.systemUptime) { session.talk(gesture) }
        }
    }
}
