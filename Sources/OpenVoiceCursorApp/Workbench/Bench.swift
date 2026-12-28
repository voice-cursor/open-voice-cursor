import AppKit
import SwiftUI

/// Quiet grays; color stands only for a state.
enum Bench {
    static let side = color(0xF5F5F5, 0x2A2A2A)
    static let background = color(0xFFFFFF, 0x0F0F0F)
    static let card = color(0xFAFAFA, 0x171717)
    static let field = color(0xFFFFFF, 0x1E1E1E)
    static let text = color(0x0A0A0A, 0xF0F0F0)
    static let muted = color(0x666666, 0xACACAC)
    static let line = color(0xE5E5E5, 0x262626)
    static let hover = color(0xE6E6E6, 0x383838)
    static let primary = color(0x171717, 0xE5E5E5)
    static let onPrimary = color(0xFAFAFA, 0x171717)
    static let good = color(0x147638, 0x86EFAC)
    static let attention = color(0x8A5D00, 0xEAB308)
    static let bad = color(0xC62A2F, 0xE5484D)

    static let small = Font.system(size: 12)
    static let body = Font.system(size: 13)
    static let strong = Font.system(size: 13, weight: .semibold)
    static let mono = Font.system(size: 12, design: .monospaced)

    static let repository = URL(string: "https://github.com/voice-cursor/open-voice-cursor")!

    private static func color(_ light: UInt32, _ dark: UInt32) -> Color {
        func solid(_ hex: UInt32) -> NSColor {
            NSColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        }
        let (light, dark) = (solid(light), solid(dark))
        return Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light })
    }
}
