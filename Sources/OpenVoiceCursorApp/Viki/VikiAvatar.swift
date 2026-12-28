import AppKit
import SwiftUI

/// Visual mood for the Viki cloud character on the floating pill.
enum VikiMood: Equatable {
    case starting
    /// Smiling, with nothing going on: setup and the app icon.
    case resting
    case listening
    case thinking
    case speaking
}

/// The Viki cloud character: gently tilts as if carried by air and adapts its expression
/// to whether the agent is starting, listening, thinking, or speaking.
struct VikiCloudView: View {
    let mood: VikiMood
    var size: CGFloat = 24
    /// False holds it still, as in the app icon drawn from it.
    var tilts = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if mood == .starting {
                startingDisc
            } else if reduceMotion || !tilts {
                cloudCanvas
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 20.0)) { context in
                    let time = context.date.timeIntervalSinceReferenceDate
                    let phase = time.truncatingRemainder(dividingBy: 3_600)
                    cloudCanvas
                        .rotationEffect(.degrees(sin(phase * 2 * .pi / 7) * 4))
                }
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private var startingDisc: some View {
        Circle()
            .fill(
                LinearGradient(
                    stops: [
                        .init(color: Color(red: 56 / 255, green: 152 / 255, blue: 1), location: 0.06),
                        .init(color: Color(red: 133 / 255, green: 205 / 255, blue: 1), location: 0.51),
                        .init(color: Color(red: 175 / 255, green: 233 / 255, blue: 1), location: 0.93),
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
    }

    private var cloudCanvas: some View {
        Canvas { context, canvasSize in
            let scale = min(canvasSize.width, canvasSize.height) / 176.0
            context.scaleBy(x: scale, y: scale)

            switch mood {
            case .listening:
                drawListeningArcs(in: &context)
            case .speaking:
                drawSpeakingRays(in: &context)
            case .resting, .thinking, .starting:
                break
            }

            drawCloudBody(in: &context)

            switch mood {
            case .resting, .listening:
                drawListeningFace(in: &context)
            case .thinking:
                drawThinkingFace(in: &context)
            case .speaking:
                drawSpeakingFace(in: &context)
            case .starting:
                break
            }
        }
    }

    /// The cloud's outline, in the 176-point square the faces are drawn in.
    static let outline: Path = {
        var body = Path()
        body.move(to: CGPoint(x: 88, y: 24.2))
        body.addCurve(to: CGPoint(x: 126.5, y: 36.3), control1: CGPoint(x: 100.1, y: 13.2), control2: CGPoint(x: 121, y: 20.9))
        body.addCurve(to: CGPoint(x: 155.1, y: 69.3), control1: CGPoint(x: 146.3, y: 35.2), control2: CGPoint(x: 160.6, y: 50.6))
        body.addCurve(to: CGPoint(x: 147.4, y: 111.1), control1: CGPoint(x: 166.1, y: 81.4), control2: CGPoint(x: 161.7, y: 102.3))
        body.addCurve(to: CGPoint(x: 112.2, y: 144.1), control1: CGPoint(x: 147.4, y: 130.9), control2: CGPoint(x: 132, y: 146.3))
        body.addCurve(to: CGPoint(x: 62.7, y: 149.6), control1: CGPoint(x: 99, y: 160.6), control2: CGPoint(x: 77, y: 162.8))
        body.addCurve(to: CGPoint(x: 25.3, y: 121), control1: CGPoint(x: 41.8, y: 154), control2: CGPoint(x: 25.3, y: 140.8))
        body.addCurve(to: CGPoint(x: 16.5, y: 79.2), control1: CGPoint(x: 7.7, y: 114.4), control2: CGPoint(x: 4.4, y: 93.5))
        body.addCurve(to: CGPoint(x: 44, y: 41.8), control1: CGPoint(x: 9.9, y: 59.4), control2: CGPoint(x: 23.1, y: 39.6))
        body.addCurve(to: CGPoint(x: 88, y: 24.2), control1: CGPoint(x: 51.7, y: 22), control2: CGPoint(x: 70.4, y: 16.5))
        body.closeSubpath()
        return body
    }()

    private func drawCloudBody(in context: inout GraphicsContext) {
        let body = Self.outline
        let gradient = Gradient(stops: [
            .init(color: Color(red: 76 / 255, green: 157 / 255, blue: 244 / 255), location: 0),
            .init(color: Color(red: 92 / 255, green: 182 / 255, blue: 245 / 255), location: 0.52),
            .init(color: Color(red: 141 / 255, green: 218 / 255, blue: 248 / 255), location: 1),
        ])
        context.fill(
            body,
            with: .linearGradient(gradient, startPoint: CGPoint(x: 24.2, y: 22), endPoint: CGPoint(x: 145.2, y: 152.9))
        )
    }

    private func drawListeningArcs(in context: inout GraphicsContext) {
        let accent = Color(red: 121 / 255, green: 190 / 255, blue: 244 / 255)
        var arcs = Path()
        arcs.move(to: CGPoint(x: 18.7, y: 69.3))
        arcs.addCurve(to: CGPoint(x: 18.7, y: 107.8), control1: CGPoint(x: 7.7, y: 82.5), control2: CGPoint(x: 7.7, y: 94.6))
        arcs.move(to: CGPoint(x: 157.3, y: 69.3))
        arcs.addCurve(to: CGPoint(x: 157.3, y: 107.8), control1: CGPoint(x: 168.3, y: 82.5), control2: CGPoint(x: 168.3, y: 94.6))
        context.stroke(arcs, with: .color(accent), style: StrokeStyle(lineWidth: 5.5, lineCap: .round))
    }

    private func drawListeningFace(in context: inout GraphicsContext) {
        let ink = Color(red: 23 / 255, green: 75 / 255, blue: 121 / 255)
        let r: CGFloat = 6.05
        context.fill(Path(ellipseIn: CGRect(x: 63.8 - r, y: 85.8 - r, width: 2 * r, height: 2 * r)), with: .color(ink))
        context.fill(Path(ellipseIn: CGRect(x: 108.9 - r, y: 85.8 - r, width: 2 * r, height: 2 * r)), with: .color(ink))

        var smile = Path()
        smile.move(to: CGPoint(x: 75.9, y: 104.5))
        smile.addCurve(to: CGPoint(x: 100.1, y: 104.5), control1: CGPoint(x: 83.6, y: 110), control2: CGPoint(x: 92.4, y: 110))
        context.stroke(smile, with: .color(ink), style: StrokeStyle(lineWidth: 4.5, lineCap: .round))
    }

    private func drawThinkingFace(in context: inout GraphicsContext) {
        let ink = Color(red: 23 / 255, green: 75 / 255, blue: 121 / 255)
        let r: CGFloat = 5.83
        context.fill(Path(ellipseIn: CGRect(x: 62.7 - r, y: 81.4 - r, width: 2 * r, height: 2 * r)), with: .color(ink))
        context.fill(Path(ellipseIn: CGRect(x: 107.8 - r, y: 77.0 - r, width: 2 * r, height: 2 * r)), with: .color(ink))

        var smile = Path()
        smile.move(to: CGPoint(x: 79.2, y: 106.7))
        smile.addCurve(to: CGPoint(x: 94.6, y: 105.6), control1: CGPoint(x: 84.333, y: 110.367), control2: CGPoint(x: 89.467, y: 110))
        context.stroke(smile, with: .color(ink), style: StrokeStyle(lineWidth: 4.5, lineCap: .round))

        let bigDot: CGFloat = 6.05
        context.fill(
            Path(ellipseIn: CGRect(x: 133.1 - bigDot, y: 27.5 - bigDot, width: 2 * bigDot, height: 2 * bigDot)),
            with: .color(Color(red: 135 / 255, green: 205 / 255, blue: 245 / 255))
        )
        let smallDot: CGFloat = 3.85
        context.fill(
            Path(ellipseIn: CGRect(x: 150.7 - smallDot, y: 17.6 - smallDot, width: 2 * smallDot, height: 2 * smallDot)),
            with: .color(Color(red: 165 / 255, green: 221 / 255, blue: 249 / 255))
        )
    }

    private func drawSpeakingRays(in context: inout GraphicsContext) {
        let accent = Color(red: 121 / 255, green: 190 / 255, blue: 244 / 255)
        var rays = Path()
        rays.move(to: CGPoint(x: 15.4, y: 72.6))
        rays.addLine(to: CGPoint(x: 6.6, y: 68.2))
        rays.move(to: CGPoint(x: 14.3, y: 92.4))
        rays.addLine(to: CGPoint(x: 3.3, y: 92.4))
        rays.move(to: CGPoint(x: 159.5, y: 72.6))
        rays.addLine(to: CGPoint(x: 168.3, y: 68.2))
        rays.move(to: CGPoint(x: 161.7, y: 92.4))
        rays.addLine(to: CGPoint(x: 172.7, y: 92.4))
        context.stroke(rays, with: .color(accent), style: StrokeStyle(lineWidth: 5, lineCap: .round))
    }

    private func drawSpeakingFace(in context: inout GraphicsContext) {
        let ink = Color(red: 23 / 255, green: 75 / 255, blue: 121 / 255)
        var eyes = Path()
        eyes.move(to: CGPoint(x: 56.1, y: 84.7))
        eyes.addCurve(to: CGPoint(x: 71.5, y: 84.7), control1: CGPoint(x: 61.233, y: 79.567), control2: CGPoint(x: 66.367, y: 79.567))
        eyes.move(to: CGPoint(x: 101.2, y: 84.7))
        eyes.addCurve(to: CGPoint(x: 116.6, y: 84.7), control1: CGPoint(x: 106.333, y: 79.567), control2: CGPoint(x: 111.467, y: 79.567))
        context.stroke(eyes, with: .color(ink), style: StrokeStyle(lineWidth: 4.5, lineCap: .round))

        context.fill(
            Path(ellipseIn: CGRect(x: 75.9, y: 94.6, width: 22, height: 26.4)),
            with: .color(ink)
        )
        context.fill(
            Path(ellipseIn: CGRect(x: 80.85, y: 111.1, width: 12.1, height: 6.6)),
            with: .color(Color(red: 121 / 255, green: 200 / 255, blue: 244 / 255))
        )
    }
}

extension VikiCloudView {
    /// Viki for the menu bar: the cloud with its face cut out, as a template so macOS tints it for the bar.
    static func menuBarImage(side: CGFloat = 18) -> NSImage {
        let image = NSImage(size: NSSize(width: side, height: side), flipped: true) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            let scale = rect.width / 176
            context.scaleBy(x: scale, y: scale)
            context.addPath(outline.cgPath)
            context.setFillColor(NSColor.black.cgColor)
            context.fillPath()
            // Eyes and smile, a little bolder than the colour face so they still read at menu bar size.
            context.setBlendMode(.clear)
            let r: CGFloat = 11
            context.fillEllipse(in: CGRect(x: 63.8 - r, y: 85.8 - r, width: 2 * r, height: 2 * r))
            context.fillEllipse(in: CGRect(x: 108.9 - r, y: 85.8 - r, width: 2 * r, height: 2 * r))
            context.move(to: CGPoint(x: 70, y: 108))
            context.addCurve(to: CGPoint(x: 106, y: 108), control1: CGPoint(x: 80, y: 118), control2: CGPoint(x: 96, y: 118))
            context.setLineWidth(9)
            context.setLineCap(.round)
            context.strokePath()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Open Voice Cursor"
        return image
    }
}
