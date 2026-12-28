import Foundation
import OpenVoiceCursorCore

public struct TraceEvent: Equatable, Sendable {
    public let name: String
    /// Milliseconds since the task began.
    public let ms: Double
    /// When this command began to send real input, if the log confirms that it did.
    public let inputMs: Double?
    let fields: [String: TraceValue]

    public func number(_ key: String) -> Double? { if case .number(let value)? = fields[key] { return value } else { return nil } }
    public func word(_ key: String) -> String? { if case .word(let value)? = fields[key] { return value } else { return nil } }
    public func flag(_ key: String) -> Bool? { if case .flag(let value)? = fields[key] { return value } else { return nil } }
}

/// One task as the local log tells it. What the log does not say stays unknown.
public struct TraceTask: Identifiable, Equatable, Sendable {
    /// `rehearsal` and `previewed` come only from logs of versions that had a preview mode.
    public enum Mode: String, Sendable { case rehearsal, execute, unknown }
    public enum Outcome: String, Sendable {
        case finished, noAction = "no_action", unverified, asked, previewed, failed, stopped, replaced, running, unknown
    }

    /// Local only; names the log file, so it is never shown or exported.
    public let id: String
    public let startedAt: Date
    /// Logs from before Task History hold no date per task, no Send time and no normal end.
    public let isOlderLog: Bool
    public let mode: Mode
    public let outcome: Outcome
    public let reason: String?
    public let failure: String?
    /// Only for a task whose end is in the log.
    public let durationMs: Double?
    /// When each action that sent real input began. Waits and previews are not among them.
    public let actionMs: [Double]
    public let previewCount: Int
    public let events: [TraceEvent]

    public var firstActionMs: Double? { actionMs.first }

    /// The usual time from one action to the next.
    public var medianGapMs: Double? {
        let gaps = zip(actionMs.dropFirst(), actionMs).map(-).sorted()
        guard !gaps.isEmpty else { return nil }
        return gaps.count % 2 == 1 ? gaps[gaps.count / 2] : (gaps[gaps.count / 2 - 1] + gaps[gaps.count / 2]) / 2
    }
}

/// Reads the live logs back. Never writes, never follows links, and reads a bounded amount, newest first.
public enum TraceHistory {
    public struct Limits: Sendable {
        public var tasks = 50, files = 200, fileBytes = 2 << 20, totalBytes = 16 << 20
        public init() {}
    }

    /// Slow enough to belong off the main thread. A missing folder is an empty history.
    public static func load(folder: String = LiveRunLog.defaultFolder, limits: Limits = Limits()) -> [TraceTask] {
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [])
            .filter { $0.range(of: #"^\d{8}-\d{6}-live-\d+(-\d)?\.jsonl$"#, options: .regularExpression) != nil }
            .sorted(by: >).prefix(limits.files)
        var tasks: [TraceTask] = [], budget = limits.totalBytes
        for name in names where tasks.count < limits.tasks && budget > 0 {
            if Task.isCancelled { break }
            let path = folder + "/" + name
            guard let (data, modified) = read(path, limit: min(budget, limits.fileBytes)) else { continue }
            budget -= data.count
            tasks += parse(data, id: name, modified: modified, isOpen: LiveRunLog.isOpen(path))
        }
        return Array(tasks.sorted { $0.startedAt > $1.startedAt }.prefix(limits.tasks))
    }

    /// The end of a regular file of this user. A longer file loses its oldest lines.
    private static func read(_ path: String, limit: Int) -> (Data, Date)? {
        let descriptor = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { return nil }
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid(), info.st_size > 0 else { return nil }
        let skipped = max(0, Int(info.st_size) - limit)
        guard (try? file.seek(toOffset: UInt64(skipped))) != nil, var data = try? file.read(upToCount: limit) else { return nil }
        if skipped > 0 { data = data.firstIndex(of: 0x0A).map { Data(data[($0 + 1)...]) } ?? Data() }
        return (data, Date(timeIntervalSince1970: Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1e9))
    }

    typealias Record = [String: TraceValue]

    static func parse(_ data: Data, id: String, modified: Date, isOpen: Bool) -> [TraceTask] {
        let records: [Record] = data.split(separator: 0x0A).compactMap {
            guard let object = (try? JSONSerialization.jsonObject(with: Data($0))) as? [String: Any],
                  let record = TraceSchema.clean(object), record.number("t_ms") != nil else { return nil }
            return record
        }
        // The size limit can cut off the first line of a task. Older logs never number their tasks.
        let marked = records.contains { $0.number("task") != nil || ["task_started", "send_dropped"].contains($0.word("event")) }
        return marked ? parseMarked(records, id: id, isOpen: isOpen) : parseOlder(records, id: id, modified: modified)
    }

    // MARK: Logs that name the task on every line

    private static func parseMarked(_ records: [Record], id: String, isOpen: Bool) -> [TraceTask] {
        var tasks: [TraceTask] = [], groups: [Double: [Record]] = [:], order: [Double] = []
        for record in records {
            if record.word("event") == "send_dropped", let sent = record.number("sent_ms"), let wall = record.number("wall_ms") {
                tasks.append(make([record], id: "\(id)#d\(tasks.count)", start: sent, date: date(wall), isOlder: false,
                                  mode: mode(record), outcome: .stopped, reason: record.word("reason"), end: record.number("t_ms")))
            } else if let task = record.number("task") {
                if groups[task] == nil { order.append(task) }
                groups[task, default: []].append(record)
            }
        }
        for task in order {
            // Without its first line, cut off by the size limit, a task cannot be dated or timed.
            guard let lines = groups[task], let first = lines.first(where: { $0.word("event") == "task_started" }),
                  let opened = first.number("sent_ms"), let wall = first.number("wall_ms") else { continue }
            // A second Send can replace the words that opened the task before any request used them.
            let start = lines.first { $0.word("event") == "words_used" }?.number("sent_ms") ?? opened
            let end = lines.first { $0.word("event") == "task_ended" }
            let outcome = end.map { $0.word("outcome").flatMap(TraceTask.Outcome.init) ?? .unknown }
                ?? (isOpen && task == order.last ? .running : .unknown)
            tasks.append(make(lines, id: "\(id)#\(Int(task))", start: start, date: date(wall + start - opened), isOlder: false,
                              mode: mode(first), outcome: outcome, reason: end?.word("reason"), failure: end?.word("failure"),
                              end: end?.number("t_ms")))
        }
        return tasks
    }

    private static func date(_ wallMs: Double) -> Date { Date(timeIntervalSince1970: wallMs / 1000) }

    private static func mode(_ record: Record) -> TraceTask.Mode { record.flag("dry_run").map { $0 ? .rehearsal : .execute } ?? .unknown }

    // MARK: Older logs

    /// Only the order of the lines says what belongs together, and only a stop or a refusal was logged as an end.
    /// New words are listed on their own, because the log does not say whether the task before them had finished.
    private static func parseOlder(_ records: [Record], id: String, modified: Date) -> [TraceTask] {
        struct Entry { var records: [Record], utterance: Double?, awaitsRequest = true, requestOpen = false, replaced = false }
        var entries: [Entry] = []
        for record in records {
            let event = record.word("event") ?? ""
            if ["text_submitted", "partial_submitted"].contains(event) {
                let utterance = record.number("utterance")
                if let last = entries.indices.last, utterance != nil, entries[last].utterance == utterance {
                    entries[last].records.append(record)
                } else {
                    entries.append(Entry(records: [record], utterance: utterance))
                }
                continue
            }
            guard !["prime_done", "session_started"].contains(event), let last = entries.indices.last else { continue }
            // A command can end after newer words were logged, but it names the words it ran for. One that fits no
            // entry, or began before its own, is left out rather than given to another task.
            if let utterance = record.number("utterance") {
                let began = ["t_ms", "ready_ms", "started_ms"].compactMap(record.number).min()!
                guard let owner = entries.lastIndex(where: { $0.utterance == utterance }),
                      began >= entries[owner].records[0].number("t_ms")! else { continue }
                entries[owner].records.append(record)
                continue
            }
            switch event {
            case "request_sent": (entries[last].awaitsRequest, entries[last].requestOpen) = (false, true)
            case "stream_cancelled":
                // New words are logged just before the request they cancel, which belongs to the task before them.
                if entries[last].awaitsRequest, last > 0 {
                    entries[last - 1].records.append(record)
                    entries[last - 1].replaced = true
                    continue
                }
                entries[last].requestOpen = false
            case "first_output", "response_done":
                // Left over from a cancelled request.
                guard entries[last].requestOpen else { continue }
                if event == "response_done" { entries[last].requestOpen = false }
            default: break
            }
            entries[last].records.append(record)
        }
        guard let last = records.last?.number("t_ms") else { return [] }
        return entries.enumerated().map { index, entry in
            let start = entry.records[0].number("t_ms")!
            let end = entry.records.first { ["task_stopped", "done_without_action"].contains($0.word("event")) }
            let dry = entry.records.compactMap { $0.flag("dry_run") }.first
            return make(entry.records, id: "\(id)#\(index)", start: start,
                        // The file was last touched when its last line was written.
                        date: modified.addingTimeInterval((start - last) / 1000), isOlder: true,
                        mode: dry.map { $0 ? .rehearsal : .execute } ?? .unknown,
                        outcome: end.map { $0.word("event") == "task_stopped" ? .stopped : .failed } ?? (entry.replaced ? .replaced : .unknown),
                        reason: end?.word("reason"), end: end?.number("t_ms"))
        }
    }

    // MARK: Numbers

    private static func make(_ records: [Record], id: String, start: Double, date: Date, isOlder: Bool, mode: TraceTask.Mode,
                             outcome: TraceTask.Outcome, reason: String? = nil, failure: String? = nil, end: Double?) -> TraceTask {
        var previews = 0
        let events = records.map { record in
            let event = record.word("event") ?? "other", ran = event == "command_executed"
            let isWait = ["wait", "done"].contains(record.word("name"))
            var input: Double?
            if ran || event == "command_refused" {
                // Without the flag, a preview and real input look the same.
                switch record.flag("dry_run") {
                case true?: if ran, !isWait { previews += 1 }
                case false?: input = record.number("posted_ms") ?? (isOlder && ran && !isWait ? record.number("started_ms") : nil)
                case nil: break
                }
            }
            return TraceEvent(name: event, ms: record.number("t_ms")! - start, inputMs: input.map { $0 - start }, fields: record)
        }
        return TraceTask(id: id, startedAt: date, isOlderLog: isOlder, mode: mode, outcome: outcome, reason: reason, failure: failure,
                         durationMs: end.map { $0 - start }, actionMs: events.compactMap(\.inputMs).sorted(), previewCount: previews, events: events)
    }

    // MARK: Export

    /// One task as JSON: the same fixed names and numbers, with times relative to its start. No ids, paths or text.
    public static func export(_ task: TraceTask) -> Data {
        // Requests are counted within the task.
        var requests: [Double: Int] = [:]
        let lines: [[String: Any]] = task.events.map { event in
            var line: [String: Any] = ["event": event.name, "at_ms": round(event.ms)]
            if let request = event.number("request") {
                let known = requests[request] ?? requests.count + 1
                requests[request] = known
                line["request"] = known
            }
            for (key, value) in event.fields where !TraceSchema.links.contains(key) && !["event", "brain", "t_ms"].contains(key) {
                if TraceSchema.moments.contains(key), case .number(let time) = value {
                    // Every moment shares the clock of `t_ms`.
                    line[key] = round(time - (event.number("t_ms")! - event.ms))
                } else {
                    // On a command that ran, `stale` only says that something on the screen had changed.
                    line[key == "stale" ? "screen_changed" : key] = value.json
                }
            }
            return line
        }
        var summary: [String: Any] = ["started_at": ISO8601DateFormatter().string(from: task.startedAt), "mode": task.mode.rawValue,
                                      "outcome": task.outcome.rawValue, "older_log": task.isOlderLog, "actions": task.actionMs.count,
                                      "previews": task.previewCount]
        summary["reason"] = task.reason
        summary["failure"] = task.failure
        summary["duration_ms"] = task.durationMs.map(round)
        summary["first_action_ms"] = task.firstActionMs.map(round)
        summary["median_gap_ms"] = task.medianGapMs.map(round)
        let document: [String: Any] = ["format": "open-voice-cursor-trace", "version": 1, "task": summary, "events": lines]
        return (try? JSONSerialization.data(withJSONObject: document, options: [.prettyPrinted, .sortedKeys])) ?? Data()
    }

    private static func round(_ ms: Double) -> Any { TraceValue.number((ms * 10).rounded() / 10).json }
}

extension [String: TraceValue] {
    func number(_ key: String) -> Double? { if case .number(let value)? = self[key] { return value } else { return nil } }
    func word(_ key: String) -> String? { if case .word(let value)? = self[key] { return value } else { return nil } }
    func flag(_ key: String) -> Bool? { if case .flag(let value)? = self[key] { return value } else { return nil } }
}

private extension [String] {
    func contains(_ element: String?) -> Bool { element.map { contains($0) } ?? false }
}
