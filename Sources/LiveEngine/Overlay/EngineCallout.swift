import AppKit
import LiveExecution
import SwiftUI

/// Words the model puts on the screen.
struct EngineCallout: View {
    static let maxWidth: CGFloat = 380
    let text: String

    var body: some View {
        Text(verbatim: text)
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(Color.black.opacity(0.85))
            .multilineTextAlignment(.leading)
            .lineLimit(8)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: Self.maxWidth - 28, alignment: .leading)
            .fixedSize(horizontal: text.count < 44, vertical: false)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.94)))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.black.opacity(0.08)))
            .environment(\.colorScheme, .light)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(text)
    }
}

extension EngineAnnotations {
    /// The model names the card's top-left corner on the picture it saw. The card is only kept whole on the display.
    static func place(_ size: CGSize, at point: DesktopStep.Point, display: CGRect, scale: CGFloat) -> CGPoint {
        let left = CGFloat(point.pixelX) / scale, top = CGFloat(point.pixelY) / scale
        let safe = CGRect(origin: .zero, size: display.size).insetBy(dx: 10, dy: 10)
        return CGPoint(x: max(safe.minX, min(left, safe.maxX - size.width)),
                       y: max(safe.minY, min(display.height - top - size.height, safe.maxY - size.height)))
    }
}
