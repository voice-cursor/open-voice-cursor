import Foundation
import LiveBrain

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
    }

    var id = UUID().uuidString
    var started = Date()
    var said: String
    var state = State.working
    /// The answer or question it ended with, or why it stopped.
    var note: String?
    var seconds: Double?
    var requests: [Request] = []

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

/// The tasks the workbench lists. They live in memory and are gone when the app quits. Those of a recorded session are also
/// on disk, and come back at the next launch.
@MainActor final class TaskHistory: ObservableObject {
    nonisolated static let limit = 500, pictureLimit = 120

    /// Newest first.
    @Published private(set) var tasks: [TaskRecord] = []
    private var pictures: [String: Data] = [:]
    private var pictureOrder: [String] = []
    /// Where the pictures of a task read from disk are.
    private var folders: [String: URL] = [:]

    subscript(id: String) -> TaskRecord? { tasks.first { $0.id == id } }

    func update(_ task: TaskRecord) {
        if let index = tasks.firstIndex(where: { $0.id == task.id }) { tasks[index] = task } else { tasks.insert(task, at: 0) }
        if tasks.count > Self.limit { tasks.removeLast(tasks.count - Self.limit) }
    }

    func keep(_ picture: Data, name: String) {
        pictures[name] = picture
        pictureOrder.append(name)
        if pictureOrder.count > Self.pictureLimit { pictures[pictureOrder.removeFirst()] = nil }
    }

    func picture(of request: TaskRecord.Request, in task: TaskRecord) -> Data? {
        guard !request.picture.isEmpty else { return nil }
        if let folder = folders[task.id] { return try? Data(contentsOf: folder.appendingPathComponent(request.picture)) }
        return pictures[request.picture]
    }

    /// Recorded tasks of earlier launches.
    func load(from folder: String = SessionRecorder.defaultFolder) async {
        let found = await Task.detached(priority: .utility) { Self.read(folder) }.value
        let known = Set(tasks.map(\.id))
        let fresh = found.filter { !known.contains($0.task.id) }
        for entry in fresh { folders[entry.task.id] = entry.folder }
        tasks = Array((tasks + fresh.map(\.task)).sorted { $0.started > $1.started }.prefix(Self.limit))
    }

    nonisolated private static func read(_ path: String) -> [(task: TaskRecord, folder: URL)] {
        let manager = FileManager.default, root = URL(fileURLWithPath: path, isDirectory: true)
        // The name of a session's folder begins with its date.
        let sessions = ((try? manager.contentsOfDirectory(atPath: path)) ?? []).sorted(by: >)
        var found: [(task: TaskRecord, folder: URL)] = []
        for session in sessions where found.count < limit {
            let folder = root.appendingPathComponent(session, isDirectory: true)
            for name in (try? manager.contentsOfDirectory(atPath: folder.path)) ?? [] where name.hasPrefix("task-") && name.hasSuffix(".json") {
                guard let data = try? Data(contentsOf: folder.appendingPathComponent(name)),
                      let task = try? TaskLog.decoder.decode(TaskRecord.self, from: data) else { continue }
                // A picture is only ever read from the task's own folder.
                guard task.requests.allSatisfy({ !$0.picture.contains("/") }) else { continue }
                found.append((task, folder))
            }
        }
        return found
    }
}

/// Follows one session and writes down its tasks.
@MainActor final class TaskLog {
    nonisolated static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    private let history: TaskHistory
    private let recording: RecordingSwitch
    private let write: (Data, String) -> Void
    private let clock: () -> TimeInterval
    private var task: TaskRecord?
    private var began: TimeInterval = 0
    /// The switch has been on since the task began, so the task may be written to disk.
    private var isRecorded = false
    /// Requests sent whose reply is not being carried out yet. Some never are: newer words overtook them.
    private var waiting: [String: (request: TaskRecord.Request, sent: TimeInterval)] = [:]
    private var pictures = 0
    private let prefix = UUID().uuidString.prefix(8)

    init(history: TaskHistory, recording: RecordingSwitch, clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         write: @escaping (Data, String) -> Void) {
        (self.history, self.recording, self.clock, self.write) = (history, recording, clock, write)
    }

    func begin(_ said: String) {
        if var open = task {
            // A paused task the user goes on with is the same task.
            if open.state == .paused, open.said == said {
                (open.state, open.note, open.seconds) = (.working, nil, nil)
                return set(open)
            }
            (open.state, open.seconds) = (.stopped, open.seconds ?? clock() - began)
            close(open)
        }
        began = clock()
        isRecorded = recording.isOn
        set(TaskRecord(said: said))
    }

    /// What the user said since the task began belongs to it too.
    func say(_ said: String) {
        guard var open = task, open.state == .working, !said.isEmpty else { return }
        open.said = said
        set(open)
    }

    func end(_ state: TaskRecord.State, note: String? = nil) {
        guard var open = task else { return }
        (open.state, open.note, open.seconds) = (state, note, clock() - began)
        set(open)
        if state != .paused { close(open) }
    }

    /// The session is over, and with it whatever was still open.
    func finish() {
        guard var open = task else { return }
        if open.state == .working || open.state == .paused { open.state = .stopped }
        open.seconds = open.seconds ?? clock() - began
        close(open)
    }

    private func set(_ next: TaskRecord) {
        task = next
        history.update(next)
    }

    private func close(_ last: TaskRecord) {
        history.update(last)
        task = nil
        waiting = [:]
        if isRecorded, recording.isOn { write(Data(last.trace.utf8), "task-\(last.id).json") }
    }

    // MARK: What the engine tells

    func picture(_ jpeg: Data) -> String {
        pictures += 1
        let name = "picture-\(prefix)-\(pictures).jpg"
        history.keep(jpeg, name: name)
        return name
    }

    func note(_ kind: String, _ fields: [String: String]) {
        let id = fields["id"] ?? ""
        switch kind {
        case "plan":
            if let words = fields["request"] { say(words) }
            waiting[id] = (.init(id: id, at: max(0, clock() - began), message: fields["message"] ?? "", model: fields["model"] ?? "",
                                 effort: fields["effort"] ?? "", app: fields["app"] ?? "", picture: fields["picture"] ?? ""), clock())
        case "command":
            guard let entry = waiting[id], entry.request.first == nil else { return }
            waiting[id]?.request.first = clock() - entry.sent
        case "do":
            guard var open = task else { return }
            if open.requests.last?.id != id {
                guard let entry = waiting.removeValue(forKey: id) else { return }
                open.requests.append(entry.request)
            }
            open.requests[open.requests.count - 1].commands.append(
                .init(at: clock() - began, line: fields["line"] ?? "", outcome: "sending", receipt: ""))
            set(open)
        case "did":
            guard var open = task, let request = open.requests.indices.last,
                  let command = open.requests[request].commands.indices.last,
                  open.requests[request].commands[command].outcome == "sending" else { return }
            open.requests[request].commands[command].outcome = fields["error"] != nil ? "interrupted" : fields["sent"] == "no" ? "not sent" : "sent"
            open.requests[request].commands[command].receipt = fields["receipt"] ?? ""
            set(open)
        default: break
        }
    }
}
