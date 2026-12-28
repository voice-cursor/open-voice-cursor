import CoreGraphics

/// Places the panel under the menu bar, at the side the user dragged it to, and never off screen.
enum HUDLayout {
    enum Side: Equatable {
        case left, center, right

        /// The third of the screen a point is in.
        static func at(_ x: CGFloat, in frame: CGRect) -> Side {
            let part = (x - frame.minX) / max(frame.width, 1)
            return part < 0.33 ? .left : part > 0.67 ? .right : .center
        }
    }

    /// Between the panel and the edges of the visible screen.
    static let margin = CGSize(width: 12, height: 8)
    /// Transparent room around what is drawn, so no shadow is cut off.
    static let shadow: CGFloat = 16
    static let cardWidth: CGFloat = 300

    /// `content` has the room for the shadow on every side.
    static func frame(for content: CGSize, in visible: CGRect, side: Side) -> CGRect {
        let area = visible.insetBy(dx: margin.width - shadow, dy: margin.height - shadow)
        let width = max(1, content.width.isFinite ? content.width : 0), height = max(1, content.height.isFinite ? content.height : 0)
        let x: CGFloat
        switch side {
        case .left: x = area.minX
        case .center: x = area.midX - width / 2
        case .right: x = area.maxX - width
        }
        return CGRect(x: max(x, area.minX).rounded(), y: max(area.minY, area.maxY - height).rounded(), width: width, height: height)
    }
}
