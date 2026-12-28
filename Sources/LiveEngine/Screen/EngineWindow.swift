import Providers
import LiveExecution
import os
import AppKit
import ApplicationServices
import Darwin
import CoreMedia
import ScreenCaptureKit

/// The picture of the display the pointer is on, and the hands that act on it. Nothing here keeps track of
/// an application or a window: what is on the screen is what the model sees, a click goes to the pixel it
/// chose and keys go where the keyboard is.
@MainActor
internal final class EngineWindow {
    internal typealias Failure = DisplayComputer.Failure
    internal typealias Picture = EngineStream.Picture

    internal private(set) var screenID: CGDirectDisplayID?
    internal private(set) var bounds: CGRect = .zero
    private var directory: Task<EngineApplications, Error>?
    internal var applications: EngineApplications? { get async { try? await directory?.value } }
    /// After the picture moves to another display, no picture of the old one is used again.
    private var minimumFrameTime: UInt64?
    internal var latest: Picture? {
        guard let frame = output.snapshot.latest else { return nil }
        if let minimumFrameTime, frame.displayTime < minimumFrameTime { return nil }
        return frame
    }
    internal let output: EngineStream
    internal let pointer = EngineActionPointer()
    internal let computer = DisplayComputer()
    private var stream: SCStream?
    private var stopped = false
    /// Small pictures of every display, a few seconds old at most.
    private var thumbnails: [CGDirectDisplayID: Data] = [:]
    private var thumbnailsAt: ContinuousClock.Instant?
    private var thumbnailing = false
    private var pointerDisplay: CGDirectDisplayID?
    /// Whether the application of the last open came to the front.
    internal var openedInFront = true

    internal init(grid: PictureGrid = .pixels) {
        output = EngineStream(grid: grid)
        directory = Task { try await EngineApplications.discover() }
        showPostedInput()
    }

    nonisolated deinit {}

    internal func stop() {
        pointer.clear()
        stopped = true
        directory?.cancel()
        directory = nil
        output.stop()
        stream?.stopCapture { _ in }
        stream = nil
    }

    /// Whether the session can still see and act: not stopped, the stream running, the display there and
    /// the permissions granted.
    internal func check() throws {
        try Task.checkCancellation()
        guard !stopped else { throw Failure(code: "interrupted", message: "Interrupted") }
        guard !output.snapshot.stopped else { throw Failure(code: "stream_stopped", message: "Stream stopped") }
        if let screenID {
            guard CGDisplayIsActive(screenID) != 0, CGDisplayBounds(screenID) == bounds else {
                throw Failure(code: "screen_changed", message: "Screen changed.")
            }
        }
        guard AXIsProcessTrusted(), CGPreflightScreenCaptureAccess() else {
            throw Failure(code: "permission_lost", message: "Permission lost.")
        }
    }

    internal func start() async throws {
        try Self.permissions()
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        try check()
        let stream = try buildStream(content)
        self.stream = stream
        try await stream.startCapture()
        guard !stopped else {
            try? await stream.stopCapture()
            throw CancellationError()
        }
        let deadline = ContinuousClock.now + .seconds(2)
        while ContinuousClock.now < deadline {
            try Task.checkCancellation()
            if output.snapshot.latest != nil { return }
            if output.snapshot.stopped { break }
            try await Task.sleep(for: .milliseconds(16))
        }
        throw Failure(code: "screen_unavailable", message: "No picture of the screen arrived.")
    }

    internal func bindDisplay(_ display: SCDisplay) {
        screenID = display.displayID
        bounds = display.frame
    }

    /// Bring an application to the front, launching it if needed, and wait until it is in front: keys
    /// that follow in the same reply go to the application in front. False when it did not get there in
    /// ten seconds; what then appears is in the next picture.
    internal func launch(_ application: URL) async throws -> Bool {
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        config.createsNewApplicationInstance = false
        // The same application can run from another copy of the bundle: compare identifiers, not paths.
        let identifier = Bundle(url: application)?.bundleIdentifier
        let failed = LaunchFailure()
        NSWorkspace.shared.openApplication(at: application, configuration: config) { _, error in
            guard let error else { return }
            failed.set()
            EngineLog.log.notice("Desktop open failed \(error.localizedDescription, privacy: .public)")
        }
        let deadline = ContinuousClock.now + .seconds(10)
        while ContinuousClock.now < deadline, !failed.value {
            let front = NSWorkspace.shared.frontmostApplication
            if let identifier, front?.bundleIdentifier == identifier { return true }
            if identifier == nil, front?.bundleURL?.standardizedFileURL == application.standardizedFileURL {
                return true
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        return false
    }
}

extension EngineWindow {
    internal struct Display: Sendable {
        internal let number: Int
        internal let id: CGDirectDisplayID
        internal let frame: CGRect
    }

    /// The active displays from left to right, numbered from 1.
    internal static func displays() -> [Display] {
        var count: UInt32 = 0
        CGGetActiveDisplayList(0, nil, &count)
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        CGGetActiveDisplayList(count, &ids, &count)
        let frames = ids.prefix(Int(count)).map { (id: $0, frame: CGDisplayBounds($0)) }
            .sorted { ($0.frame.minX, $0.frame.minY) < ($1.frame.minX, $1.frame.minY) }
        return frames.enumerated().map { Display(number: $0.offset + 1, id: $0.element.id, frame: $0.element.frame) }
    }

    /// Make the picture show this display: the same stream, and no picture of the old one is used again.
    @discardableResult
    internal func show(display id: CGDirectDisplayID) async throws -> Bool {
        guard let stream, id != screenID else { return false }
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        guard !stopped, let display = content.displays.first(where: { $0.displayID == id }),
              display.frame == CGDisplayBounds(display.displayID),
              let own = content.applications.first(where: { $0.processID == getpid() }) else { return false }
        let filter = SCContentFilter(display: display, excludingApplications: [own], exceptingWindows: [])
        try await stream.updateConfiguration(EngineStream.configuration(bounds: display.frame, maximum: 2560))
        try await stream.updateContentFilter(filter)
        guard !stopped else { return false }
        bindDisplay(display)
        minimumFrameTime = mach_absolute_time()
        EngineTrace.record("display", ["id": "\(display.displayID)"])
        return true
    }

    /// The picture goes to the display the pointer moves to, whoever moved it.
    internal func followPointer() async {
        guard let point = CGEvent(source: nil)?.location,
              let display = Self.displays().first(where: { $0.frame.contains(point) }) else { return }
        let previous = pointerDisplay
        pointerDisplay = display.id
        guard let previous, previous != display.id else { return }
        _ = try? await show(display: display.id)
    }

    /// What the model is told about the displays. Nothing when there is only one.
    internal func displayList() -> [EngineDesktopRequest.Screen]? {
        let all = Self.displays()
        guard all.count > 1 else { return nil }
        refreshThumbnails()
        let point = CGEvent(source: nil)?.location
        return all.map {
            .init(id: $0.number,
                  bounds: [Int($0.frame.minX), Int($0.frame.minY), Int($0.frame.maxX), Int($0.frame.maxY)],
                  shown: $0.id == screenID, pointer: point.map($0.frame.contains) ?? false)
        }
    }

    /// The small pictures of the displays the large picture does not show.
    internal func otherThumbnails() -> [EngineDesktopRequest.Thumbnail] {
        Self.displays().compactMap { display in
            guard display.id != screenID, let jpeg = thumbnails[display.id] else { return nil }
            return .init(number: display.number, jpeg: jpeg)
        }
    }

    internal func refreshThumbnails() {
        if let thumbnailsAt, thumbnailsAt.duration(to: .now) < .seconds(2) { return }
        guard !thumbnailing, !stopped else { return }
        thumbnailing = true
        Task { @MainActor [weak self] in
            defer { self?.thumbnailing = false }
            guard let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true),
                  let own = content.applications.first(where: { $0.processID == getpid() }) else { return }
            var next = [CGDirectDisplayID: Data]()
            for display in content.displays {
                let filter = SCContentFilter(display: display, excludingApplications: [own], exceptingWindows: [])
                let configuration = SCStreamConfiguration()
                configuration.width = 480
                configuration.height = max(1, Int(480 * display.frame.height / max(display.frame.width, 1)))
                configuration.showsCursor = false
                guard let image = try? await SCScreenshotManager.captureImage(contentFilter: filter,
                                                                              configuration: configuration),
                      let jpeg = NSBitmapImageRep(cgImage: image)
                        .representation(using: .jpeg, properties: [.compressionFactor: 0.6]) else { continue }
                next[display.displayID] = jpeg
            }
            guard let self else { return }
            self.thumbnails = next
            self.thumbnailsAt = .now
        }
    }
}

/// Set from the completion of an open request, read by the wait for the application.
private final class LaunchFailure: @unchecked Sendable {
    private let lock = NSLock()
    private var failed = false
    func set() { lock.withLock { failed = true } }
    var value: Bool { lock.withLock { failed } }
}
