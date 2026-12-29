import Darwin
import Foundation

enum ProcessOwner {
    /// The app a process belongs to: the first one going up from its parent. A `codex` inside an app is often a copy of
    /// another app's, so its own path says little.
    static func app(of process: Int32) -> String? {
        var next = parent(of: process)
        for _ in 0..<8 {
            guard let current = next, current > 1 else { break }
            if let name = appName(inPath: path(of: current)) { return name }
            next = parent(of: current)
        }
        return appName(inPath: path(of: process))
    }

    static func appName(inPath path: String) -> String? {
        path.split(separator: "/").first { $0.hasSuffix(".app") }.map { String($0.dropLast(4)) }
    }

    private static func path(of process: Int32) -> String {
        var buffer = [CChar](repeating: 0, count: 4_096)
        return proc_pidpath(process, &buffer, UInt32(buffer.count)) > 0 ? String(cString: buffer) : ""
    }

    private static func parent(of process: Int32) -> Int32? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(process, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return Int32(info.pbi_ppid)
    }
}
