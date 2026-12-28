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
    }

    struct Request: Codable, Equatable {
        var id: String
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

    /// The task as text, for a bug report. No picture is part of it.
    var trace: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return (try? encoder.encode(self)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }
}
