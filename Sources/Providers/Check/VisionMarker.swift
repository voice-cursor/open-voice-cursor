import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The synthetic picture of the model check: white background, one red square with a black border.
struct VisionMarker: Sendable, Equatable {
    static let task = "Click the center of the red square."

    let width: Int
    let height: Int
    let center: CGPoint
    let side: Int

    init(width: Int = 640, height: Int = 400, center: CGPoint, side: Int = 36) {
        self.width = width
        self.height = height
        self.center = center
        self.side = side
    }

    static func random(width: Int = 640, height: Int = 400, side: Int = 36) -> VisionMarker {
        let margin = side
        let x = Int.random(in: margin...(width - margin))
        let y = Int.random(in: margin...(height - margin))
        return VisionMarker(width: width, height: height, center: CGPoint(x: x, y: y), side: side)
    }

    /// Clicks within the square plus a small margin pass.
    func accepts(_ point: CGPoint) -> Bool {
        let reach = CGFloat(side) / 2 + 8
        return abs(point.x - center.x) <= reach && abs(point.y - center.y) <= reach
    }

    /// Packed BGRA in row-major order, starting at the upper left.
    func pixels() -> [UInt8] {
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        let half = side / 2
        let x0 = Int(center.x) - half, y0 = Int(center.y) - half
        for y in max(0, y0)..<min(height, y0 + side) {
            for x in max(0, x0)..<min(width, x0 + side) {
                let border = x - x0 < 3 || y - y0 < 3 || x0 + side - 1 - x < 3 || y0 + side - 1 - y < 3
                let i = (y * width + x) * 4
                pixels[i] = 0
                pixels[i + 1] = 0
                pixels[i + 2] = border ? 0 : 230
                pixels[i + 3] = 255
            }
        }
        return pixels
    }

    func jpeg(quality: Double = 0.7) throws -> Data {
        let alpha = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue)
        let data = NSMutableData()
        guard let provider = CGDataProvider(data: Data(pixels()) as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: [.byteOrder32Little, alpha], provider: provider,
                                  decode: nil, shouldInterpolate: false, intent: .defaultIntent),
              let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw ProviderError.imageEncoding
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw ProviderError.imageEncoding }
        return data as Data
    }
}
