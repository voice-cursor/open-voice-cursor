import Foundation
import Providers
import os

nonisolated enum EngineLog {
    /// Codes and timings only, never task content.
    static let log = Logger(subsystem: "io.github.withalignai.openvoicecursor", category: "engine")
}

/// Where the content of a session goes while the user has recording turned on. Nothing is kept otherwise.
@MainActor
public protocol EngineTraceSink: AnyObject {
    var isOn: Bool { get }
    func record(_ kind: String, _ fields: [String: String])
    /// Returns the file name the picture was kept under.
    func picture(_ jpeg: Data) -> String
}

@MainActor
enum EngineTrace {
    static weak var sink: (any EngineTraceSink)?
    static var enabled: Bool { sink?.isOn == true }

    static func record(_ kind: String, _ fields: @autoclosure () -> [String: String] = [:]) {
        guard enabled else { return }
        sink?.record(kind, fields())
    }

    /// What the service counted for the request of a round, whether or not its reply was carried out.
    static func record(_ usage: TokenUsage, round: Int) {
        record("usage", ["id": "\(round)", "input": "\(usage.input)", "cached": "\(usage.cached)", "written": "\(usage.written)",
                         "output": "\(usage.output)", "tier": usage.tier ?? ""])
    }

    static func picture(_ jpeg: Data?) -> String {
        guard enabled, let jpeg else { return "" }
        return sink?.picture(jpeg) ?? ""
    }
}
