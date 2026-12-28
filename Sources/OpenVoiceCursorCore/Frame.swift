import CoreGraphics
import Foundation

public func labNow() -> TimeInterval { ProcessInfo.processInfo.systemUptime }

/// Packed BGRA pixels in row-major order, starting at the upper left.
public struct Frame: Sendable {
    public let id: Int
    public let width: Int
    public let height: Int
    public let pixels: [UInt8]
    public let capturedAt: TimeInterval

    public init(id: Int, width: Int, height: Int, pixels: [UInt8], capturedAt: TimeInterval) {
        self.id = id
        self.width = width
        self.height = height
        self.pixels = pixels
        self.capturedAt = capturedAt
    }

    public var isValid: Bool {
        width > 0 && height > 0 && width <= Int.max / 4 / height && pixels.count == width * height * 4
            && capturedAt.isFinite
    }

    public func cgImage() -> CGImage? {
        guard isValid, let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        let alpha = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue)
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: [.byteOrder32Little, alpha], provider: provider,
                       decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}
