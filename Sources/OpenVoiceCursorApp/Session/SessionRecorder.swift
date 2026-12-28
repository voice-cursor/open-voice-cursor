import Foundation

/// Whether sessions are recorded for review. Off until the user turns it on; the app remembers the choice.
final class RecordingSwitch: @unchecked Sendable {
    private let lock = NSLock()
    private var on = false

    var isOn: Bool {
        get { lock.withLock { on } }
        set { lock.withLock { on = newValue } }
    }
}

/// What a session did, for someone reviewing it later: the words, every picture sent, the model's raw replies, every
/// command and what became of it. This is task content, so it is written only while the user has turned recording on, and
/// only to this Mac. Keys, request headers, the environment and audio are never passed in.
///
/// Every write happens on a background queue. A failed write is dropped; it never reaches the task.
final class SessionRecorder: @unchecked Sendable {
    static var defaultFolder: String {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Open Voice Cursor/recordings").path
    }
    static let format = 1

    private let toggle: RecordingSwitch
    private let folder: String
    private let meta: [String: Any]
    private let name: String
    private let queue = DispatchQueue(label: "io.github.withalignai.openvoicecursor.recording", qos: .utility)

    // Only touched on `queue`.
    private var directory: String?
    private var events: FileHandle?
    private var unusable = false

    init(toggle: RecordingSwitch, folder: String = SessionRecorder.defaultFolder, build: String = BuildInfo.revision, model: String? = nil) {
        self.toggle = toggle
        self.folder = folder
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyyMMdd-HHmmss"
        name = "\(format.string(from: Date()))-live-\(getpid())"
        var meta: [String: Any] = ["format": Self.format, "build": build]
        meta["model"] = model
        self.meta = meta
    }

    /// One line of the event file.
    func note(_ event: String, _ fields: [String: String]) {
        guard toggle.isOn else { return }
        let time = Double(DispatchTime.now().uptimeNanoseconds) / 1e6, date = Date()
        queue.async { [self] in
            guard prepare() != nil else { return }
            append(event, fields, time: time, date: date)
        }
    }

    /// Keeps a file beside the events: a picture the engine sent, as the exact bytes that were uploaded, or the record of a task.
    /// The record of a task is written again when the count of its last request comes in.
    func keep(_ data: Data, name: String, replacing: Bool = false) {
        guard toggle.isOn else { return }
        queue.async { [self] in
            if let directory = prepare() { Self.create(directory + "/" + name, data, replacing: replacing) }
        }
    }

    /// Returns once everything recorded so far is on disk. For tests and for the end of a session.
    func flush() { queue.sync {} }

    /// The folder of this session, once something was recorded.
    var path: String? { queue.sync { directory } }

    // MARK: Writing

    private let clock: ISO8601DateFormatter = {
        let format = ISO8601DateFormatter()
        format.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return format
    }()

    private func append(_ event: String, _ fields: [String: String], time: Double, date: Date) {
        // `task` is always 0: the engine keeps no task numbers, and readers of the format expect the field.
        let line = (fields as [String: Any]).merging(["event": event, "wall": clock.string(from: date), "task": 0, "t_ms": (time * 10).rounded() / 10]) { $1 }
        guard let events, var data = try? JSONSerialization.data(withJSONObject: line, options: [.sortedKeys, .withoutEscapingSlashes])
        else { return }
        data.append(0x0A)
        try? events.write(contentsOf: data)
    }

    /// Makes the session's folder and its files the first time something is written.
    private func prepare() -> String? {
        if let directory { return directory }
        if unusable { return nil }
        let manager = FileManager.default
        do {
            let existed = manager.fileExists(atPath: folder)
            try manager.createDirectory(atPath: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            if !existed { chmod(folder, 0o700) }
            for suffix in [""] + (2..<10).map({ "-\($0)" }) {
                let candidate = folder + "/" + name + suffix
                guard mkdir(candidate, 0o700) == 0 else { continue }
                // The umask can take bits away from mkdir.
                chmod(candidate, 0o700)
                let meta = self.meta.merging(["recording_started": clock.string(from: Date())]) { $1 }
                if var metaData = try? JSONSerialization.data(withJSONObject: meta, options: [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]) {
                    metaData.append(0x0A)
                    Self.create(candidate + "/meta.json", metaData)
                }
                let descriptor = open(candidate + "/events.jsonl", O_CREAT | O_EXCL | O_WRONLY | O_APPEND | O_CLOEXEC | O_NOFOLLOW, 0o600)
                guard descriptor >= 0 else { break }
                events = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
                directory = candidate
                return candidate
            }
        } catch {}
        unusable = true
        return nil
    }

    @discardableResult
    private static func create(_ path: String, _ data: Data, replacing: Bool = false) -> Bool {
        let descriptor = open(path, O_CREAT | (replacing ? O_TRUNC : O_EXCL) | O_WRONLY | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard descriptor >= 0 else { return false }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        return (try? handle.write(contentsOf: data)) != nil
    }
}
