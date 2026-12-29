import Foundation
import Providers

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
    /// Every request sent: the task it belongs to, or nil while none has begun, and what it used.
    private var sent: [String: (task: String?, spent: TaskSpending)] = [:]
    private let price: (TokenUsage, _ model: String) -> Double?
    private var models: [String: String] = [:]
    /// Tasks that were written to disk.
    private var kept = Set<String>()
    private var pictures = 0
    private let prefix = UUID().uuidString.prefix(8)

    init(history: TaskHistory, recording: RecordingSwitch, clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         price: @escaping (TokenUsage, _ model: String) -> Double? = { _, _ in nil }, write: @escaping (Data, String) -> Void) {
        (self.history, self.recording, self.clock, self.write) = (history, recording, clock, write)
        self.price = price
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
        var next = TaskRecord(said: said)
        // The model is asked while the user still speaks, before there is a task.
        for id in sent.keys where sent[id]?.task == nil {
            sent[id]?.task = next.id
            next.spent = Self.sum(next.spent, sent[id]?.spent)
        }
        set(next)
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
        if isRecorded, recording.isOn {
            kept.insert(last.id)
            keep(last)
        }
    }

    private func keep(_ task: TaskRecord) { write(Data(task.trace.utf8), "task-\(task.id).json") }

    private static func sum(_ one: TaskSpending?, _ other: TaskSpending?) -> TaskSpending? {
        guard var total = one, let other else { return one ?? other }
        total.add(other)
        return total
    }

    // MARK: What it cost

    private func ask(_ id: String, model: String) {
        let spent = TaskSpending(requests: 1)
        sent[id] = (task?.id, spent)
        models[id] = model
        guard var open = task else { return }
        open.spent = Self.sum(open.spent, spent)
        set(open)
    }

    /// The count comes with the end of a reply, when its commands may have ended the task already.
    private func count(_ id: String, _ usage: TokenUsage) {
        guard let entry = sent[id], entry.spent.counted == 0 else { return }
        var one = TaskSpending()
        one.add(usage, dollars: price(usage, models[id] ?? ""))
        sent[id]?.spent.add(one)
        waiting[id]?.request.spent = sent[id]?.spent
        guard let owner = entry.task, var record = task?.id == owner ? task : history[owner] else { return }
        record.spent = Self.sum(record.spent, one)
        if let index = record.requests.firstIndex(where: { $0.id == id }) { record.requests[index].spent = sent[id]?.spent }
        if task?.id == owner { return set(record) }
        history.update(record)
        if kept.contains(owner), recording.isOn { keep(record) }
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
            ask(id, model: fields["model"] ?? "")
            waiting[id] = (.init(id: id, at: 0, message: fields["message"] ?? "", model: fields["model"] ?? "",
                                 effort: fields["effort"] ?? "", app: fields["app"] ?? "", picture: fields["picture"] ?? ""), clock())
        case "usage":
            func number(_ name: String) -> Int { fields[name].flatMap { Int($0) } ?? 0 }
            count(id, TokenUsage(input: number("input"), cached: number("cached"), written: number("written"), output: number("output"),
                                 tier: fields["tier"]))
        case "command":
            guard let entry = waiting[id], entry.request.first == nil else { return }
            waiting[id]?.request.first = clock() - entry.sent
        case "do":
            guard var open = task else { return }
            if open.requests.last?.id != id {
                guard var entry = waiting.removeValue(forKey: id) else { return }
                // Known only now: a request can be older than its task.
                entry.request.at = entry.sent - began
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
            open.requests[request].commands[command].took = clock() - began - open.requests[request].commands[command].at
            open.requests[request].commands[command].receipt = fields["receipt"] ?? ""
            set(open)
        default: break
        }
    }
}
