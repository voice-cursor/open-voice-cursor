import CoreImage
import Foundation
import ImageIO
import LiveExecution
import Providers
import UniformTypeIdentifiers

/// Encode once on the capture queue. Keep the full-resolution image until a detail is requested.
nonisolated internal struct EngineScene: Sendable {
    internal let jpeg: Data
    internal let size: CGSize
    private let source: CGImage

    /// `grid` thousandths draws the screen into the top left of a square of 1000 pixels, where a thousandth is a pixel. So the
    /// model's own way to name a place is right for the picture it sees, and nothing has to be converted.
    internal init?(_ image: CIImage, context: CIContext, grid: PictureGrid = .pixels) {
        let ratio = min(1, (grid == .pixels ? 1280 : 1000) / max(image.extent.width, image.extent.height))
        let small = image.transformed(by: CGAffineTransform(scaleX: ratio, y: ratio))
        guard let original = context.createCGImage(image, from: image.extent, format: .RGBA8,
                                                   colorSpace: CGColorSpaceCreateDeviceRGB(), deferred: false),
              let view = context.createCGImage(small, from: small.extent.integral),
              let encoded = Self.encode(grid == .pixels ? view : Self.squared(view)) else { return nil }
        source = original
        size = CGSize(width: view.width, height: view.height)
        jpeg = encoded
    }

    internal func detail(_ point: DesktopStep.Point) -> Data? {
        guard CGFloat(point.pixelX) < size.width, CGFloat(point.pixelY) < size.height else { return nil }
        let centerX = CGFloat(point.pixelX) * CGFloat(source.width) / size.width
        let centerY = CGFloat(point.pixelY) * CGFloat(source.height) / size.height
        let region = CGRect(x: centerX - 320, y: centerY - 200, width: 640, height: 400).integral
        guard let crop = source.cropping(to: region) else { return nil }
        return Self.encode(crop)
    }

    private static func squared(_ view: CGImage) -> CGImage {
        let side = 1000
        guard let canvas = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                     space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return view }
        canvas.setFillColor(CGColor(gray: 0, alpha: 1))
        canvas.fill(CGRect(x: 0, y: 0, width: side, height: side))
        // The canvas counts from the bottom.
        canvas.draw(view, in: CGRect(x: 0, y: side - view.height, width: view.width, height: view.height))
        return canvas.makeImage() ?? view
    }

    private static func encode(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let encoder = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        let options = [kCGImageDestinationLossyCompressionQuality: 0.83] as CFDictionary
        CGImageDestinationAddImage(encoder, image, options)
        guard CGImageDestinationFinalize(encoder), data.length <= 2_097_152 else { return nil }
        return data as Data
    }
}
