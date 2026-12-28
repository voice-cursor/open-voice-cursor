import AppKit
import XCTest
@testable import OpenVoiceCursorApp

@MainActor final class RelaunchTests: XCTestCase {
    func testComesBackOnlyWhenSystemSettingsAskedItToQuit() {
        var opened = 0, sender: String?
        var desk = AppDelegate.Desk()
        desk.quitSender = { sender }
        desk.relaunch = { opened += 1 }
        let delegate = AppDelegate(model: AppModel(backend: FakeBackend()), desk: desk)
        for other in [nil, "com.apple.dock", "com.apple.loginwindow"] {
            sender = other
            XCTAssertEqual(delegate.applicationShouldTerminate(.shared), .terminateNow)
        }
        XCTAssertEqual(opened, 0)
        for settings in Relaunch.settings {
            sender = settings
            XCTAssertEqual(delegate.applicationShouldTerminate(.shared), .terminateNow)
        }
        XCTAssertEqual(opened, 2)
    }

    func testOpensTheAppOnceItsProcessIsGone() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let mark = folder.appendingPathComponent("It's back").path
        let app = Process()
        app.executableURL = URL(fileURLWithPath: "/bin/sleep")
        app.arguments = ["60"]
        try app.run()
        Relaunch.afterQuit(of: app.processIdentifier, app: mark, with: "/usr/bin/touch")
        try await Task.sleep(for: .seconds(2))
        XCTAssertFalse(FileManager.default.fileExists(atPath: mark), "it waits for the app to quit")
        app.terminate()
        for _ in 0..<100 where !FileManager.default.fileExists(atPath: mark) { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: mark))
    }
}
