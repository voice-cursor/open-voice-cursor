import AppKit
import SwiftUI

struct PermissionGuideView: View {
    let card: PermissionGuide.Card
    let back: () -> Void
    /// The background moves the card; true when the drag ends.
    let move: (_ ended: Bool) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "arrow.up").font(.system(size: 22, weight: .black)).frame(width: 26, height: 26)
                    .keyframeAnimator(initialValue: CGFloat(1), repeating: !reduceMotion) { arrow, scale in
                        arrow.scaleEffect(x: 1, y: scale, anchor: .bottom)
                    } keyframes: { _ in
                        LinearKeyframe(1, duration: 0.6)
                        CubicKeyframe(1.3, duration: 0.15)
                        CubicKeyframe(1, duration: 0.2)
                    }
                    .accessibilityHidden(true)
                Text(card.words).font(.system(size: 12, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
            }
            .padding(.leading, 36)
            HStack(spacing: 12) {
                Button(action: back) {
                    Image(systemName: "chevron.left").font(.system(size: 12, weight: .semibold))
                        .frame(width: 24, height: 24).background(.primary.opacity(0.06), in: Circle())
                }
                .buttonStyle(.plain).help("Back to Open Voice Cursor").accessibilityLabel("Back to Open Voice Cursor")
                app
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .frame(width: GuidePlacement.size.width, height: GuidePlacement.size.height)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 2).onChanged { _ in move(false) }.onEnded { _ in move(true) })
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.primary.opacity(0.18)))
    }

    @ViewBuilder private var app: some View {
        let row = HStack(spacing: 8) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)).resizable().frame(width: 24, height: 24)
                .accessibilityHidden(true)
            Text("Open Voice Cursor").font(.system(size: 13, weight: .medium))
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8).frame(height: 36)
        if case .drag = card {
            row.background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(.primary.opacity(0.1)))
                .overlay { AppDragSource() }
        } else {
            row
        }
    }
}

/// Drags the app itself, as from Finder.
private struct AppDragSource: NSViewRepresentable {
    func makeNSView(context: Context) -> Source { Source() }
    func updateNSView(_ view: Source, context: Context) {}

    final class Source: NSView, NSDraggingSource {
        init() {
            super.init(frame: .zero)
            setAccessibilityElement(true)
            setAccessibilityRole(.button)
            setAccessibilityLabel("Open Voice Cursor application")
            setAccessibilityHelp("Drag it to the list in System Settings, or use the Add button there.")
        }

        required init?(coder: NSCoder) { nil }
        nonisolated deinit {}
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        // Otherwise the card itself moves instead of the app being dragged out of it.
        override var mouseDownCanMoveWindow: Bool { false }
        override func mouseDown(with event: NSEvent) {}
        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }

        override func mouseDragged(with event: NSEvent) {
            let url = Bundle.main.bundleURL, point = convert(event.locationInWindow, from: nil)
            let item = NSDraggingItem(pasteboardWriter: url as NSURL)
            item.setDraggingFrame(CGRect(x: point.x - 16, y: point.y - 16, width: 32, height: 32),
                                  contents: NSWorkspace.shared.icon(forFile: url.path))
            beginDraggingSession(with: [item], event: event, source: self)
        }

        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }
    }
}
