import Foundation
import LiveEngine
import Providers

/// Takes down what a session did. The workbench shows it from memory; it goes to disk only while the user has recording on.
@MainActor final class EngineRecorder: EngineTraceSink {
    let log: TaskLog
    private let recorder: SessionRecorder

    init(_ recorder: SessionRecorder, toggle: RecordingSwitch, history: TaskHistory) {
        self.recorder = recorder
        log = TaskLog(history: history, recording: toggle) { recorder.keep($0, name: $1) }
    }

    var isOn: Bool { true }
    func record(_ kind: String, _ fields: [String: String]) {
        log.note(kind, fields)
        recorder.note(kind, fields)
    }
    func picture(_ jpeg: Data) -> String {
        let name = log.picture(jpeg)
        recorder.keep(jpeg, name: name)
        return name
    }
    func close() async {
        log.finish()
        let recorder = recorder
        await Task.detached { recorder.flush() }.value
    }
}
