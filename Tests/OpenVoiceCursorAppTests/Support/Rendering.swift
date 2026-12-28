import AppKit
import SwiftUI
import XCTest

/// Draws a view in memory, the way its window would. No window reaches the screen.
/// With OVC_RENDER_DIR set the picture is kept there, to look at.
@MainActor @discardableResult
func render(_ view: some View, size: CGSize? = nil, dark: Bool = false, name: String) throws -> CGSize {
    let host = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
    host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    host.frame = CGRect(origin: .zero, size: size ?? host.fittingSize)
    host.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
    host.cacheDisplay(in: host.bounds, to: bitmap)
    if let target = ProcessInfo.processInfo.environment["OVC_RENDER_DIR"] {
        try bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(target)/\(name).png"))
    }
    return host.frame.size
}
