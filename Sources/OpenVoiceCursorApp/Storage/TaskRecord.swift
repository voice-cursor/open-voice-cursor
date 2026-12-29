import Foundation

/// One task as the workbench shows it: what was said, every request to the model and every command it sent back.
struct TaskRecord: Codable, Identifiable, Equatable {
    enum State: String, Codable, CaseIterable {
        case working, finished, asked, paused, stopped, failed

        var title: String {
            switch self {
            case .working: return "Working"
            case .finished: return "Finished"
            case .asked: return "Asked you"
            case .paused: return "Paused"
            case .stopped: return "Stopped"
            case .failed: return "Failed"
            }
        }
    }

    struct Command: Codable, Equatable {
        /// Seconds since the task began.
        var at: Double
        /// As the model wrote it.
        var line: String
        /// What became of it. "Sent" says that it went out, not that it worked.
        var outcome: String
        /// What the model is told about it.
        var receipt: String
        /// Seconds it took. Nil while it runs, and for tasks of earlier versions.
        var took: Double?
    }

    struct Request: Codable, Equatable {
        var id: String
        /// Seconds since the task began. Below zero when the model was asked while the user still spoke.
        var at: Double
        var message: String
        var model: String
        var effort: String
        /// The app in front when it was sent.
        var app: String
        /// The name of the picture that went with it.
        var picture: String
        /// Seconds until the first command arrived.
        var first: Double?
        var commands: [Command] = []
        var spent: TaskSpending?
    }

    var id = UUID().uuidString
    var started = Date()
    var said: String
    var state = State.working
    /// The answer or question it ended with, or why it stopped.
    var note: String?
    var seconds: Double?
    var requests: [Request] = []
    /// All of its requests, also those that newer words overtook. Nil for tasks of earlier versions.
    var spent: TaskSpending?

    var app: String { requests.last { !$0.app.isEmpty }?.app ?? "" }

    func matches(_ words: String) -> Bool {
        let words = words.trimmingCharacters(in: .whitespacesAndNewlines)
        return words.isEmpty || ([said, app, note ?? ""] + requests.flatMap { $0.commands.map(\.line) })
            .contains { $0.localizedCaseInsensitiveContains(words) }
    }

    // MARK: Where the time went

    /// A stretch of time in seconds since the task began.
    struct Span: Equatable {
        enum Kind { case thinking, acting }
        let kind: Kind
        /// Which request it belongs to.
        let request: Int
        let from: Double, to: Double
    }

    /// Waiting for the first command of each reply, and carrying out its commands. The rest of a reply is still being written
    /// meanwhile, so the time after the first command counts as acting.
    var spans: [Span] {
        requests.enumerated().flatMap { index, request -> [Span] in
            var spans: [Span] = []
            if let first = request.first { spans.append(.init(kind: .thinking, request: index, from: request.at, to: request.at + first)) }
            if let from = request.commands.first?.at, let to = request.commands.compactMap({ line in line.took.map { line.at + $0 } }).max() {
                spans.append(.init(kind: .acting, request: index, from: from, to: to))
            }
            return spans
        }
    }

    func time(_ kind: Span.Kind) -> Double { spans.reduce(0) { $1.kind == kind ? $0 + $1.to - $1.from : $0 } }

    /// The task as text, for a bug report. No picture is part of it.
    var trace: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return (try? encoder.encode(self)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }
}
