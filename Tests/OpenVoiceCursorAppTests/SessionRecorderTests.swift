import XCTest
@testable import OpenVoiceCursorApp

/// The opt-in recording of a session. Everything stays in a temporary folder; ~/Library/Logs is never touched.
final class SessionRecorderTests: XCTestCase {
    private var root = "", folder = ""

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("recording-\(UUID().uuidString)").path
        folder = root + "/recordings"
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(atPath: root) }

    private func recorder(on: Bool) -> (SessionRecorder, RecordingSwitch) {
        let toggle = RecordingSwitch()
        toggle.isOn = on
        return (SessionRecorder(toggle: toggle, folder: folder, build: "a1b2c3d", model: "gpt-6.1-terra"), toggle)
    }

    private func mode(of path: String) throws -> Int {
        try XCTUnwrap(FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int)
    }

    private func object(_ text: some StringProtocol) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
    }

    func testNothingIsWrittenWhileItIsOff() {
        let (recorder, _) = recorder(on: false)
        recorder.note("reply", ["text": "secret"])
        recorder.keep(Data([1]), name: "picture-1.jpg")
        XCTAssertNil(recorder.path)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder))
    }

    func testLinesPicturesAndWhatTheyBelongToAreKeptForThisUserOnly() throws {
        let (recorder, _) = recorder(on: true)
        let picture = Data([0xFF, 0xD8, 0xCA, 0xFE, 0xFF, 0xD9])
        recorder.note("reply", ["text": "[\"done\"]"])
        recorder.keep(picture, name: "picture-1.jpg")
        let session = try XCTUnwrap(recorder.path)
        for path in [folder, session] { XCTAssertEqual(try mode(of: path), 0o700) }
        for name in ["meta.json", "events.jsonl", "picture-1.jpg"] { XCTAssertEqual(try mode(of: session + "/" + name), 0o600, name) }
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: session + "/picture-1.jpg")), picture)

        let meta = try object(try String(contentsOfFile: session + "/meta.json", encoding: .utf8))
        XCTAssertEqual(meta["format"] as? Int, 1)
        XCTAssertEqual(meta["build"] as? String, "a1b2c3d")
        XCTAssertEqual(meta["model"] as? String, "gpt-6.1-terra")
        XCTAssertNotNil(meta["recording_started"] as? String)

        let lines = try String(contentsOfFile: session + "/events.jsonl", encoding: .utf8).split(separator: "\n").map { try object($0) }
        XCTAssertEqual(lines.count, 1)
        XCTAssertEqual(lines[0]["event"] as? String, "reply")
        XCTAssertEqual(lines[0]["text"] as? String, "[\"done\"]")
        XCTAssertEqual(lines[0]["task"] as? Int, 0)
        XCTAssertNotNil(lines[0]["t_ms"] as? Double)
        XCTAssertNotNil(lines[0]["wall"] as? String)
    }

    func testTurningItOffStopsItAtOnce() throws {
        let (recorder, toggle) = recorder(on: true)
        recorder.note("first", [:])
        toggle.isOn = false
        recorder.note("second", [:])
        let events = try String(contentsOfFile: try XCTUnwrap(recorder.path) + "/events.jsonl", encoding: .utf8)
        XCTAssertTrue(events.contains("first"))
        XCTAssertFalse(events.contains("second"))
    }

    func testTwoSessionsOfOneSecondHaveAFolderEach() throws {
        let (one, _) = recorder(on: true), (two, _) = recorder(on: true)
        one.note("one", [:])
        two.note("two", [:])
        XCTAssertNotEqual(try XCTUnwrap(one.path), try XCTUnwrap(two.path))
    }

    func testAFolderThatCannotBeMadeIsNoTrouble() throws {
        try Data("blocker".utf8).write(to: URL(fileURLWithPath: folder))
        let (recorder, _) = recorder(on: true)
        recorder.note("reply", [:])
        recorder.keep(Data([1]), name: "picture-1.jpg")
        XCTAssertNil(recorder.path)
    }
}

final class BuildInfoTests: XCTestCase {
    func testOnlyACommitIsTakenFromTheBundle() {
        for good in ["a1b2c3d", "a1b2c3d-dirty", "unknown"] { XCTAssertEqual(BuildInfo.read(good), good) }
        for bad in ["abc", "ABCDEF0", "a1b2c3d-extra", "/Users/me/secret"] { XCTAssertEqual(BuildInfo.read(bad), "unknown", bad) }
        XCTAssertEqual(BuildInfo.read(nil), "unknown")
    }
}
