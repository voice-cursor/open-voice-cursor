import Darwin
import Foundation

/// The monotonic clock the model reads times on and waits by: seconds of mach time, the clock the screen
/// pictures are stamped with.
nonisolated internal enum EngineClock {
    private static let timebase: mach_timebase_info_data_t = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return info
    }()

    /// Seconds for a mach time stamp.
    internal static func seconds(_ ticks: UInt64) -> Double {
        Double(ticks) * Double(timebase.numer) / Double(timebase.denom) / 1_000_000_000
    }

    /// Seconds now.
    internal static var now: Double { seconds(mach_absolute_time()) }

    /// A time as the model reads it, to the millisecond.
    internal static func text(_ seconds: Double) -> String { String(format: "%.3f", seconds) }
}
