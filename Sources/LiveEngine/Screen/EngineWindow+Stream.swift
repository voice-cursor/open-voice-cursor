import AppKit
import ScreenCaptureKit
import ApplicationServices

extension EngineWindow {
    /// The stream of the display the pointer is on, without the session's own windows.
    internal func buildStream(_ content: SCShareableContent) throws -> SCStream {
        let pointer = CGEvent(source: nil)?.location
        guard let display = content.displays.first(where: { display in pointer.map(display.frame.contains) ?? false })
                ?? content.displays.first,
              let own = content.applications.first(where: { $0.processID == getpid() }),
              display.frame == CGDisplayBounds(display.displayID) else {
            throw Failure(code: "screen_unavailable", message: "No matching display.")
        }
        bindDisplay(display)
        let filter = SCContentFilter(display: display, excludingApplications: [own], exceptingWindows: [])
        return try output.makeStream(filter: filter, bounds: bounds, maximum: 2560)
    }

    /// Seeing the screen and sending input need these two macOS permissions.
    internal static func permissions() throws {
        guard CGPreflightScreenCaptureAccess() else {
            throw Failure(code: "screen_recording_permission_required", message: "Enable Screen Recording.")
        }
        guard AXIsProcessTrusted() else {
            throw Failure(code: "accessibility_permission_required", message: "Enable Accessibility.")
        }
    }

    /// The application in front, which is where keys go.
    internal static var frontmost: pid_t? { NSWorkspace.shared.frontmostApplication?.processIdentifier }
}
