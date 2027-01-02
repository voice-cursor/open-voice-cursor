import Foundation

/// A Claude Code session's own record, one JSON object on each line.
enum ClaudeRecord {
    static func entries(_ lines: [JSON]) -> [AgentEntry] {
        lines.filter { !$0["isSidechain"].isTrue }.flatMap { row -> [AgentEntry] in
            switch row["type"].string {
            case "user": userText(row).map { [AgentEntry(speaker: .user, text: $0)] } ?? []
            case "assistant": row["message"]["content"].array.compactMap(entry)
            default: []
            }
        }
    }

    /// From the last thing said. Claude Code writes an interruption down as the user's words, and an error of its service as its own.
    static func ending(_ lines: [JSON]) -> AgentEnding? {
        guard let last = lines.last(where: { !$0["isSidechain"].isTrue && ["user", "assistant"].contains($0["type"].string) }) else { return nil }
        if last["type"].string == "assistant" { return last["isApiErrorMessage"].isTrue ? .failed : nil }
        return userText(last)?.hasPrefix("[Request interrupted by user") == true ? .interrupted : nil
    }

    /// Where a message is, by the lines written since it was sent.
    static func delivery(of message: String, in lines: [JSON]) -> AgentDelivery? {
        var found: AgentDelivery?
        for row in lines where !row["isSidechain"].isTrue {
            if row["type"].string == "user", userText(row)?.contains(message) == true { return .arrived }
            if row["type"].string == "queue-operation", row["operation"].string == "enqueue", row["content"].string?.contains(message) == true { found = .queued }
        }
        return found
    }

    /// The lines from a place in the file on. A first line that was cut off is left out.
    static func lines(of record: URL, from start: UInt64 = 0, last: UInt64? = nil) -> [JSON] {
        guard let file = try? FileHandle(forReadingFrom: record) else { return [] }
        defer { try? file.close() }
        let size = (try? file.seekToEnd()) ?? 0, from = max(start, last.map { size > $0 ? size - $0 : 0 } ?? 0)
        try? file.seek(toOffset: from)
        let rows = ((try? file.readToEnd()) ?? Data()).split(separator: 0x0A).map { JSON(data: $0) }
        return rows.filter { !$0.isMissing }
    }

    /// The lines at the start of the file. A last line that was cut off is left out.
    static func lines(of record: URL, first count: Int) -> [JSON] {
        guard let file = try? FileHandle(forReadingFrom: record) else { return [] }
        defer { try? file.close() }
        return ((try? file.read(upToCount: count)) ?? Data()).split(separator: 0x0A).map { JSON(data: $0) }.filter { !$0.isMissing }
    }

    private static func userText(_ row: JSON) -> String? {
        let origin = row["origin"], content = row["message"]["content"]
        let text = origin["body"].string ?? content.string ?? content.array.filter { $0["type"].string == "text" }.compactMap { $0["text"].string }.joined(separator: "\n")
        // Claude Code also writes its own notices as the user's. A message from another program is marked the same way, but says where it is from.
        guard !text.isEmpty, origin["kind"].string == "peer" || !row["isMeta"].isTrue else { return nil }
        return text
    }

    private static func entry(_ block: JSON) -> AgentEntry? {
        switch block["type"].string {
        case "text":
            let text = block["text"].string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return text.isEmpty ? nil : AgentEntry(speaker: .agent, text: text)
        case "tool_use":
            let name = block["name"].string ?? "Tool", input = block["input"]
            if name == "AskUserQuestion" { return AgentEntry(speaker: .question, text: input["questions"].text) }
            return AgentEntry(speaker: .action, text: "\(name) \(input["description"].string ?? input["file_path"].string ?? input["command"].string ?? "")")
        default: return nil
        }
    }
}
