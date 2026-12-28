import ApplicationServices
import AVFoundation
import Foundation

public enum Access: String, CaseIterable, Sendable {
    case screen, accessibility, microphone
}

@MainActor public enum Permissions {
    public static func check(_ kind: Access, request: Bool) async -> Bool {
        switch kind {
        case .screen:
            if request && !CGPreflightScreenCaptureAccess() { _ = CGRequestScreenCaptureAccess() }
            return CGPreflightScreenCaptureAccess()
        case .accessibility:
            if request && !AXIsProcessTrusted() {
                let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
                _ = AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
            }
            return AXIsProcessTrusted() && CGPreflightPostEventAccess()
        case .microphone:
            if request && AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
                _ = await AVCaptureDevice.requestAccess(for: .audio)
            }
            return AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        }
    }

    /// Looks without asking.
    public static func isGranted(_ kind: Access) -> Bool {
        switch kind {
        case .screen: return CGPreflightScreenCaptureAccess()
        case .accessibility: return AXIsProcessTrusted() && CGPreflightPostEventAccess()
        case .microphone: return mayUseMicrophone
        }
    }

    /// Makes macOS drop its answer about this app, and no other, for one permission.
    public nonisolated static func forget(_ kind: Access) async {
        guard let id = Bundle.main.bundleIdentifier else { return }
        let service: String
        switch kind {
        case .screen: service = "ScreenCapture"
        case .accessibility: service = "Accessibility"
        case .microphone: service = "Microphone"
        }
        let tool = Process()
        tool.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        tool.arguments = ["reset", service, id]
        (tool.standardOutput, tool.standardError) = (FileHandle.nullDevice, FileHandle.nullDevice)
        await withCheckedContinuation { done in
            tool.terminationHandler = { _ in done.resume() }
            do { try tool.run() } catch {
                tool.terminationHandler = nil
                done.resume()
            }
        }
    }

    /// Looks without asking, from any thread.
    public nonisolated static var mayUseMicrophone: Bool { AVCaptureDevice.authorizationStatus(for: .audio) == .authorized }

    /// macOS tells a microphone that was refused from one never asked for, without asking.
    public nonisolated static var isMicrophoneRefused: Bool {
        [.denied, .restricted].contains(AVCaptureDevice.authorizationStatus(for: .audio))
    }

    public static func settingsURL(for kind: Access) -> URL {
        let pane: String
        switch kind {
        case .screen: pane = "ScreenCapture"
        case .accessibility: pane = "Accessibility"
        case .microphone: pane = "Microphone"
        }
        return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_" + pane)!
    }
}
