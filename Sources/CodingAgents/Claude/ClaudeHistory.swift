import Foundation

/// The conversations Claude Code keeps on this Mac, from their own records.
extension ClaudeCode {
    /// The last used first, and whether there are more.
    func history(limit: Int, without open: Set<String>) -> (sessions: [AgentSession], hasMore: Bool) {
        let manager = FileManager.default
        var records = [(file: URL, updated: Date)]()
        for folder in (try? manager.contentsOfDirectory(at: home.appendingPathComponent("projects"), includingPropertiesForKeys: nil)) ?? [] {
            for file in (try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] {
                guard file.pathExtension == "jsonl", !open.contains(file.deletingPathExtension().lastPathComponent) else { continue }
                records.append((file, Self.changed(file)))
            }
        }
        records.sort { $0.updated > $1.updated }
        var found = [AgentSession](), seen = Set<String>()
        for (record, updated) in records {
            guard let session = Self.closed(record, updated), seen.insert(session.id).inserted else { continue }
            if found.count == limit { return (found, true) }
            found.append(session)
        }
        return (found, false)
    }

    /// Records can be hundreds of megabytes, so only the two ends are read.
    private static func closed(_ record: URL, _ updated: Date) -> AgentSession? {
        let start = ClaudeRecord.lines(of: record, first: 256_000), end = ClaudeRecord.lines(of: record, last: 64_000)
        return closed(record.deletingPathExtension().lastPathComponent, start: start, end: end, updated: updated)
    }

    static func closed(_ id: String, start: [JSON], end: [JSON], updated: Date) -> AgentSession? {
        // A program ran these with a prompt of its own, not the user.
        guard !start.contains(where: { $0["entrypoint"].string?.hasPrefix("sdk") == true }) else { return nil }
        let asked = ClaudeRecord.entries(start).first { $0.speaker == .user }?.text
        let named = end.last { $0["type"].string == "custom-title" }?["customTitle"].string ?? end.last { $0["type"].string == "ai-title" }?["aiTitle"].string
        guard let title = named ?? asked else { return nil }
        let folder = (start + end).lazy.compactMap { $0["cwd"].string }.first ?? ""
        return AgentSession(app: .claude, id: id, title: title, folder: folder, status: .closed, host: .nowhere, started: updated, updated: updated)
    }
}
