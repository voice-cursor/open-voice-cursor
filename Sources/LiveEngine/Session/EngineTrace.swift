import Foundation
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

    static func picture(_ jpeg: Data?) -> String {
        guard enabled, let jpeg else { return "" }
        return sink?.picture(jpeg) ?? ""
    }
}
