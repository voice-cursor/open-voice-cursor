import AppKit
import CoreImage
import CoreMedia
import Darwin
import os
import Providers
import ScreenCaptureKit

/// ScreenCaptureKit delivers complete frames only when the window changes. Keep one encoded
/// image, without retaining its IOSurface, recording audio or forwarding idle frames to the model.
nonisolated internal final class EngineStream: NSObject, SCStreamOutput, SCStreamDelegate, Sendable {
    internal struct Picture: Sendable {
        internal let pixels: CGSize
        internal let displayTime: UInt64
        internal var scene: EngineScene?
    }

    internal struct Buffer: Sendable {
        internal private(set) var latest: Picture?
        internal private(set) var stopped = false
        internal private(set) var lastIdle: UInt64?

        internal mutating func idle() {
            guard !stopped else { return }
            lastIdle = mach_absolute_time()
        }

        internal mutating func accept(_ picture: Picture) {
            guard !stopped, picture.displayTime > (latest?.displayTime ?? 0) else { return }
            latest = picture
        }

        internal mutating func stop() {
            stopped = true
            latest = nil
        }
    }

    // Slow observers see the newest timestamp, never a queue of images or retained IOSurfaces.
    internal let frames = AsyncStream<UInt64>.makeStream(bufferingPolicy: .bufferingNewest(1))
    private let buffer = OSAllocatedUnfairLock(initialState: Buffer())
    private let queue = DispatchQueue(label: "io.github.withalignai.openvoicecursor.frames", qos: .userInitiated)
    private let context = CIContext(options: [.cacheIntermediates: false])
    private let grid: PictureGrid
    internal var snapshot: Buffer { buffer.withLock { $0 } }

    internal init(grid: PictureGrid = .pixels) { self.grid = grid }

    @MainActor
    internal func makeStream(filter: SCContentFilter, bounds: CGRect, maximum: CGFloat) throws -> SCStream {
        let stream = SCStream(filter: filter, configuration: Self.configuration(bounds: bounds, maximum: maximum),
                              delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        return stream
    }

    @MainActor
    internal static func configuration(bounds: CGRect, maximum: CGFloat) -> SCStreamConfiguration {
        let scale = min(1, maximum / max(bounds.width, bounds.height))
        let configuration = SCStreamConfiguration()
        configuration.width = max(1, Int((bounds.width * scale).rounded()))
        configuration.height = max(1, Int((bounds.height * scale).rounded()))
        configuration.ignoreShadowsSingleWindow = true
        configuration.showsCursor = false
        configuration.capturesAudio = false
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: 30)
        configuration.queueDepth = 3
        configuration.pixelFormat = kCVPixelFormatType_32BGRA
        return configuration
    }

    internal func stop() {
        buffer.withLock { $0.stop() }
        frames.continuation.finish()
    }

    internal func stream(_ stream: SCStream, didStopWithError error: Error) {
        stop()
    }

    internal func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
                         of type: SCStreamOutputType) {
        guard type == .screen, !snapshot.stopped, sampleBuffer.isValid,
              let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false)
                  as? [[SCStreamFrameInfo: Any]], let fields = attachments.first,
              let raw = fields[.status] as? Int, let status = SCFrameStatus(rawValue: raw) else { return }
        if status == .idle {
            buffer.withLock { $0.idle() }
            return
        }
        if status == .started, sampleBuffer.imageBuffer == nil { return }
        guard status == .complete || status == .started, let time = fields[.displayTime] as? UInt64,
              let pixels = sampleBuffer.imageBuffer else { stop(); return }
        accept(pixels, displayTime: time)
    }

    internal func accept(_ pixels: CVPixelBuffer, displayTime: UInt64) {
        let source = CIImage(cvPixelBuffer: pixels)
        let interior = source.extent.insetBy(dx: 1, dy: 1)
        guard !interior.isEmpty else { stop(); return }
        // The compositor dithers the last row even on a static window. Keep the pixel grid
        // unchanged and make this one-pixel rim both invisible and ineligible for input.
        let border = CIImage(color: .black).cropped(to: source.extent)
        let image = source.cropped(to: interior).composited(over: border)
        guard let scene = EngineScene(image, context: context, grid: grid) else { stop(); return }
        let frame = Picture(pixels: scene.size, displayTime: displayTime, scene: scene)
        buffer.withLock { $0.accept(frame) }
        frames.continuation.yield(displayTime)
    }
}
