import ApplicationServices
import OpenVoiceCursorCore

/// What the user does with the talk key, as the input monitor sees it.
public enum TalkGesture: Equatable, Sendable {
    case pressed
    /// Held long enough to have said something.
    case released
    /// Let go too soon for that. The second tap in a row is `doubleTapped` instead.
    case tapped, doubleTapped
    /// The key served as an ordinary modifier, or its release never came.
    case cancelled
}

/// Tells holding and tapping the talk key from using it in a shortcut. Runs on the thread of the event tap, which sees
/// events in order and at once, so no timer can get ahead of a release the way one on a busy main thread would.
struct TalkKeyDetector {
    private(set) var key = TalkKey.standard
    private var pressedAt: Double?, lastTap: Double?
    /// Looks in a row that found the key up without its release having come.
    private var misses = 0

    /// Follows the user's setting. A press of the old key is dropped, as its release would no longer count.
    mutating func use(_ next: TalkKey) -> TalkGesture? {
        guard next != key else { return nil }
        key = next
        return interrupt()
    }

    /// `now` is in seconds.
    mutating func take(_ type: CGEventType, _ event: CGEvent, now: Double) -> TalkGesture? {
        switch type {
        case .flagsChanged:
            if event.getIntegerValueField(.keyboardEventKeycode) == key.keyCode {
                return key.isDown(event.flags) ? press(event.flags, now) : release(now)
            }
            return key.hasOthers(event.flags) ? interrupt() : nil
        case .keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown: return interrupt()
        default: return nil
        }
    }

    /// A release can get lost, for example when the screen locks. The microphone must not stay open then. Looking twice
    /// leaves a release that is already on its way the time to arrive.
    mutating func check(isDown: () -> Bool) -> TalkGesture? {
        guard pressedAt != nil, !isDown() else {
            misses = 0
            return nil
        }
        misses += 1
        return misses > 1 ? interrupt() : nil
    }

    private mutating func press(_ flags: CGEventFlags, _ now: Double) -> TalkGesture? {
        guard pressedAt == nil else { return nil }
        // With another modifier already down this is the start of a shortcut.
        guard !key.hasOthers(flags) else { return interrupt() }
        (pressedAt, misses) = (now, 0)
        return .pressed
    }

    private mutating func release(_ now: Double) -> TalkGesture? {
        guard let start = pressedAt else { return nil }
        let previous = lastTap
        (pressedAt, lastTap) = (nil, nil)
        if now - start >= TalkKey.holdAfter { return .released }
        if let previous, start - previous <= TalkKey.doubleWithin { return .doubleTapped }
        lastTap = now
        return .tapped
    }

    private mutating func interrupt() -> TalkGesture? {
        lastTap = nil
        guard pressedAt != nil else { return nil }
        pressedAt = nil
        return .cancelled
    }
}

extension TalkKey {
    private var mask: CGEventFlags {
        switch self {
        case .rightCommand: return .maskCommand
        case .rightOption, .leftOption: return .maskAlternate
        case .rightControl, .leftControl: return .maskControl
        case .rightShift: return .maskShift
        }
    }

    /// The bits that tell this key from the same one on the other side, `NX_DEVICERCMDKEYMASK` and its siblings.
    private var device: (own: UInt64, twin: UInt64) {
        switch self {
        case .rightCommand: return (0x10, 0x8)
        case .rightOption: return (0x40, 0x20)
        case .leftOption: return (0x20, 0x40)
        case .rightControl: return (0x2000, 0x1)
        case .leftControl: return (0x1, 0x2000)
        case .rightShift: return (0x4, 0x2)
        }
    }

    /// Some keyboards and remappers leave those bits out, then the key on either side counts.
    public func isDown(_ flags: CGEventFlags) -> Bool {
        flags.contains(mask) && (flags.rawValue & device.own != 0 || flags.rawValue & device.twin == 0)
    }

    func hasOthers(_ flags: CGEventFlags) -> Bool {
        let all: CGEventFlags = [.maskCommand, .maskShift, .maskControl, .maskAlternate, .maskSecondaryFn]
        return !flags.isDisjoint(with: all.subtracting(mask)) || flags.rawValue & device.twin != 0
    }

    /// Both must say so: a wrong "up" would cut the user off in the middle of a sentence.
    func isPhysicallyDown() -> Bool {
        CGEventSource.keyState(.combinedSessionState, key: CGKeyCode(keyCode))
            || CGEventSource.flagsState(.combinedSessionState).contains(mask)
    }
}
