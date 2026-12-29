import Foundation
import LiveExecution

/// One earlier exchange of the session, kept so that the next request can show it to the model as it
/// happened: what had been asked, the picture the model saw, what it replied, and what the host then
/// reported. With it the model knows what it has already seen and tried, the way anyone working at a
/// screen does, instead of meeting every picture for the first time.
internal struct EngineExchange: Sendable {
    internal let request: String
    internal var picture: Data?
    internal let reply: String
    internal let results: [String]
}

@MainActor
internal final class EngineDialogue {
    /// Pictures are most of the size of a request, and every request carries the session again. What the
    /// model read on a picture exists nowhere else, so pictures stay for as long as a request can carry
    /// them. When they outgrow that, the older half goes at once, which also keeps the unchanged start of
    /// the conversation the same from one request to the next.
    internal static let pictureBytes = 4_000_000
    internal static let length = 120
    internal private(set) var exchanges: [EngineExchange] = []

    internal func append(_ exchange: EngineExchange) {
        exchanges.append(exchange)
        if exchanges.count > Self.length { exchanges.removeFirst(exchanges.count - Self.length) }
        var held = exchanges.reduce(0) { $0 + ($1.picture?.count ?? 0) }
        guard held > Self.pictureBytes else { return }
        for index in exchanges.indices where held > Self.pictureBytes / 2 {
            held -= exchanges[index].picture?.count ?? 0
            exchanges[index].picture = nil
        }
    }

    internal func clear() { exchanges.removeAll() }
}

extension DesktopStep {
    /// The command as the model writes it, for showing its own earlier replies back to it.
    internal var line: String {
        let parts: [Any]
        switch self {
        case .pointer(let gesture, let point): parts = [gesture.rawValue, point.pixelX, point.pixelY]
        case .glide(let point, let speed): parts = ["move", point.pixelX, point.pixelY, speed]
        case .hotkey(let name): parts = ["hotkey", name]
        case .unnote(let number): parts = ["note", number]
        case .confirm(let milliseconds, let point, let text):
            parts = ["confirm", milliseconds, point.pixelX, point.pixelY, text]
        case .drag(let from, let target): parts = ["drag", from.pixelX, from.pixelY, target.pixelX, target.pixelY]
        case .scroll(let point, let lines): parts = ["scroll", point.pixelX, point.pixelY, lines]
        case .wheel(let point, let down, let right): parts = ["scroll", point.pixelX, point.pixelY, down, right]
        case .open(let name): parts = ["open", name]
        case .key(let chord): parts = ["key", chord]
        case .keys(let keys): parts = ["keys", keys]
        case .write(let text), .dictate(let text): parts = ["write", text]
        case .wait(let until): parts = ["wait", (until * 1000).rounded() / 1000]
        case .sleep(let milliseconds): parts = ["sleep", milliseconds]
        case .inspect(let point): parts = ["inspect", point.pixelX, point.pixelY]
        case .mark(let kind, let from, let target, let pen):
            var style: [String: Any] = [:]
            if let color = pen.color { style["color"] = color }
            if let fill = pen.fill { style["fill"] = fill }
            if let width = pen.width { style["width"] = width }
            parts = [kind, from.pixelX, from.pixelY, target.pixelX, target.pixelY] + (style.isEmpty ? [] : [style])
        case .hold(let key): parts = ["hold", key]
        case .anchor(let point): parts = ["hold", "primary", point.pixelX, point.pixelY]
        case .button(let name, let point): parts = ["hold", name, point.pixelX, point.pixelY]
        case .lift(let name): parts = ["release", name]
        case .drawing(let drawing):
            if let caption = drawing.caption, let point = drawing.points.first {
                parts = [drawing.kind.rawValue, point.pixelX, point.pixelY, caption]
            } else {
                parts = [drawing.kind.rawValue] + drawing.points.flatMap { [$0.pixelX, $0.pixelY] }
            }
        case .pageClick(let element): parts = ["pageClick", element]
        case .display(let number): parts = ["display", number]
        case .pageFill(let element, let text): parts = ["pageFill", element, text]
        case .delegate(let job): parts = ["delegate", job]
        case .agent(let command): parts = command.parts
        case .note(let fact): parts = ["note", fact]
        case .task(let text): parts = ["task", text]
        case .title(let words): parts = ["title", words]
        case .ask(let text): parts = ["ask", text]
        case .answer(let text): parts = ["answer", text]
        case .unfinished(let text): parts = ["unfinished", text]
        default: parts = [name]
        }
        guard let data = try? JSONSerialization.data(withJSONObject: parts, options: [.withoutEscapingSlashes]),
              let text = String(data: data, encoding: .utf8) else { return "[\"\(name)\"]" }
        return text
    }
}
