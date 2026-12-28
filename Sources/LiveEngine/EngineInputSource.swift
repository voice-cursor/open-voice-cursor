import Carbon
import Foundation

/// Text posted as key events passes through the user's input method. A Chinese or Japanese method
/// composes or drops Latin letters, so typing borrows the ASCII layout and gives the method back when
/// no more text has been typed for a moment.
@MainActor
internal enum EngineInputSource {
    private static var borrowed: TISInputSource?
    private static var generation = 0

    /// Call before posting text. Returns immediately when a plain keyboard layout is already selected.
    internal static func borrow() {
        generation += 1
        guard borrowed == nil, let current = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              !isLayout(current),
              let ascii = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              TISSelectInputSource(ascii) == noErr else { return }
        borrowed = current
    }

    /// Call after posting text. The method returns once typing has been idle for 600 ms.
    internal static func release() {
        guard borrowed != nil else { return }
        let ticket = generation
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(600))
            guard ticket == generation, let previous = borrowed else { return }
            borrowed = nil
            TISSelectInputSource(previous)
        }
    }

    private static func isLayout(_ source: TISInputSource) -> Bool {
        guard let raw = TISGetInputSourceProperty(source, kTISPropertyInputSourceType) else { return false }
        let kind = Unmanaged<CFString>.fromOpaque(raw).takeUnretainedValue()
        return CFEqual(kind, kTISTypeKeyboardLayout)
    }
}
