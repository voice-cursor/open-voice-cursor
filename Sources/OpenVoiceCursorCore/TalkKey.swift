import Foundation

/// The key to hold for talking. Pressed twice it turns hands-free on or off. Only modifier keys: holding one types
/// nothing into the user's app. Left Command and Left Shift are left out, as every shortcut and capital letter would
/// open the microphone.
public enum TalkKey: String, CaseIterable, Sendable {
    case rightCommand, rightOption, rightControl, rightShift, leftOption, leftControl

    public static let standard = TalkKey.rightCommand

    /// As `kVK_RightCommand` and its siblings.
    public var keyCode: Int64 {
        switch self {
        case .rightCommand: return 54
        case .rightOption: return 61
        case .rightControl: return 62
        case .rightShift: return 60
        case .leftOption: return 58
        case .leftControl: return 59
        }
    }

    public var name: String {
        switch self {
        case .rightCommand: return "Right Command"
        case .rightOption: return "Right Option"
        case .rightControl: return "Right Control"
        case .rightShift: return "Right Shift"
        case .leftOption: return "Left Option"
        case .leftControl: return "Left Control"
        }
    }

    /// Let go sooner, it was a tap and nothing was said.
    public static let holdAfter: TimeInterval = 0.2
    /// The longest time from the end of one tap to the start of the next that makes them two taps in a row.
    public static let doubleWithin: TimeInterval = 0.3
}

/// The talk key as the user has set it. A running session reads it on the thread of its input monitor.
public final class TalkKeySetting: @unchecked Sendable {
    private let lock = NSLock()
    private var value: TalkKey

    public init(_ key: TalkKey = .standard) { value = key }

    public var key: TalkKey {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }
}
