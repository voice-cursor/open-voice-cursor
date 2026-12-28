import AppKit
import LiveExecution
import SwiftUI

/// What the model draws and writes on the screen. Each display keeps its own drawings until the model clears
/// them or the user removes one; the host never clears them on its own while the session lasts. They stay
/// outside the captured picture and never take a click.
@MainActor
internal final class EngineAnnotations {
    /// The drawings of one display.
    private final class Board {
        let panel: NSPanel
        let bounds: CGRect
        var canvases: [Int: CALayer] = [:]
        var selected = 0
        var cards: [NSView] = []

        init(_ bounds: CGRect) {
            self.bounds = bounds
            panel = EngineDrawingPanel.surface(bounds)
        }

        nonisolated deinit {}

        var isEmpty: Bool { cards.isEmpty && canvases.values.allSatisfy { ($0.sublayers ?? []).isEmpty } }
    }

    private var boards: [CGDirectDisplayID: Board] = [:]
    internal var showsCard: Bool { boards.values.contains { !$0.cards.isEmpty } }
    private var closePanel: NSPanel?
    private weak var hovered: AnyObject?
    /// The user removed a drawing since the model last heard of it.
    internal var onDismissed: @MainActor () -> Void = {}

    nonisolated deinit {}

    private func board(for window: EngineWindow) -> Board {
        let id = window.screenID ?? 0
        if let existing = boards[id], existing.bounds == window.bounds { return existing }
        boards[id]?.panel.orderOut(nil)
        let fresh = Board(window.bounds)
        boards[id] = fresh
        return fresh
    }

    internal func show(_ step: DesktopStep, view: EngineDesktopInput, window: EngineWindow) throws -> String? {
        guard view.isCurrent(on: window), let size = view.picture?.scene?.size else {
            throw EngineInputFailure.staleScene
        }
        let origin = window.bounds
        let frame = DisplayComputer.Frame(display: origin, pixels: size)
        let scale = size.width / max(1, origin.width)
        func convert(_ value: DesktopStep.Point) throws -> CGPoint {
            guard let point = frame.point(x: Double(value.pixelX), y: Double(value.pixelY)) else {
                throw EngineInputFailure.outsideFrame
            }
            return CGPoint(x: point.x - origin.minX, y: origin.maxY - point.y)
        }
        let board = board(for: window)
        let shape: String
        let points: [CGPoint]
        var pen = DesktopStep.Pen()
        switch step {
        case .mark(let kind, let start, let end, let style):
            shape = kind
            points = try [convert(start), convert(end)]
            pen = style
        case .drawing(let operation):
            if operation.points.isEmpty { return try manage(operation, on: board) }
            shape = operation.kind.rawValue
            points = try operation.points.map(convert)
            if let caption = operation.caption, let corner = operation.points.first {
                write(caption, at: corner, on: board, scale: scale)
                return nil
            }
        default: throw DesktopReply.Failure.invalid
        }
        let canvas = surface(board.selected, on: board)
        canvas.addSublayer(try Self.render(shape, points: points, pen: pen, scale: scale))
        board.panel.orderFrontRegardless()
        return nil
    }

    private func write(_ caption: String, at point: DesktopStep.Point, on board: Board, scale: CGFloat) {
        let card = NSHostingView(rootView: EngineCallout(text: caption))
        let size = card.fittingSize
        let corner = Self.place(size, at: point, display: board.bounds, scale: scale)
        card.frame = CGRect(origin: corner, size: size)
        board.panel.contentView?.addSubview(card)
        board.cards.append(card)
        board.panel.orderFrontRegardless()
    }

    private func manage(_ operation: DesktopStep.Drawing, on board: Board) throws -> String? {
        if operation.kind == .canvasList {
            return "Canvases: " + board.canvases.keys.sorted().map(String.init).joined(separator: ",")
                + ". Selected: " + String(board.selected)
        }
        guard let number = operation.number else { throw DesktopReply.Failure.invalid }
        switch operation.kind {
        case .angle: break
        case .dismiss:
            guard let canvas = board.canvases.removeValue(forKey: number) else { throw DesktopReply.Failure.invalid }
            hideClose()
            canvas.removeFromSuperlayer()
            if board.selected == number { board.selected = 0 }
            if board.isEmpty { board.panel.orderOut(nil) }
        case .activate, .canvas:
            if operation.kind == .activate, board.canvases[number] == nil { throw DesktopReply.Failure.invalid }
            let layer = surface(number, on: board)
            layer.removeFromSuperlayer()
            board.panel.contentView?.layer?.addSublayer(layer)
            board.selected = number
        default: throw DesktopReply.Failure.invalid
        }
        return nil
    }

    private func surface(_ id: Int, on board: Board) -> CALayer {
        if let existing = board.canvases[id] { return existing }
        let layer = CALayer()
        layer.frame = CGRect(origin: .zero, size: board.bounds.size)
        layer.masksToBounds = true
        board.panel.contentView?.layer?.addSublayer(layer)
        board.canvases[id] = layer
        return layer
    }

    internal static func render(_ shape: String, points: [CGPoint], pen: DesktopStep.Pen = .init(),
                                scale: CGFloat = 1) throws -> CALayer {
        let layer = stroke(shape, path: try outline(shape, points: points))
        if let color = pen.color.flatMap(Self.color) { layer.strokeColor = color.cgColor }
        if let fill = pen.fill.flatMap(Self.color) { layer.fillColor = fill.cgColor }
        if let width = pen.width { layer.lineWidth = CGFloat(width) / max(scale, 0.01) }
        return layer
    }

    /// The path of a shape through its points.
    private static func outline(_ shape: String, points: [CGPoint]) throws -> CGMutablePath {
        guard points.count >= 2, let first = points.first, let last = points.last else {
            throw DesktopReply.Failure.invalid
        }
        let rect = CGRect(x: first.x, y: first.y, width: last.x - first.x, height: last.y - first.y).standardized
        let path = CGMutablePath()
        switch shape {
        case "circle": path.addEllipse(in: rect)
        case "rect", "fill": path.addRect(rect)
        case "box", "platter":
            let radius = min(12, rect.height / 2, rect.width / 2)
            path.addRoundedRect(in: rect, cornerWidth: radius, cornerHeight: radius)
        case "arc":
            guard points.count == 3 else { throw DesktopReply.Failure.invalid }
            path.move(to: first)
            path.addQuadCurve(to: last, control: points[1])
        case "line", "polyline", "ink": path.addLines(between: points)
        case "arrow": try arrow(path, from: first, to: last)
        default: throw DesktopReply.Failure.invalid
        }
        return path
    }

    /// A color name or #RRGGBB / #RRGGBBAA.
    private static func color(_ value: String) -> NSColor? {
        let named: [String: NSColor] = [
            "red": .systemRed, "orange": .systemOrange, "yellow": .systemYellow, "green": .systemGreen,
            "mint": .systemMint, "teal": .systemTeal, "cyan": .systemCyan, "blue": .systemBlue,
            "indigo": .systemIndigo, "purple": .systemPurple, "pink": .systemPink, "brown": .systemBrown,
            "gray": .systemGray, "black": .black, "white": .white
        ]
        if let color = named[value.lowercased()] { return color }
        guard value.first == "#", let raw = UInt64(value.dropFirst(), radix: 16) else { return nil }
        let alpha = value.count == 9
        let red = CGFloat((raw >> (alpha ? 24 : 16)) & 0xFF) / 255
        let green = CGFloat((raw >> (alpha ? 16 : 8)) & 0xFF) / 255
        let blue = CGFloat((raw >> (alpha ? 8 : 0)) & 0xFF) / 255
        return NSColor(srgbRed: red, green: green, blue: blue, alpha: alpha ? CGFloat(raw & 0xFF) / 255 : 1)
    }

    private static func arrow(_ path: CGMutablePath, from first: CGPoint, to last: CGPoint) throws {
        // Drawn as a hand would: a shallow bow from the start, and a head where it ends.
        let span = hypot(last.x - first.x, last.y - first.y)
        guard span > 0 else { throw DesktopReply.Failure.invalid }
        let along = CGPoint(x: (last.x - first.x) / span, y: (last.y - first.y) / span)
        let bow = CGPoint(x: (first.x + last.x) / 2 - along.y * span * 0.14,
                          y: (first.y + last.y) / 2 + along.x * span * 0.14)
        path.move(to: first)
        path.addQuadCurve(to: last, control: bow)
        let heading = atan2(last.y - bow.y, last.x - bow.x)
        let barb = min(14, max(8, span * 0.12))
        for side in [-1.0, 1.0] {
            let angle = heading + .pi + side * 0.45
            path.move(to: last)
            path.addLine(to: CGPoint(x: last.x + cos(angle) * barb, y: last.y + sin(angle) * barb))
        }
    }

    private static func stroke(_ shape: String, path: CGPath) -> CAShapeLayer {
        let layer = CAShapeLayer()
        layer.path = path
        // The host's pen: a thin blue stroke that reads as a mark on the page and leaves the words under it
        // legible. The model can choose another color, fill and width.
        layer.lineWidth = 2.5
        layer.strokeColor = NSColor.systemBlue.cgColor
        layer.fillColor = nil
        if shape == "platter" { layer.fillColor = NSColor.black.withAlphaComponent(0.6).cgColor }
        if shape == "fill" { layer.fillColor = NSColor.systemBlue.withAlphaComponent(0.18).cgColor }
        layer.lineCap = .round
        layer.lineJoin = .round
        return layer
    }

    /// Removes the drawings of one display, as the model's clearAnnotations does.
    internal func clear(display: CGDirectDisplayID?) {
        hideClose()
        guard let board = boards.removeValue(forKey: display ?? 0) else { return }
        board.panel.orderOut(nil)
    }

    /// Removes everything: the session is over.
    internal func clear() {
        hideClose()
        closePanel = nil
        boards.values.forEach { $0.panel.orderOut(nil) }
        boards.removeAll()
    }
}

extension EngineAnnotations {
    /// The full display panel remains click-through. Only a visible close button owns a mouse target.
    internal func hover(at position: CGPoint) {
        if let closePanel, closePanel.isVisible, closePanel.frame.contains(position) { return }
        for board in boards.values where board.panel.isVisible {
            let panel = board.panel
            let point = panel.convertPoint(fromScreen: position)
            if let card = board.cards.last(where: { $0.frame.insetBy(dx: -10, dy: -10).contains(point) }) {
                let corner = CGPoint(x: card.frame.minX, y: card.frame.maxY)
                showClose(for: card, near: panel.convertPoint(toScreen: corner), within: panel.frame)
                return
            }
            for canvas in board.canvases.values {
                for layer in (canvas.sublayers ?? []).reversed() {
                    let box = (layer as? CAShapeLayer)?.path?.boundingBoxOfPath ?? layer.frame
                    guard box.insetBy(dx: -10, dy: -10).contains(point) else { continue }
                    let corner = CGPoint(x: box.minX, y: box.maxY)
                    showClose(for: layer, near: panel.convertPoint(toScreen: corner), within: panel.frame)
                    return
                }
            }
        }
        hideClose()
    }

    private func showClose(for layer: AnyObject, near point: CGPoint, within screen: CGRect) {
        guard hovered !== layer, let control = closePanel ?? makeClosePanel() else { return }
        hovered = layer
        closePanel = control
        let size = control.frame.size
        let originX = min(max(screen.minX, point.x - size.width / 2), screen.maxX - size.width)
        let originY = min(max(screen.minY, point.y - size.height / 2), screen.maxY - size.height)
        control.setFrameOrigin(CGPoint(x: originX, y: originY))
        control.orderFrontRegardless()
    }

    private func makeClosePanel() -> NSPanel? {
        let description = "Close"
        guard let image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: description)
        else { return nil }
        let rect = NSRect(x: 0, y: 0, width: 22, height: 22)
        let control = NSPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel],
                              backing: .buffered, defer: false)
        control.isOpaque = false
        control.backgroundColor = .clear
        control.level = .floating
        control.canHide = false
        control.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let button = NSButton(image: image, target: self, action: #selector(removeHovered))
        button.frame = rect
        button.isBordered = false
        button.imageScaling = .scaleProportionallyUpOrDown
        button.wantsLayer = true
        button.layer?.cornerRadius = rect.width / 2
        button.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        control.contentView = button
        return control
    }

    private func hideClose() {
        hovered = nil
        closePanel?.orderOut(nil)
    }

    @objc private func removeHovered() {
        (hovered as? CALayer)?.removeFromSuperlayer()
        if let card = hovered as? NSView {
            card.removeFromSuperview()
            for board in boards.values { board.cards.removeAll { $0 === card } }
        }
        hideClose()
        onDismissed()
    }
}
