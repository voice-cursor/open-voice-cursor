import Foundation
import LiveExecution

/// A shared in-memory budget for historical screenshots and turn transcripts. No queued inputs are retained.
@MainActor
internal final class EngineSessionMemory {
    nonisolated internal struct Page: Encodable, Sendable {
        internal let id: Int
        internal let capturedMs: UInt64
        internal let image: Bool
    }

    nonisolated internal struct Index: Encodable, Sendable {
        internal let firstID: Int
        internal let latest: [Page]
    }

    private struct Entry {
        internal let page: Page
        internal let image: Data?
        internal let text: String?
        internal var bytes: Int { (image?.count ?? 0) + (text?.utf8.count ?? 0) + 192 }
    }

    private let capacityBytes = 24 * 1024 * 1024
    private var entries: [Entry] = []
    private var nextID = 1
    private var bytes = 0
    private var lastFrame: UInt64?
    private var lastTaskFrame: Int?
    private var selection: Int?
    private var needsObservation = true

    nonisolated deinit {}

    internal var index: Index? {
        guard let first = entries.first else { return nil }
        return Index(firstID: first.page.id, latest: entries.suffix(12).map(\.page))
    }

    internal var recent: [String] {
        var remaining = 12 * 1024
        var result: [String] = []
        for entry in entries.reversed() {
            guard let text = entry.text else { continue }
            guard text.utf8.count <= remaining else { break }
            result.append(text)
            remaining -= text.utf8.count
        }
        return result.reversed()
    }

    internal func begin() {
        lastTaskFrame = entries.last(where: { $0.image != nil })?.page.id
        selection = nil
        needsObservation = true
    }

    internal func remember(_ exchange: String, at time: UInt64) {
        let page = Page(id: nextID, capturedMs: time, image: false)
        append(Entry(page: page, image: nil, text: exchange))
    }

    /// A picture at most every four seconds, and the first one of each task.
    internal func record(_ view: EngineDesktopInput, timeline: EngineTimeline) {
        guard let frame = view.picture, let scene = frame.scene, frame.displayTime != lastFrame,
              let time = timeline.history.snapshot(frame: frame.displayTime).capturedMs else { return }
        let previous = entries.last(where: { $0.image != nil })
        if !needsObservation, let prior = previous?.page.capturedMs, time < prior + 4_000 { return }
        lastFrame = frame.displayTime
        needsObservation = false
        guard previous?.image != scene.jpeg else { return }
        let page = Page(id: nextID, capturedMs: time, image: true)
        append(Entry(page: page, image: scene.jpeg, text: nil))
    }

    private func append(_ entry: Entry) {
        guard entry.bytes <= capacityBytes else { return }
        while bytes + entry.bytes > capacityBytes { bytes -= entries.removeFirst().bytes }
        entries.append(entry)
        bytes += entry.bytes
        nextID += 1
    }

    internal func select(_ action: DesktopStep) -> String {
        let page: Int?
        if case .historyPage(let requested) = action { page = requested } else { page = nil }
        selection = nil
        let newest = entries.last(where: { $0.image != nil })?.page.id
        guard let id = page ?? lastTaskFrame ?? newest, entries.contains(where: { $0.page.id == id }) else {
            return "history page unavailable"
        }
        selection = id
        return "Historical evidence page \(id) follows."
    }

    internal func attach(to options: inout EngineDesktopRequest.Options) {
        defer { selection = nil }
        guard let selection, let entry = entries.first(where: { $0.page.id == selection }) else { return }
        options.reference = entry.image
        options.recalledText = entry.text
    }

    internal func forgetSelection() { selection = nil }

    internal func clear() {
        entries.removeAll()
        bytes = 0
        lastTaskFrame = nil
        lastFrame = nil
        selection = nil
    }
}
