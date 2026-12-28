import Foundation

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
